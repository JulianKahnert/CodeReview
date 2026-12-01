import Dependencies
import Foundation
import Models
import Synchronization

/// Hands each tool call to exactly one window, the earliest showing the review, so two windows on one pull request
/// never both apply it (ADR-014). A lock rather than an actor, because subscribing and terminating are synchronous.
final class MCPRouter: Sendable {
    static let shared = MCPRouter()

    enum OpenOutcome: Equatable {
        case alreadyOpen
        case opened
        case refused(String)
    }

    private static let timeout = Duration.seconds(10)
    /// A new window's `.task` runs a moment after `openWindow` returns, and its subscription with it.
    private static let newWindowTimeout = Duration.seconds(5)
    private static let noWindow = "CodeReview has no window open. Ask the reviewer to open one with ⌘N, then call review_open again."
    private static let unexpected = "CodeReview answered with something this tool did not ask for."

    /// Which windows a call may be offered to.
    private enum Recipients {
        /// The windows on this review, or on the chooser for `nil`.
        case showing(ReviewRef?)
        case any

        func includes(_ showing: ReviewRef?) -> Bool {
            switch self {
            case let .showing(review): showing == review
            case .any: true
            }
        }
    }

    private struct Subscriber {
        let id: UUID
        let showing: ReviewRef?
        let continuation: AsyncStream<MCPRequest>.Continuation
    }

    private struct Watcher {
        let showing: ReviewRef?
        let continuation: AsyncStream<Void>.Continuation
    }

    /// A wait for a window to start showing something, registered before the act that should cause it.
    private struct Appearance {
        let id: UUID
        let signals: AsyncStream<Void>
    }

    private struct State {
        /// In the order the windows subscribed, which is the order they are asked in.
        var subscribers: [Subscriber] = []
        var watchers: [UUID: Watcher] = [:]
    }

    private let state = Mutex(State())
    private let clock: any Clock<Duration>
    private let tokenStore: GitHubTokenStore

    // Read once, here: calls arrive on the listener's queue, outside any task a test sets dependencies in.
    init() {
        @Dependency(\.continuousClock) var clock
        @Dependency(\.gitHubTokenStore) var tokenStore
        self.clock = clock
        self.tokenStore = tokenStore
    }

    func requests(showing review: ReviewRef?) -> AsyncStream<MCPRequest> {
        let (stream, continuation) = AsyncStream.makeStream(of: MCPRequest.self)
        let id = UUID()
        continuation.onTermination = { [weak self] _ in
            self?.state.withLock { state in state.subscribers.removeAll { $0.id == id } }
        }
        state.withLock { state in
            state.subscribers.append(Subscriber(id: id, showing: review, continuation: continuation))
            for watcher in state.watchers.values where watcher.showing == review {
                watcher.continuation.yield()
            }
        }
        return stream
    }

    func ask(_ call: MCPCall, about review: ReviewRef) async -> MCPAnswer {
        await ask(call, about: review, of: .showing(review))
    }

    private func ask(_ call: MCPCall, about review: ReviewRef, of recipients: Recipients) async -> MCPAnswer {
        let clock = clock
        let (answers, reply) = AsyncStream.makeStream(of: MCPAnswer.self)
        defer { reply.finish() }
        let request = MCPRequest(review: review, call: call) { reply.yield($0) }
        guard deliver(request, to: recipients) else {
            guard case .showing(.some) = recipients else { return .refused(Self.noWindow) }
            return .refused("No window in CodeReview shows \(Self.label(of: review)). Call review_open with its URL first.")
        }

        return await withTaskGroup(of: MCPAnswer.self) { group in
            group.addTask { await answers.first { _ in true } ?? .refused("CodeReview did not answer.") }
            group.addTask {
                try? await clock.sleep(for: Self.timeout)
                return .refused("CodeReview did not answer in time.")
            }
            let first = await group.next()
            group.cancelAll()
            return first ?? .refused("CodeReview did not answer.")
        }
    }

