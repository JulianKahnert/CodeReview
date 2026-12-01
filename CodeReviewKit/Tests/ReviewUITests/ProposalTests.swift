import ComposableArchitecture
import ConcurrencyExtras
import DependenciesTestSupport
import Foundation
import Models
import ReviewAdapterDemo
import Testing

@testable import ReviewUI

/// What a test that adds a proposal needs scripted, and what keeps its store apart from every other test's: the
/// proposal file is one in-memory store per process until `.dependencies` quarantines it.
func proposalDependencies(_ values: inout DependencyValues) {
    values.uuid = .incrementing
    values.date.now = Date(timeIntervalSince1970: 1_700_000_000)
}

/// Holds every write the host is asked for until a test lets them go, however many arrive: an
/// `AsyncStream` takes one waiting reader, and a second write is exactly what these tests look for.
private actor WriteGate {
    private var isOpen = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        guard !isOpen else { return }
        await withCheckedContinuation { waiting.append($0) }
    }

    func open() {
        isOpen = true
        for waiter in waiting {
            waiter.resume()
        }
        waiting = []
    }
}

/// What Claude Code's tool calls do to a review: the proposals they add, change and take back, where each one
/// hangs against the diff, and what a later read does to it.
@Suite("Claude Code proposals", .tags(.claudeProposals), .dependencies(proposalDependencies))
@MainActor
struct ProposalTests {
    static let path = "Sources/App.swift"

    /// Ten lines of new side, numbered 10 to 19, reading `line10` to `line19`.
    static func file(rows: ClosedRange<Int> = 10...19, text: (Int) -> String = { "line\($0)" }) -> ChangedFile {
        hunked(
            path,
            newStart: rows.lowerBound,
            lines: rows.enumerated().map { offset, number in
                .context(offset, old: number, new: number, text(number))
            }
        )
    }

    static let facts = PullRequestFacts(
        title: "Add the server",
        body: "",
        author: "octocat",
        baseBranch: "develop",
        headBranch: "feature",
        state: .open,
        headCommit: "abc123"
    )

    static func loaded(files: [ChangedFile] = [file()], threads: [ReviewThread] = []) -> ReviewFeature.State {
        var state = ReviewFeature.State(review: .demoPullRequest)
        state.apply(ChangeSet(files: files, threads: threads, pullRequest: facts))
        state.focus = .diff
        return state
    }

    /// One call as the window answers it, against a state the test holds.
    private func ask(
        _ call: MCPCall,
        _ state: inout ReviewFeature.State,
        about review: ReviewRef = .demoPullRequest
    ) -> MCPAnswer {
        ReviewFeature().answer(to: call, about: review, in: &state)
    }

    static func draft(
        line: Int? = 12,
        text: String = "line12",
        endLine: Int? = nil,
        body: String = "Name this.",
        audience: ReviewThread.Proposal.Audience = .developer,
        suggestion: [String]? = nil,
        target: MCPProposalDraft.Target? = nil
    ) -> MCPProposalDraft {
        MCPProposalDraft(
            path: path,
            target: target ?? line.map { .line($0, text: text, endLine: endLine) } ?? .file,
            body: body,
            audience: audience,
            priority: .high,
            suggestion: suggestion,
            head: "abc123"
        )
    }

    // MARK: - Adding

