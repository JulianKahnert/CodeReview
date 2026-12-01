import ComposableArchitecture
import Foundation
import Models

extension ReviewFeature.State {
    /// This review's proposals, oldest first. Always empty for a working tree, which takes none.
    var proposals: [StoredProposal] {
        proposalKey.flatMap { proposalStore[$0] } ?? []
    }

    private var proposalKey: String? {
        Self.proposalKey(of: review)
    }

    private static func proposalKey(of review: ReviewRef) -> String? {
        guard case let .pullRequest(locator) = review else { return nil }
        return locator.webURL.absoluteString
    }

    /// Changes this review's proposals in the store, and drops the key once none are left.
    mutating func updateProposals(_ change: (inout [StoredProposal]) -> Void) {
        updateProposals(of: review, change)
    }

    /// `updateProposals` for any review's proposals, which a write that lands after the window moved on still owns.
    mutating func updateProposals(of review: ReviewRef, _ change: (inout [StoredProposal]) -> Void) {
        guard let key = Self.proposalKey(of: review) else { return }
        $proposalStore.withLock { store in
            var list = store[key] ?? []
            change(&list)
            store[key] = list.isEmpty ? nil : list
        }
    }

    func hasOpenProposal(_ id: String) -> Bool {
        proposals.contains { $0.id == id && $0.state == .proposed } && !postingProposals.contains(id)
            && diff.comments?.draft?.proposalID != id
    }

    /// The words are leaving for the host: the proposal is out of the threads until they land.
    mutating func beginPosting(_ id: String) {
        $postingProposals.withLock { _ = $0.insert(id) }
        refreshThreads()
    }

    /// Changes one proposal in the store and puts the threads right again.
    mutating func changeProposal(_ id: String, _ change: (inout StoredProposal) -> Void) {
        updateProposals { list in
            if let index = list.firstIndex(where: { $0.id == id }) {
                change(&list[index])
            }
        }
        refreshThreads()
    }

    mutating func setProposalState(_ id: String, to newState: ReviewThread.Proposal.State) {
        changeProposal(id) { $0.state = newState }
    }

    /// A submitted review takes what Claude Code proposed on it along: a store that outlived it would bring stale
    /// findings back the next time the pull request is opened.
    mutating func clearProposals() {
        updateProposals { $0 = [] }
        refreshThreads()
    }

    mutating func removeProposal(_ id: String) {
        updateProposals { $0.removeAll { $0.id == id } }
        refreshThreads()
    }

    /// Puts the proposals beside the host's threads — `sent`, or the ones the children have — and keeps
    /// the line a proposal moved to. A read that sent none and changed nothing pushes nothing.
    mutating func refreshThreads(host sent: [ReviewThread]? = nil) {
        let host = sent ?? hostThreads
        var assembled = host
        var moves: [String: Int] = [:]
        for proposal in proposals where proposal.state == .proposed && !postingProposals.contains(proposal.id) {
            let (thread, movedTo) = proposal.thread(in: files, hostThreads: host)
            assembled.append(thread)
            if let movedTo {
                moves[proposal.id] = movedTo
            }
        }
        if !moves.isEmpty {
            updateProposals { list in
                for index in list.indices {
                    if let line = moves[list[index].id] {
                        list[index].anchor = .line(line)
                    }
                }
            }
        }
        guard sent != nil || assembled != threads else { return }
        writeThreads(assembled)
    }

    /// The proposals still waiting for the reviewer, which is what the verdict card names.
    var openProposalCounts: (proposals: Int, hints: Int) {
        let open = proposals.filter { $0.state == .proposed }
        return (open.filter { $0.audience == .developer }.count, open.filter { $0.audience == .reviewer }.count)
    }
}

extension ReviewFeature {
    func mcpRequested(_ request: MCPRequest, in state: inout State) -> Effect<Action> {
        let answer = answer(to: request.call, about: request.review, in: &state)
        return .run { _ in request.answer(answer) }
    }