    /// One `describe` per distinct pull request on screen, in the order the windows subscribed; a
    /// window that does not answer is left out rather than failing the list.
    func describeAll() async -> [MCPReviewSummary] {
        let reviews = state.withLock { state in
            var distinct: [ReviewRef] = []
            for case let review? in state.subscribers.map(\.showing) where review.isPullRequest && !distinct.contains(review) {
                distinct.append(review)
            }
            return distinct
        }
        return await withTaskGroup(of: (Int, MCPReviewSummary?).self) { group in
            for (index, review) in reviews.enumerated() {
                group.addTask {
                    guard case let .described(summary) = await self.ask(.describe, about: review) else { return (index, nil) }
                    return (index, summary)
                }
            }
            var described: [(index: Int, summary: MCPReviewSummary)] = []
            for await case let (index, summary?) in group {
                described.append((index, summary))
            }
            return described.sorted { $0.index < $1.index }.map(\.summary)
        }
    }

    /// Opens a pull request through the windows themselves: a chooser takes it, else another window is asked for a
    /// new one. Never through the system: a sandboxed app may not hand itself an address it does not claim (ADR-014).
    func open(_ locator: PullRequestLocator) async -> OpenOutcome {
        let review = ReviewRef.pullRequest(locator)
        guard let shown = watch(showing: review) else { return .alreadyOpen }
        defer { stopWatching(shown) }

        let token = try? tokenStore.read()
        // Registered before anything is asked, so a chooser that appears at once is not missed.
        if let chooser = watch(showing: nil) {
            defer { stopWatching(chooser) }
            guard state.withLock({ !$0.subscribers.isEmpty }) else { return .refused(Self.noWindow) }
            switch await ask(.openWindow, about: review, of: .any) {
            case .accepted: break
            case let .refused(sentence): return .refused(sentence)
            default: return .refused(Self.unexpected)
            }
            guard await appeared(chooser, within: Self.newWindowTimeout) else {
                return .refused("CodeReview could not open a new window. Ask the reviewer to open one with ⌘N, then call review_open again.")
            }
        }

        switch await ask(.open, about: review, of: .showing(nil)) {
        case .accepted: break
        case let .refused(sentence): return .refused(sentence)
        default: return .refused(Self.unexpected)
        }
        guard token?.isEmpty == false else {
            return .refused("CodeReview has no GitHub token yet; the reviewer was asked for one. Call review_open again once it is saved.")
        }
        return await appeared(shown, within: Self.timeout)
            ? .opened
            : .refused("CodeReview did not open \(locator.label) in time.")
    }

    /// Offered to each window the call may go to in turn, until one takes it.
    private func deliver(_ request: MCPRequest, to recipients: Recipients) -> Bool {
        let candidates = state.withLock { $0.subscribers.filter { recipients.includes($0.showing) } }
        for candidate in candidates {
            if case .enqueued = candidate.continuation.yield(request) {
                return true
            }
        }
        return false
    }

    /// `nil` where a window already shows it, so there is nothing to wait for.
    private func watch(showing review: ReviewRef?) -> Appearance? {
        state.withLock { state in
            guard !state.subscribers.contains(where: { $0.showing == review }) else { return nil }
            let (signals, continuation) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
            let id = UUID()
            state.watchers[id] = Watcher(showing: review, continuation: continuation)
            return Appearance(id: id, signals: signals)
        }
    }

    private func stopWatching(_ appearance: Appearance) {
        state.withLock { $0.watchers.removeValue(forKey: appearance.id) }?.continuation.finish()
    }

    private func appeared(_ appearance: Appearance, within timeout: Duration) async -> Bool {
        let clock = clock
        return await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                for await _ in appearance.signals { return true }
                return false
            }
            group.addTask {
                try? await clock.sleep(for: timeout)
                return false
            }
            let first = await group.next() ?? false
            group.cancelAll()
            return first
        }
    }

    private static func label(of review: ReviewRef) -> String {
        switch review {
        case let .pullRequest(locator): locator.label
        case .workingTree: "that working tree"
        }
    }
}
