import Dependencies
import Foundation
import Synchronization

/// The half of a subscription that decides *what* is worth emitting, kept free of whatever wakes
/// it — FSEvents for a working tree, a poll loop for a pull request — so a scripted trigger and a
/// test clock can drive it, and so neither implementation has a dedup rule of its own.
///
/// A re-read whose answer matches the last one emits nothing, which is what makes a noisy build
/// directory harmless without the watcher having to understand `.gitignore`. A failure is carried
/// as a value and the loop keeps going, so a repository — or a host — that becomes unreadable and
/// later readable again recovers by itself (ADR-006).
package enum ChangeStream {
    package static func changes(
        on trigger: ChangeTrigger,
        debounce window: Duration,
        teardown: @escaping @Sendable () -> Void = {},
        reading read: @escaping @Sendable () async throws -> ChangeSet
    ) -> AsyncStream<Result<ChangeSet, any Error>> {
        @Dependency(\.continuousClock) var continuousClock
        let clock = continuousClock
        let (stream, continuation) = AsyncStream<Result<ChangeSet, any Error>>.makeStream()

        let task = Task {
            var last: Emission?

            func reread() async {
                do {
                    let changes = try await read()
                    guard last != .changes(changes) else { return }
                    last = .changes(changes)
                    continuation.yield(.success(changes))
                } catch is CancellationError {
                } catch {
                    guard last != .failure(error.localizedDescription) else { return }
                    last = .failure(error.localizedDescription)
                    continuation.yield(.failure(error))
                }
            }

            await reread()
            for await _ in trigger.wakeups {
                try? await clock.sleep(for: window)
                // Everything that fired during the window is already covered by the
                // re-read below, so the wake-ups it left behind must not each cost one.
                guard trigger.takePending() else { continue }
                await reread()
            }
            continuation.finish()
        }

        continuation.onTermination = { _ in
            task.cancel()
            trigger.finish()
            teardown()
        }
        return stream
    }

    /// What was last handed to the consumer, so an unchanged answer can be dropped.
    /// Failures are compared by their message because `any Error` is not `Equatable`.
    private enum Emission: Equatable {
        case changes(ChangeSet)
        case failure(String)
    }
}

/// A coalescing wake-up. The flag is the state — a burst of file-system events collapses
/// into one pending re-read — and the stream exists only to get the loop moving again,
/// which is why it buffers a single element.
package final class ChangeTrigger: Sendable {
    let wakeups: AsyncStream<Void>

    private let pending = Mutex(false)
    private let continuation: AsyncStream<Void>.Continuation

    package init() {
        let made = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        wakeups = made.stream
        continuation = made.continuation
    }

    /// Called straight from the FSEvents callback, so it must not block or allocate
    /// much.
    package func fire() {
        pending.withLock { $0 = true }
        continuation.yield()
    }

    /// Whether anything fired since the last call, clearing the flag as it answers.
    func takePending() -> Bool {
        pending.withLock { pending in
            defer { pending = false }
            return pending
        }
    }

    func finish() {
        continuation.finish()
    }
}