    func answer(to call: MCPCall, about review: ReviewRef, in state: inout State) -> MCPAnswer {
        guard review == state.review, state.isPullRequest else {
            return .refused("That window no longer shows the review.")
        }
        guard state.hasLoaded else {
            return .refused("The review is still loading; try again in a moment.")
        }
        switch call {
        case .describe:
            return .described(MCPReviewSummary(
                review: state.review,
                title: state.pullRequest?.title,
                head: state.pullRequest?.headCommit
            ))

        case .listChanges:
            return .changes(changes(in: state))

        case let .listComments(path):
            return .comments(comments(on: path, in: state))

        case let .addProposal(draft):
            return addProposal(draft, in: &state)

        case let .updateProposal(id, body):
            guard state.hasOpenProposal(id) else { return .refused(Self.unjudgeable(id, in: state)) }
            state.changeProposal(id) { $0.body = body }
            return .updated(id: id)

        case let .removeProposal(id):
            guard state.hasOpenProposal(id) else { return .refused(Self.unjudgeable(id, in: state)) }
            state.removeProposal(id)
            return .removed(id: id)

        case .open, .openWindow:
            // `AppFeature` answers these itself; a review is never what takes a pull request.
            return .refused("That window already shows a review.")
        }
    }

    // MARK: - Reading

    private func changes(in state: State) -> MCPChangesSummary {
        var truncated: MCPChangesSummary.Truncation?
        if case let .truncated(shown, total) = state.notice {
            truncated = .init(shown: shown, total: total)
        }
        return MCPChangesSummary(
            head: state.pullRequest?.headCommit,
            range: state.range,
            truncated: truncated,
            files: state.files.map { file in
                MCPChangedFile(path: file.path, change: file.change, isViewed: file.isViewed, lineSpans: Self.lineSpans(of: file))
            }
        )
    }

    private func comments(on path: String?, in state: State) -> MCPCommentsSummary {
        let hostThreads = state.hostThreads
        let proposals = state.proposals.filter { path == nil || $0.path == path }.map { proposal in
            let placement = proposal.placement(in: state.files, hostThreads: hostThreads)
            var line: Int?
            var replyTo: String?
            switch proposal.anchor {
            case let .line(stored):
                if case let .line(placed) = placement {
                    line = placed
                } else {
                    line = stored
                }

            case .file:
                break

            case let .reply(threadID):
                replyTo = threadID
            }
            return MCPProposalSummary(
                id: proposal.id,
                path: proposal.path,
                line: line,
                lineText: proposal.lineText,
                replyTo: replyTo,
                audience: proposal.audience,
                priority: proposal.priority,
                state: proposal.state,
                body: proposal.body,
                suggestion: proposal.suggestion,
                isOutdated: placement == .outdated
            )
        }
        return MCPCommentsSummary(
            threads: hostThreads.filter { path == nil || $0.path == path },
            proposals: proposals
        )
    }

    /// The new-side lines each hunk shows, first to last: the only lines a proposal can anchor to.
    private static func lineSpans(of file: ChangedFile) -> [ClosedRange<Int>] {
        file.hunks.compactMap { hunk in
            let numbers = hunk.lines.compactMap(\.newNumber)
            guard let first = numbers.min(), let last = numbers.max() else { return nil }
            return first...last
        }
    }

    // MARK: - Writing

    private static func unjudgeable(_ id: String, in state: State) -> String {
        if state.postingProposals.contains(id) {
            return "The reviewer is posting that proposal right now."
        }
        if state.diff.comments?.draft?.proposalID == id {
            return "The reviewer is editing that proposal right now."
        }
        return state.proposals.contains { $0.id == id }
            ? "The reviewer has already judged that proposal."
            : "No proposal has the id ‘\(id)’."
    }