    @Test("A proposal at the right line hangs there as a thread by Claude, and the receipt says so")
    func addAtTheExactLine() throws {
        var state = Self.loaded()

        let answer = ask(.addProposal(Self.draft()), &state)

        #expect(answer == .added(MCPAddReceipt(
            id: "proposal-00000000-0000-0000-0000-000000000000",
            line: 12,
            movedFrom: nil,
            head: "abc123"
        )))
        let thread = try #require(state.threads.first)
        #expect(state.threads.count == 1)
        #expect(thread.anchor == .line(12, side: .new))
        #expect(thread.comments.first?.author == "Claude")
        #expect(thread.comments.first?.proposal?.state == .proposed)
        // Open proposals reach the tree's counts and the gutter's marker like any other thread.
        #expect(state.fileTree.commentCounts[Self.path] == CommentTally(open: 1, hasDraft: true))
        #expect(state.diff.threads == state.threads)
        #expect(state.hostThreads.isEmpty)
    }

    @Test("A line whose text is found once within twenty lines is re-hung there, and the receipt names both")
    func addMovedWithinReach() {
        var state = Self.loaded()

        let answer = ask(.addProposal(Self.draft(line: 10, text: "line15")), &state)

        guard case let .added(receipt) = answer else {
            Issue.record("expected a receipt, got \(answer)")
            return
        }
        #expect(receipt.line == 15)
        #expect(receipt.movedFrom == 10)
        #expect(state.proposals.first?.anchor == .line(15))
    }

    @Test("A line the review does not show is refused with the lines it does show")
    func addOnALineNotShown() {
        var state = Self.loaded()

        let answer = ask(.addProposal(Self.draft(line: 40, text: "line40")), &state)

        #expect(answer == .refused(
            "Line 40 of Sources/App.swift is not in the diff this review shows (it shows lines 10–19). "
                + "Anchor to a shown line, or leave out line to comment on the file."
        ))
        #expect(state.proposals.isEmpty)
    }

    @Test("A line that reads something else is refused with what it reads and the head to read it at")
    func addOnAMismatch() {
        var state = Self.loaded()

        let answer = ask(.addProposal(Self.draft(line: 12, text: "something I imagined")), &state)

        #expect(answer == .refused(
            "Line 12 of Sources/App.swift reads “line12” here, not “something I imagined”. "
                + "The pull request's head is abc123; read the file at that commit and try again."
        ))
        #expect(state.proposals.isEmpty)
    }

    @Test("A file the review does not show is refused by name")
    func addOnAnUnknownFile() {
        var state = Self.loaded()
        let unknown = MCPProposalDraft(path: "Gone.swift", target: .file, body: "x", audience: .developer, priority: .low)

        #expect(ask(.addProposal(unknown), &state) == .refused("‘Gone.swift’ is not a file this review shows. changes_list lists them."))
    }

    @Test("A suggestion keeps the rows it replaces, and is refused where one of them has no row")
    func addWithASuggestion() {
        var state = Self.loaded()

        let refused = ask(.addProposal(Self.draft(line: 18, text: "line18", endLine: 21, suggestion: ["x"])), &state)
        let accepted = ask(.addProposal(Self.draft(line: 18, text: "line18", endLine: 19, suggestion: ["x", "y"])), &state)

        #expect(refused == .refused(
            "A suggestion replaces lines 18–21 of Sources/App.swift, and the review does not show all of them "
                + "(it shows lines 10–19). Anchor to shown lines."
        ))
        guard case .added = accepted else {
            Issue.record("expected a receipt, got \(accepted)")
            return
        }
        let stored = state.proposals.first
        #expect(state.proposals.count == 1)
        #expect(stored?.lineCount == 2)
        #expect(stored?.original == ["line18", "line19"])
        #expect(stored?.suggestion == ["x", "y"])
    }

    @Test("A suggestion that claims more lines than the review has is refused without counting them")
    func suggestionPastEveryRow() {
        for endLine in [Int.max, 10_000_000] {
            var state = Self.loaded()

            let answer = ask(.addProposal(Self.draft(line: 12, text: "line12", endLine: endLine, suggestion: ["x"])), &state)

            guard case let .refused(sentence) = answer else {
                Issue.record("expected a refusal for endLine \(endLine), got \(answer)")
                continue
            }
            #expect(sentence.contains("the review does not show all of them (it shows lines 10–19)"))
            #expect(state.proposals.isEmpty)
        }
    }

    @Test("A comment on the file needs no anchor")
    func addOnTheFile() throws {
        var state = Self.loaded()

        let answer = ask(.addProposal(Self.draft(line: nil, body: "The whole file reads oddly.")), &state)

        guard case let .added(receipt) = answer else {
            Issue.record("expected a receipt, got \(answer)")
            return
        }
        #expect(receipt.line == nil)
        #expect(try #require(state.threads.first).anchor == .file)
    }

    @Test("A reply hangs where its thread does, and a thread the file does not have is refused")
    func addAReply() {
        let parent = ReviewThread(id: "PRRT_1", path: Self.path, anchor: .line(14, side: .new), comments: [])
        var state = Self.loaded(threads: [parent])

        let accepted = ask(.addProposal(Self.draft(line: nil, body: "Agreed.", target: .reply(threadID: "PRRT_1"))), &state)
        let refused = ask(.addProposal(Self.draft(line: nil, body: "Hm.", target: .reply(threadID: "PRRT_9"))), &state)

        guard case .added = accepted else {
            Issue.record("expected a receipt, got \(accepted)")
            return
        }
        #expect(refused == .refused("‘Sources/App.swift’ has no thread ‘PRRT_9’. comments_list names its threads."))
        #expect(state.threads.map(\.id).first == "PRRT_1")
        #expect(state.threads.last?.anchor == .line(14, side: .new))
        #expect(state.hostThreads == [parent])
    }

    @Test("The same words on the same anchor are refused in any state, which stops a rejected finding coming back")
    func addTwice() {
        var state = Self.loaded()

        _ = ask(.addProposal(Self.draft()), &state)
        let again = ask(.addProposal(Self.draft()), &state)
        state.setProposalState(state.proposals[0].id, to: .rejected)
        let afterRejection = ask(.addProposal(Self.draft()), &state)
        let reworded = ask(.addProposal(Self.draft(body: "Another thought.")), &state)

        #expect(again == .refused("That proposal already exists (proposed)."))
        #expect(afterRejection == .refused("That proposal already exists (rejected)."))
        guard case .added = reworded else {
            Issue.record("expected a receipt, got \(reworded)")
            return
        }
    }

    @Test("Before the first read answers there is nothing to anchor to, and Claude Code is told to wait")
    func addBeforeTheFirstRead() {
        var state = ReviewFeature.State(review: .demoPullRequest)

        #expect(ask(.addProposal(Self.draft()), &state) == .refused("The review is still loading; try again in a moment."))
        #expect(ask(.describe, &state) == .refused("The review is still loading; try again in a moment."))
    }

    @Test("A request for another review, or for a working tree, is refused rather than applied")
    func addToTheWrongReview() throws {
        let elsewhere = try #require(PullRequestLocator(owner: "octo", repository: "other", number: 1))
        var pullRequest = Self.loaded()
        var tree = ReviewFeature.State(review: .demoRepository)
        tree.apply(ChangeSet(files: [Self.file()]))

        #expect(ask(.describe, &pullRequest, about: .pullRequest(elsewhere)) == .refused("That window no longer shows the review."))
        #expect(ask(.describe, &tree, about: .demoRepository) == .refused("That window no longer shows the review."))
    }

    @Test("The window answers the request itself, from the effect the reducer starts", .tags(.mcpTools))
    func theEffectAnswers() async throws {
        let answers = LockIsolated<[MCPAnswer]>([])
        let request = MCPRequest(review: .demoPullRequest, call: .describe) { answer in
            answers.withValue { $0.append(answer) }
        }
        let store = TestStore(initialState: Self.loaded()) { ReviewFeature() }

        await store.send(.mcpRequested(request)).finish()

        #expect(answers.value == [.described(MCPReviewSummary(review: .demoPullRequest, title: "Add the server", head: "abc123"))])
    }

    // MARK: - Reading

    @Test("describe names the pull request and the commit it was read at", .tags(.mcpTools))
    func describe() {
        var state = Self.loaded()

        #expect(ask(.describe, &state) == .described(MCPReviewSummary(review: .demoPullRequest, title: "Add the server", head: "abc123")))
    }

    @Test("listChanges gives each file's viewed state and the line spans the diff shows", .tags(.mcpTools))
    func listChanges() {
        var viewed = hunked(
            Self.path,
            newStart: 30,
            lines: [
                .context(0, old: 30, new: 30, "a"),
                .addition(1, new: 31, "b"),
                .context(2, old: 31, new: 32, "c")
            ]
        )
        viewed.setViewed(true)
        let split = ChangedFile(
            path: "Sources/Split.swift",
            change: .renamed(from: "Sources/Old.swift"),
            diff: .text([
                DiffHunk(id: 0, oldStart: 1, oldCount: 2, newStart: 1, newCount: 2, heading: "", lines: [
                    .context(0, old: 1, new: 1, "a"), .addition(1, new: 2, "b")
                ]),
                DiffHunk(id: 1, oldStart: 20, oldCount: 1, newStart: 21, newCount: 1, heading: "", lines: [
                    .removal(0, old: 20, "gone"), .addition(1, new: 21, "c")
                ])
            ])
        )
        var state = Self.loaded()
        state.apply(ChangeSet(files: [viewed, split], notice: .truncated(shown: 2, total: 9), pullRequest: Self.facts))

        let answer = ask(.listChanges, &state)

        #expect(answer == .changes(MCPChangesSummary(
            head: "abc123",
            range: .all,
            truncated: .init(shown: 2, total: 9),
            files: [
                MCPChangedFile(path: Self.path, change: .modified, isViewed: true, lineSpans: [30...32]),
                MCPChangedFile(
                    path: "Sources/Split.swift",
                    change: .renamed(from: "Sources/Old.swift"),
                    isViewed: false,
                    lineSpans: [1...2, 21...21]
                )
            ]
        )))
    }

    @Test("listComments carries the host's threads and every proposal, judged ones included", .tags(.mcpTools))
    func listComments() {
        let hostThread = ReviewThread(id: "PRRT_1", path: Self.path, anchor: .line(14, side: .new), comments: [])
        let elsewhere = ReviewThread(id: "PRRT_2", path: "Sources/Other.swift", anchor: .file, comments: [])
        var state = Self.loaded(threads: [hostThread, elsewhere])
        _ = ask(.addProposal(Self.draft(body: "First.")), &state)
        _ = ask(.addProposal(Self.draft(line: 14, text: "line14", body: "Second.")), &state)
        state.setProposalState(state.proposals[0].id, to: .rejected)

        let all = ask(.listComments(path: nil), &state)
        let onFile = ask(.listComments(path: "Sources/Other.swift"), &state)

        guard case let .comments(summary) = all, case let .comments(narrow) = onFile else {
            Issue.record("expected comments, got \(all) and \(onFile)")
            return
        }
        #expect(summary.threads.map(\.id) == ["PRRT_1", "PRRT_2"])
        #expect(summary.proposals.map(\.body) == ["First.", "Second."])
        #expect(summary.proposals.map(\.state) == [.rejected, .proposed])
        #expect(summary.proposals.map(\.line) == [12, 14])
        #expect(summary.proposals.map(\.isOutdated) == [false, false])
        #expect(narrow.threads.map(\.id) == ["PRRT_2"])
        #expect(narrow.proposals.isEmpty)
    }

    // MARK: - Changing and taking back

    @Test("The words of an open proposal can change, and a proposal can be taken back")
    func updateAndRemove() {
        var state = Self.loaded()
        _ = ask(.addProposal(Self.draft()), &state)
        let id = state.proposals[0].id

        #expect(ask(.updateProposal(id: id, body: "Better words."), &state) == .updated(id: id))
        #expect(state.proposals.first?.body == "Better words.")
        #expect(state.threads.first?.comments.first?.body == "Better words.")

        #expect(ask(.removeProposal(id: id), &state) == .removed(id: id))
        #expect(state.proposals.isEmpty)
        #expect(state.threads.isEmpty)
        #expect(state.proposalStore.isEmpty)
    }

    @Test("A proposal the reviewer has judged cannot be changed or taken back; an unknown id is named")
    func judgedProposalsAreFinal() {
        var state = Self.loaded()
        _ = ask(.addProposal(Self.draft()), &state)
        let id = state.proposals[0].id
        state.setProposalState(id, to: .rejected)

        let sentence = "The reviewer has already judged that proposal."
        #expect(ask(.updateProposal(id: id, body: "x"), &state) == .refused(sentence))
        #expect(ask(.removeProposal(id: id), &state) == .refused(sentence))
        #expect(ask(.removeProposal(id: "proposal-nope"), &state) == .refused("No proposal has the id ‘proposal-nope’."))
        #expect(state.proposals.first?.body == "Name this.")
    }

    @Test("A proposal open in the composer cannot be changed or taken back under the reviewer's hands")
    func proposalBeingEditedIsHeld() throws {
        var state = Self.popover()
        let id = state.proposals[0].id
        let seeded = Annotation(path: Self.path, target: .newThread(line: 12), text: "Name this.")
        state.diff.comments?.openDraft(seeding: seeded, proposal: id)
        try #require(state.diff.comments?.draft?.proposalID == id)

        let sentence = "The reviewer is editing that proposal right now."
        #expect(ask(.updateProposal(id: id, body: "Better words."), &state) == .refused(sentence))
        #expect(ask(.removeProposal(id: id), &state) == .refused(sentence))
        #expect(state.proposals.map(\.body) == ["Name this."])
    }

    // MARK: - Reading the diff again

    @Test("A later read re-hangs a proposal whose text moved and keeps the new line")
    func aReadFollowsAMove() {
        var state = Self.loaded()
        _ = ask(.addProposal(Self.draft()), &state)

        // The same ten lines, two further down.
        state.apply(ChangeSet(files: [Self.file(rows: 12...21, text: { "line\($0 - 2)" })], pullRequest: Self.facts))

        #expect(state.threads.first?.anchor == .line(14, side: .new))
        #expect(state.threads.first?.isOutdated == false)
        #expect(state.proposals.first?.anchor == .line(14))
    }

    @Test("A read that no longer has the text shows the proposal outdated, and a read that has it again restores it")
    func outdatednessIsDerived() {
        var state = Self.loaded()
        _ = ask(.addProposal(Self.draft()), &state)

        state.apply(ChangeSet(files: [Self.file(text: { "rewritten \($0)" })], pullRequest: Self.facts))
        #expect(state.threads.first?.isOutdated == true)
        #expect(state.proposals.first?.state == .proposed)
        #expect(state.proposals.first?.anchor == .line(12))

        state.apply(ChangeSet(files: [Self.file()], pullRequest: Self.facts))
        #expect(state.threads.first?.isOutdated == false)
    }

    @Test("A read that shows less only hides a proposal: the whole read finds it on the line Claude Code named")
    func aNarrowerReadMovesNothing() {
        let twins: (Int) -> String = { $0 == 12 || $0 == 25 ? "return nil" : "line\($0)" }
        var state = Self.loaded(files: [Self.file(rows: 10...29, text: twins)])
        _ = ask(.addProposal(Self.draft(line: 12, text: "return nil")), &state)

        // Since the last review: only the lower half of the file is in the diff, and it holds an identical twin.
        state.apply(ChangeSet(files: [Self.file(rows: 20...29, text: twins)], pullRequest: Self.facts))
        #expect(state.threads.first?.isOutdated == true)
        #expect(state.proposals.first?.anchor == .line(12))

        state.apply(ChangeSet(files: [Self.file(rows: 10...29, text: twins)], pullRequest: Self.facts))
        #expect(state.threads.first?.anchor == .line(12, side: .new))
        #expect(state.threads.first?.isOutdated == false)
        #expect(state.proposals.first?.anchor == .line(12))
    }

    @Test("A read that brought no threads leaves a comment that is sent but not yet confirmed on screen")
    func aReadWithoutThreadsKeepsTheSentRow() throws {
        let host = ReviewThread(id: "PRRT_1", path: Self.path, anchor: .line(14, side: .new), comments: [])
        var state = Self.loaded(threads: [host])
        state.diff.toggleComments()
        let annotation = Annotation(path: Self.path, target: .newThread(line: 12), text: "Typed words")
        state.diff.comments?.beginSaving(annotation)
        state.diff.comments?.finishSaving(annotation)
        try #require(state.diff.comments?.pending?.isSent == true)

        state.apply(ChangeSet(files: [Self.file()], notice: .commentsUnavailable, threads: nil, pullRequest: Self.facts))

        #expect(state.diff.comments?.pending?.isSent == true)
    }

    @Test("A read that brought no threads does not close the popover over a proposal that was just posted")
    func aReadWithoutThreadsKeepsThePopoverOpen() throws {
        var state = Self.popover()
        let proposal = state.proposals[0]
        let annotation = try #require(proposal.annotation(at: proposal.placement(in: state.files, hostThreads: state.hostThreads)))
        state.diff.comments?.beginSaving(annotation, proposal: proposal.id)
        state.removeProposal(proposal.id)
        state.diff.comments?.finishSaving(annotation)

        state.apply(ChangeSet(files: [Self.file()], notice: .commentsUnavailable, threads: nil, pullRequest: Self.facts))

        #expect(state.diff.comments != nil)
    }

    @Test("A read that could not fetch the comments keeps the host's threads beside the proposals")
    func unreadableCommentsKeepTheHostThreads() {
        let hostThread = ReviewThread(id: "PRRT_1", path: Self.path, anchor: .line(14, side: .new), comments: [])
        var state = Self.loaded(threads: [hostThread])
        _ = ask(.addProposal(Self.draft()), &state)

        state.apply(ChangeSet(files: [Self.file()], notice: .commentsUnavailable, threads: nil, pullRequest: Self.facts))

        #expect(state.hostThreads == [hostThread])
        #expect(state.threads.map(\.id) == ["PRRT_1", state.proposals[0].id])
    }

    @Test("Rejected and ticked-off proposals leave the threads but stay in the store", .tags(.reviewerHints))
    func judgedProposalsLeaveTheThreads() {
        var state = Self.loaded()
        _ = ask(.addProposal(Self.draft()), &state)
        _ = ask(.addProposal(Self.draft(line: 14, text: "line14", audience: .reviewer)), &state)
        #expect(state.threads.count == 2)

        state.setProposalState(state.proposals[0].id, to: .rejected)
        state.setProposalState(state.proposals[1].id, to: .done)

        #expect(state.threads.isEmpty)
        #expect(state.proposals.map(\.state) == [.rejected, .done])
    }

    @Test("Proposals are kept per pull request and survive the review being opened again")
    func proposalsOutliveTheState() {
        var first = Self.loaded()
        _ = ask(.addProposal(Self.draft()), &first)

        var reopened = ReviewFeature.State(review: .demoPullRequest)
        reopened.apply(ChangeSet(files: [Self.file()], pullRequest: Self.facts))

        #expect(reopened.proposals.map(\.body) == ["Name this."])
        #expect(reopened.threads.count == 1)
    }

    // MARK: - Judging

    /// A pull request with the comments popover open and the cursor on one proposal of Claude Code's.
    /// Starts from an empty proposal file, so a test may ask for several and get one each time.
    static func popover(
        on draft: MCPProposalDraft = ProposalTests.draft(),
        outdated: Bool = false
    ) -> ReviewFeature.State {
        @Shared(.proposals) var store: [String: [StoredProposal]] = [:]
        $store.withLock { $0 = [:] }
        var state = loaded()
        _ = ReviewFeature().answer(to: .addProposal(draft), about: .demoPullRequest, in: &state)
        if outdated {
            state.apply(ChangeSet(files: [file(text: { "rewritten \($0)" })], pullRequest: facts))
        }
        let proposal = state.proposals[0].id
        state.diff.toggleComments()
        state.diff.comments?.select(proposal)
        return state
    }

    private func judging(
        _ state: ReviewFeature.State,
        writing write: @escaping @Sendable (Contribution) throws -> Void = { _ in }
    ) -> TestStoreOf<ReviewFeature> {
        let store = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter.write = { _, contribution in
                try write(contribution)
                return .posted
            }
            $0.reviewAdapter.changes = { _, _, _ in .finished }
        }
        store.exhaustivity = .off
        return store
    }

    @Test("⌘⏎ posts a proposal to the developer like a comment the reviewer typed, and the store forgets it", .tags(.proposalJudgement))
    func acceptPosts() async {
        let posted = LockIsolated<[Contribution]>([])
        let store = judging(Self.popover(), writing: { contribution in posted.withValue { $0.append(contribution) } })

        await store.press(settling: .return, [.command])

        #expect(posted.value == [.remark(Annotation(path: Self.path, target: .newThread(line: 12), text: "Name this."))])
        #expect(store.state.proposals.isEmpty)
        #expect(store.state.threads.isEmpty)
        // The words stay on screen as the pending row until the read that brings the real comment.
        #expect(store.state.diff.comments?.content.pending?.body == "Name this.")
    }

    @Test("A suggestion rides along with the rows it replaces", .tags(.proposalJudgement))
    func acceptPostsTheSuggestion() async {
        let posted = LockIsolated<[Contribution]>([])
        let draft = Self.draft(line: 18, text: "line18", endLine: 19, suggestion: ["x", "y"])
        let store = judging(Self.popover(on: draft), writing: { contribution in posted.withValue { $0.append(contribution) } })

        await store.press(settling: .return, [.command])

        #expect(posted.value == [.remark(Annotation(
            path: Self.path,
            target: .newThread(line: 18),
            text: "Name this.",
            suggestion: Annotation.Suggestion(lines: 18..<20, original: ["line18", "line19"], replacement: ["x", "y"])
        ))])
    }

    @Test("A refusal keeps the proposal and puts its words in the composer with the host's sentence, and posting again lands", .tags(.proposalJudgement))
    func acceptRefused() async throws {
        let refusal = ReviewError.commandFailed(command: "POST /graphql", status: 422, message: "line must be part of the diff")
        let attempts = LockIsolated(0)
        let store = judging(Self.popover(), writing: { _ in
            let attempt = attempts.withValue { value -> Int in
                value += 1
                return value
            }
            if attempt == 1 { throw refusal }
        })

        await store.press(settling: .return, [.command])

        #expect(store.state.proposals.count == 1)
        #expect(store.state.diff.comments?.hasDraft == true)
        #expect(store.state.diff.comments?.content.draft?.body == "Name this.")
        #expect(store.state.diff.comments?.content.draft?.failure == refusal.localizedDescription)

        // The composer is open now, so the same key saves what is in it — and succeeds this time.
        await store.press(settling: .return, [.command])

        #expect(attempts.value == 2)
        #expect(store.state.proposals.isEmpty)
    }

    @Test("i opens the composer on the proposal's words, and posting the edited words takes the proposal out", .tags(.proposalJudgement))
    func editThenPost() async throws {
        let posted = LockIsolated<[Contribution]>([])
        let store = judging(Self.popover(), writing: { contribution in posted.withValue { $0.append(contribution) } })

        await store.press(settling: .i)
        #expect(store.state.diff.comments?.content.draft?.body == "Name this.")
        #expect(store.state.hintContext == .commentDraft)

        await store.send(.diff(.comments(.bodyChanged("Name this better."))))
        await store.press(settling: .return, [.command])

        #expect(posted.value == [.remark(Annotation(path: Self.path, target: .newThread(line: 12), text: "Name this better."))])
        #expect(store.state.proposals.isEmpty)
    }

    @Test("Esc out of the edit leaves the proposal as it was", .tags(.proposalJudgement))
    func editDiscarded() async {
        let store = judging(Self.popover())

        await store.press(settling: .i)
        await store.send(.diff(.comments(.bodyChanged("never mind"))))
        await store.press(settling: .escape)

        #expect(store.state.proposals.map(\.body) == ["Name this."])
        #expect(store.state.proposals.map(\.state) == [.proposed])
    }

    @Test("x turns a proposal down: it leaves the popover, and Claude Code can still read that it was", .tags(.proposalJudgement))
    func reject() async {
        let store = judging(Self.popover())

        await store.press(settling: .x)

        #expect(store.state.proposals.map(\.state) == [.rejected])
        #expect(store.state.threads.isEmpty)
        var after = store.state
        guard case let .comments(summary) = ask(.listComments(path: nil), &after) else {
            Issue.record("expected comments")
            return
        }
        #expect(summary.proposals.map(\.state) == [.rejected])
    }

    // MARK: - While a comment is on its way

    /// A store whose host keeps every write waiting until `gate` opens, so a test can do what a
    /// reviewer does in the seconds a comment spends on its way.
    private func holding(
        _ state: ReviewFeature.State,
        refusing refusal: (any Error)? = nil
    ) -> (store: TestStoreOf<ReviewFeature>, writes: LockIsolated<[Contribution]>, gate: WriteGate) {
        let writes = LockIsolated<[Contribution]>([])
        let gate = WriteGate()
        let store = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter.write = { _, contribution in
                writes.withValue { $0.append(contribution) }
                await gate.wait()
                if let refusal { throw refusal }
                return .posted
            }
            $0.reviewAdapter.changes = { _, _, _ in .finished }
        }
        store.exhaustivity = .off
        return (store, writes, gate)
    }

    /// `Esc` takes the popover away with the guard it keeps, and `c` brings a new one up.
    private func reopenComments(on store: TestStoreOf<ReviewFeature>) async {
        await store.press(.escape)
        await store.press(.c)
        await store.skipReceivedActions(strict: false)
    }

    @Test("A proposal on its way is not posted again from a popover opened since", .tags(.proposalJudgement))
    func acceptTwiceAcrossAReopenedPopover() async {
        let (store, writes, gate) = holding(Self.popover())

        await store.press(.return, [.command])
        await Task.megaYield()
        #expect(writes.value.count == 1)

        await reopenComments(on: store)
        await store.press(.return, [.command])
        await Task.megaYield()
        #expect(writes.value.count == 1)

        await gate.open()
        await store.settle()
        #expect(writes.value.count == 1)
        #expect(store.state.proposals.isEmpty)
    }

    @Test("The edited words of a proposal on its way are posted once, however the popover was left", .tags(.proposalJudgement))
    func editedWordsAcrossAReopenedPopover() async {
        let (store, writes, gate) = holding(Self.popover())

        await store.press(settling: .i)
        await store.send(.diff(.comments(.bodyChanged("Name this better."))))
        await store.press(.return, [.command])
        await Task.megaYield()
        #expect(writes.value.count == 1)

        await reopenComments(on: store)
        await store.press(.i)
        await store.press(.return, [.command])
        await Task.megaYield()
        #expect(writes.value.count == 1)

        await gate.open()
        await store.settle()
        #expect(writes.value == [.remark(Annotation(path: Self.path, target: .newThread(line: 12), text: "Name this better."))])
        #expect(store.state.proposals.isEmpty)
    }

    @Test("x cannot turn down a proposal that is already on its way to the host", .tags(.proposalJudgement))
    func rejectWhileItIsBeingPosted() async {
        let (store, writes, gate) = holding(Self.popover())

        await store.press(.return, [.command])
        await Task.megaYield()
        await reopenComments(on: store)
        await store.press(.x)

        #expect(store.state.proposals.map(\.state) == [.proposed])

        await gate.open()
        await store.settle()
        #expect(writes.value.count == 1)
        #expect(store.state.proposals.isEmpty)
    }

    @Test("Claude Code cannot change or take back a proposal while the reviewer is posting it", .tags(.proposalJudgement))
    func mcpLeavesAProposalOnItsWayAlone() async {
        let (store, writes, gate) = holding(Self.popover())
        let id = store.state.proposals[0].id

        await store.press(.return, [.command])
        await Task.megaYield()
        #expect(writes.value.count == 1)

        var during = store.state
        let posting = MCPAnswer.refused("The reviewer is posting that proposal right now.")
        #expect(ask(.updateProposal(id: id, body: "Other words."), &during) == posting)
        #expect(ask(.removeProposal(id: id), &during) == posting)
        #expect(during.proposals.map(\.body) == ["Name this."])

        await gate.open()
        await store.settle()
        var after = store.state
        #expect(ask(.removeProposal(id: id), &after) == .refused("No proposal has the id ‘\(id)’."))
    }

    @Test("A refusal that arrives after the popover was left brings the proposal back, with its words in the composer", .tags(.proposalJudgement))
    func refusedAfterTheLayerWasLeft() async {
        let refusal = ReviewError.commandFailed(command: "POST /graphql", status: 422, message: "line must be part of the diff")
        let (store, _, gate) = holding(Self.popover(), refusing: refusal)

        await store.press(.return, [.command])
        await Task.megaYield()
        await reopenComments(on: store)
        await gate.open()
        await store.settle()

        #expect(store.state.proposals.map(\.state) == [.proposed])
        #expect(store.state.postingProposals.isEmpty)
        #expect(store.state.threads.count == 1)
        #expect(store.state.diff.comments?.content.draft?.body == "Name this.")
    }

    @Test("A proposal the host took after the window moved to another review is still forgotten", .tags(.proposalJudgement))
    func postedAfterTheReviewWasLeft() async throws {
        var posting = Self.popover()
        let id = posting.proposals[0].id
        let annotation = try #require(posting.proposals[0].annotation(at: .line(12)))
        posting.beginPosting(id)
        let other = try #require(PullRequestLocator(owner: "octo", repository: "other", number: 9))
        let store = TestStore(initialState: ReviewFeature.State(review: .pullRequest(other))) {
            ReviewFeature()
        }
        store.exhaustivity = .off

        await store.send(.proposalPosted(.success(()), annotation, proposal: id, review: .demoPullRequest))

        @Shared(.proposals) var proposals: [String: [StoredProposal]] = [:]
        #expect(proposals.isEmpty)
        #expect(store.state.postingProposals.isEmpty)
    }

    @Test("A post cut off by leaving the review gives the proposal back, so the next open can post it", .tags(.proposalJudgement))
    func cancelledPostGivesTheProposalBack() async throws {
        let state = Self.popover()
        let id = state.proposals[0].id
        let started = AsyncStream.makeStream(of: Void.self)
        var store: StoreOf<ReviewFeature>? = Store(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter.write = { _, _ in
                started.continuation.yield()
                try await Task.never()
                return .posted
            }
            $0.reviewAdapter.changes = { _, _, _ in .finished }
        }
        store?.send(.keyPressed(KeyInput(.return, [.command])))
        for await _ in started.stream { break }
        #expect(state.postingProposals.contains(id))

        // What `.ifLet` does to the write when the window goes back to the chooser.
        store = nil
        try await Task.sleep(for: .milliseconds(50))

        #expect(state.postingProposals.isEmpty)
        #expect(state.proposals.map(\.id) == [id])
    }

    @Test("Two windows on one pull request post a proposal once, whichever accepts it second", .tags(.proposalJudgement))
    func acceptInTwoWindows() async {
        let state = Self.popover()
        let (first, firstWrites, gate) = holding(state)
        let (second, secondWrites, _) = holding(state)

        await first.press(.return, [.command])
        await Task.megaYield()
        await second.press(.return, [.command])
        await Task.megaYield()

        #expect(firstWrites.value.count == 1)
        #expect(secondWrites.value.isEmpty)
        await gate.open()
        await first.settle()
    }

    @Test("⌘⏎ over a hint ticks it off and posts nothing", .tags(.reviewerHints))
    func tickOffAHint() async {
        let store = TestStore(initialState: Self.popover(on: Self.draft(audience: .reviewer))) {
            ReviewFeature()
        }
        store.exhaustivity = .off

        await store.press(settling: .return, [.command])

        #expect(store.state.proposals.map(\.state) == [.done])
        #expect(store.state.threads.isEmpty)
    }

    @Test("Submitting names what is still open, and a landed submit empties the store", .tags(.proposalJudgement))
    func submitClearsTheStore() async {
        var state = Self.loaded()
        _ = ask(.addProposal(Self.draft()), &state)
        _ = ask(.addProposal(Self.draft(line: 14, text: "line14", audience: .reviewer)), &state)
        _ = ask(.addProposal(Self.draft(line: 15, text: "line15", audience: .reviewer)), &state)
        state.setProposalState(state.proposals[2].id, to: .done)
        let store = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter.changes = { _, _, _ in .finished }
        }
        store.exhaustivity = .off

        await store.press(settling: .return, [.command])

        #expect(store.state.submit?.overlayContent.openProposals == 1)
        #expect(store.state.submit?.overlayContent.openHints == 1)

        // A refused submit reaches no `reReadRequested`, so the store is untouched until one does.
        #expect(store.state.proposals.count == 3)
        await store.send(.submit(.delegate(.reReadRequested)))
        #expect(store.state.proposals.isEmpty)
        #expect(store.state.threads.isEmpty)
        #expect(store.state.proposalStore.isEmpty)
    }

    @Test("A working tree takes no proposals, and its store key is never written")
    func workingTreesHaveNone() {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [Self.file()]))

        #expect(state.proposals.isEmpty)
        #expect(state.threads.isEmpty)
        #expect(state.proposalStore.isEmpty)
    }
}