    private func addProposal(_ draft: MCPProposalDraft, in state: inout State) -> MCPAnswer {
        guard let file = state.files.first(where: { $0.path == draft.path }) else {
            return .refused("‘\(draft.path)’ is not a file this review shows. changes_list lists them.")
        }
        let head = state.pullRequest?.headCommit
        let rows = StoredProposal.newSideRows(of: file)

        let anchor: StoredProposal.Anchor
        var lineText: String?
        var lineCount = 1
        var original: [String]?
        var receiptLine: Int?
        var movedFrom: Int?
        switch draft.target {
        case let .line(line, text, endLine):
            var resolved = line
            switch StoredProposal.resolve(line: line, text: text, rows: rows) {
            case .at:
                break

            case let .moved(to: moved):
                resolved = moved
                movedFrom = line

            case .notShown:
                return .refused(
                    "Line \(line) of \(draft.path) is not in the diff this review shows (\(Self.shown(in: file))). "
                        + "Anchor to a shown line, or leave out line to comment on the file."
                )

            case let .mismatch(actual):
                return .refused(
                    "Line \(line) of \(draft.path) reads “\(actual)” here, not “\(text)”. "
                        + (head.map { "The pull request's head is \($0); " } ?? "")
                        + "read the file at that commit and try again."
                )
            }
            lineCount = max(1, (endLine ?? line) - line + 1)
            if draft.suggestion != nil {
                // Counted before the range exists: an endLine past every row is neither added to a line nor walked.
                let replaced = lineCount <= rows.count ? (resolved..<resolved + lineCount).compactMap { rows[$0] } : []
                guard replaced.count == lineCount else {
                    return .refused(
                        "A suggestion replaces lines \(resolved)–\(Self.lastLine(from: resolved, count: lineCount)) of \(draft.path), "
                            + "and the review does not show all of them (\(Self.shown(in: file))). Anchor to shown lines."
                    )
                }
                original = replaced
            }
            anchor = .line(resolved)
            lineText = rows[resolved] ?? text
            receiptLine = resolved

        case .file:
            anchor = .file

        case let .reply(threadID):
            guard state.hostThreads.contains(where: { $0.id == threadID && $0.path == draft.path }) else {
                return .refused("‘\(draft.path)’ has no thread ‘\(threadID)’. comments_list names its threads.")
            }
            anchor = .reply(threadID: threadID)
        }

        if let existing = state.proposals.first(where: { $0.path == draft.path && $0.anchor == anchor && $0.body == draft.body }) {
            return .refused("That proposal already exists (\(existing.state.rawValue)).")
        }

        let proposal = StoredProposal(
            id: "proposal-\(uuid().uuidString.lowercased())",
            path: draft.path,
            anchor: anchor,
            lineText: lineText,
            lineCount: lineCount,
            original: original,
            body: draft.body,
            suggestion: draft.suggestion,
            audience: draft.audience,
            priority: draft.priority,
            state: .proposed,
            createdAt: date.now,
            head: draft.head ?? head
        )
        state.updateProposals { $0.append(proposal) }
        state.refreshThreads()
        return .added(MCPAddReceipt(id: proposal.id, line: receiptLine, movedFrom: movedFrom, head: head))
    }

    /// The last of `count` lines from `first`, held at `Int.max` for an endLine past every number there is.
    private static func lastLine(from first: Int, count: Int) -> Int {
        let (last, overflow) = first.addingReportingOverflow(count - 1)
        return overflow ? Int.max : last
    }

    /// "it shows lines 3–9, 20–24", for the sentence that tells Claude Code where it can anchor.
    private static func shown(in file: ChangedFile) -> String {
        let spans = lineSpans(of: file)
        guard !spans.isEmpty else { return "it shows no lines of the new side" }
        let list = spans.map { $0.lowerBound == $0.upperBound ? "\($0.lowerBound)" : "\($0.lowerBound)–\($0.upperBound)" }
        return "it shows lines \(list.joined(separator: ", "))"
    }
}
