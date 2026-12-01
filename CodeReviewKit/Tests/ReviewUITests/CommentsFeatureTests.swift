import ComposableArchitecture
import ConcurrencyExtras
import Foundation
import Models
import Testing

@testable import ReviewUI

/// The comment layer's own mechanics, over its own store: stepping the cursor,
/// opening and committing a draft, replying, and what a refusal leaves behind. What the *keys* do is
/// `ReviewFeatureTests`' and `ReviewKeysTests`' business — a press is resolved to a semantic before
/// it crosses a `Scope`.
@Suite("Comments feature")
@MainActor
struct CommentsFeatureTests {
    // MARK: - Reading

    @Test("The threads are listed in diff order, with the settled ones last", .tags(.reviewComments))
    func theOrderIsDiffOrderThenTheSettledOnes() {
        let state = CommentsFeature.State(
            threads: [
                thread("file", anchor: .file),
                thread("outdated", anchor: .line(20, side: .new), isOutdated: true),
                thread("resolved", anchor: .line(30, side: .new), isResolved: true),
                thread("later", anchor: .line(12, side: .new)),
                thread("earlier", anchor: .line(4, side: .new))
            ],
            path: "a.swift"
        )

        #expect(state.orderedThreads.map(\.id) == ["earlier", "later", "resolved", "outdated", "file"])
        // The cursor opens on the first entry, which is the first thing the reviewer reads.
        #expect(state.selection == "earlier")
    }

    @Test("A thread that is both resolved and outdated is filed as settled once")
    func resolutionOutranksOutdatedness() {
        let state = CommentsFeature.State(
            threads: [
                thread("both", anchor: .line(9, side: .old), isResolved: true, isOutdated: true),
                thread("open", anchor: .line(3, side: .new))
            ],
            path: "a.swift"
        )

        #expect(state.orderedThreads.map(\.id) == ["open", "both"])
    }

    @Test("j and k step the cursor in that order and stop at both ends")
    func theCursorWalksTheList() {
        var state = CommentsFeature.State(
            threads: [
                thread("one", anchor: .line(1, side: .new)),
                thread("two", anchor: .line(2, side: .new))
            ],
            path: "a.swift"
        )

        state.moveSelection(by: 1)
        #expect(state.selection == "two")
        // No wrap, and no roll into the next file: the layer's scope is this file.
        state.moveSelection(by: 1)
        #expect(state.selection == "two")
        state.moveSelection(by: -1)
        #expect(state.selection == "one")
        state.moveSelection(by: -1)
        #expect(state.selection == "one")
    }

    @Test("Only a rendered new-side anchor gives the popover a line to point at")
    func onlyARenderedAnchorHasALine() {
        var state = CommentsFeature.State(
            threads: [
                thread("new", anchor: .line(7, side: .new)),
                thread("old", anchor: .line(7, side: .old)),
                thread("outdated", anchor: .line(7, side: .new), isOutdated: true),
                thread("file", anchor: .file)
            ],
            path: "a.swift"
        )

        #expect(state.anchorLine == 7)
        for identifier in ["old", "outdated", "file"] {
            state.moveSelection(by: 1)
            #expect(state.selection == identifier)
            // No substitute row: the popover hangs on the banner instead, which the diff resolves
            // (ADR-008).
            #expect(state.anchorLine == nil)
        }
    }

    @Test("A live update keeps a selection whose thread survived and moves one whose did not")
    func theSelectionSurvivesAnUpdate() {
        var state = CommentsFeature.State(
            threads: [thread("one", anchor: .line(1, side: .new)), thread("two", anchor: .line(2, side: .new))],
            path: "a.swift"
        )
        state.moveSelection(by: 1)

        var survives = state.setThreads([thread("two", anchor: .line(2, side: .new))])
        #expect(survives)
        #expect(state.selection == "two")

        survives = state.setThreads([thread("three", anchor: .line(3, side: .new))])
        #expect(survives)
        #expect(state.selection == "three")

        // Nothing left to show and nothing being written: the layer has no reason to be up.
        survives = state.setThreads([])
        #expect(survives == false)
    }

    @Test("Another file's threads are not this layer's")
    func onlyThisFilesThreadsAreKept() {
        var state = CommentsFeature.State(threads: [], path: "a.swift")

        _ = state.setThreads([
            thread("mine", anchor: .line(1, side: .new), path: "a.swift"),
            thread("theirs", anchor: .line(1, side: .new), path: "b.swift")
        ])

        #expect(state.threads.map(\.id) == ["mine"])
    }

    @Test("A thread of nothing but pending comments is a draft, and its chip says so")
    func draftsCarryTheirChip() {
        let state = CommentsFeature.State(
            threads: [
                ReviewThread(
                    id: "draft",
                    path: "a.swift",
                    anchor: .line(1, side: .new),
                    comments: [comment("c1", isDraft: true, isMine: true)]
                ),
                ReviewThread(
                    id: "answered",
                    path: "a.swift",
                    anchor: .line(2, side: .new),
                    comments: [comment("c2"), comment("c3", isDraft: true, isMine: true)]
                )
            ],
            path: "a.swift"
        )

        let entries = state.content.entries
        #expect(entries.map(\.chip) == [.draft, nil, .draft])
        // A reply renders under the comment it answers.
        #expect(entries.map(\.isReply) == [false, false, true])
        // The whole thread is selected, not its first line alone.
        #expect(entries.map(\.selection) == [.active, .unselected, .unselected])
    }

    @Test("A resolved thread's chip is its own, and an outdated one's says the host moved on")
    func settledChips() {
        let state = CommentsFeature.State(
            threads: [
                thread("resolved", anchor: .line(1, side: .new), isResolved: true),
                thread("outdated", anchor: .line(2, side: .new), isOutdated: true)
            ],
            path: "a.swift"
        )

        #expect(state.content.entries.map(\.chip) == [.resolved, .outdated])
    }

    // MARK: - Writing

    @Test("i on a selected comment opens a reply, and it carries no suggestion", .tags(.commentReply))
    func aReplyIsProseAlone() async {
        let store = TestStore(
            initialState: CommentsFeature.State(threads: [thread("one", anchor: .line(1, side: .new))], path: "a.swift")
        ) {
            CommentsFeature()
        }

        await store.send(.replyRequested) {
            $0.openDraft(replying: true, seedingHunk: nil, at: nil)
        }
        #expect(store.state.hasDraft)
        #expect(store.state.content.draft?.kind == .reply)
        // GitHub's reply takes a body and no anchor, so there is nowhere for a suggestion to hang.
        #expect(store.state.content.draft?.suggestion == nil)

        await store.send(.bodyChanged("still true")) { $0.updateBody("still true") }
        await store.send(.commitRequested) {
            if let annotation = $0.closeDraft() {
                $0.beginSaving(annotation)
            }
        }
        await store.receive(\.delegate.annotateRequested)

        #expect(store.state.hasDraft == false)
    }

    @Test("The composer seeds the hunk's lines as a suggestion, and prose alone sends none", .tags(.commentComposer))
    func theComposerCarriesProseAndLines() async {
        let store = TestStore(initialState: CommentsFeature.State(threads: [], path: "a.swift")) {
            CommentsFeature()
        }

        await store.send(.draftRequested(seedingHunk: hunk(), at: 10)) {
            $0.openDraft(replying: false, seedingHunk: hunk(), at: 10)
        }
        #expect(store.state.content.draft?.suggestion == "line 10\nline 11")

        await store.send(.bodyChanged("rename this")) { $0.updateBody("rename this") }
        await store.send(.suggestionChanged("line TEN\nline 11")) { $0.updateSuggestion("line TEN\nline 11") }
        await store.send(.commitRequested) {
            if let annotation = $0.closeDraft() {
                $0.beginSaving(annotation)
            }
        }

        await store.receive(\.delegate.annotateRequested)
        #expect(store.state.hasDraft == false)
    }

    @Test("An untouched composer writes nothing at all")
    func anEmptyDraftWritesNothing() async {
        let store = TestStore(initialState: CommentsFeature.State(threads: [], path: "a.swift")) {
            CommentsFeature()
        }

        await store.send(.draftRequested(seedingHunk: hunk(), at: 10)) {
            $0.openDraft(replying: false, seedingHunk: hunk(), at: 10)
        }
        // No prose, and the lines exactly as they were: there is nothing to say.
        await store.send(.commitRequested) { _ = $0.closeDraft() }

        #expect(store.state.hasDraft == false)
        #expect(store.state.isSaving == false)
    }

    @Test("Prose alone is enough, and untouched lines ride along with nothing")
    func proseWithoutAChangeIsStillAComment() {
        var state = CommentsFeature.State(threads: [], path: "a.swift")
        state.openDraft(replying: false, seedingHunk: hunk(), at: 10)
        state.updateBody("  why is this here?  ")

        let annotation = state.closeDraft()

        #expect(annotation?.text == "why is this here?")
        #expect(annotation?.suggestion == nil)
        #expect(annotation?.target == .newThread(line: 10))
    }

    @Test("A new thread with no line is the file's own, and drops a seeded suggestion")
    func aDraftWithNoLineIsTheFilesOwn() {
        var state = CommentsFeature.State(threads: [], path: "a.swift")
        // A hunk is passed and deliberately ignored: a file-level remark names no lines, so there
        // is nothing for GitHub to apply a suggestion to.
        state.openDraft(replying: false, seedingHunk: hunk(), at: nil)
        state.updateBody("this file is doing two jobs")

        let annotation = state.closeDraft()

        #expect(annotation?.target == .wholeFile)
        #expect(annotation?.suggestion == nil)
        #expect(annotation?.text == "this file is doing two jobs")
    }

    @Test("A changed block is a suggestion carrying the lines it stands in for")
    func aChangedBlockBecomesASuggestion() {
        var state = CommentsFeature.State(threads: [], path: "a.swift")
        state.openDraft(replying: false, seedingHunk: hunk(), at: 10)
        state.updateSuggestion("line TEN\nline 11")

        let annotation = state.closeDraft()

        #expect(annotation?.suggestion == Annotation.Suggestion(
            lines: 10..<12,
            original: ["line 10", "line 11"],
            replacement: ["line TEN", "line 11"]
        ))
    }

    @Test("An emptied block is GitHub's delete form, not a blank line")
    func anEmptiedBlockIsADeletion() {
        var state = CommentsFeature.State(threads: [], path: "a.swift")
        state.openDraft(replying: false, seedingHunk: hunk(), at: 10)
        state.updateSuggestion("  \n ")

        // A block with nothing in it is how "remove these lines" is spelled; one holding a blank
        // line replaces them with a blank line, which is a different suggestion.
        #expect(state.closeDraft()?.suggestion?.replacement == [])
    }

    @Test("Esc throws the draft away and writes nothing")
    func discardingWritesNothing() async {
        let store = TestStore(initialState: CommentsFeature.State(threads: [], path: "a.swift")) {
            CommentsFeature()
        }

        await store.send(.draftRequested(seedingHunk: hunk(), at: 10)) {
            $0.openDraft(replying: false, seedingHunk: hunk(), at: 10)
        }
        await store.send(.bodyChanged("never mind")) { $0.updateBody("never mind") }
        await store.send(.discarded) { _ = $0.closeDraft() }

        #expect(store.state.hasDraft == false)
    }

    @Test("Throwing a composer away does not call back a comment already in flight")
    func discardingDoesNotUndoASaveInFlight() async {
        let store = TestStore(initialState: CommentsFeature.State(threads: [], path: "a.swift")) {
            CommentsFeature()
        }
        store.exhaustivity = .off

        await store.send(.draftRequested(seedingHunk: hunk(), at: 10))
        await store.send(.bodyChanged("once"))
        await store.send(.commitRequested)
        #expect(store.state.isSaving)

        // The keys cannot reach this while a write is in flight — the parent's guard is what stops
        // them — and if something else does, the write is still on its way: reporting it finished
        // would let a refusal re-open a draft the reviewer had thrown away.
        await store.send(.discarded)
        #expect(store.state.isSaving)
    }

    @Test("The comment stays in the list while it sends, until the read that brings it", .tags(.pendingComment))
    func theCommentStaysOnScreenWhileItSends() throws {
        var state = CommentsFeature.State(threads: [], path: "a.swift")
        state.openDraft(replying: false, seedingHunk: hunk(), at: 10)
        state.updateBody("rename this")
        state.updateSuggestion("line TEN\nline 11")

        let sent = state.closeDraft()
        let annotation = try #require(sent)
        state.beginSaving(annotation)

        // The composer is gone and the words are not: this is the gap the popover used to leave
        // empty.
        #expect(state.hasDraft == false)
        #expect(state.content.pending?.body == "rename this")
        #expect(state.content.pending?.suggestion == "line TEN\nline 11")
        #expect(state.content.pending?.isSending == true)

        state.finishSaving(annotation)
        // The host has it, and the row stays: clearing it here is what makes the comment blink out
        // and back in one poll later.
        #expect(state.content.pending?.isSending == true)
        #expect(state.isSaving == false)

        // The read that brings the real comment is what takes the row down.
        _ = state.setThreads([thread("posted", anchor: .line(10, side: .new))])
        #expect(state.pending == nil)
    }

    @Test("A refusal the composer cannot take back stays in the list", .tags(.pendingComment))
    func aRefusalWithTheComposerTakenStaysInTheList() {
        let refusal = ReviewError.commandFailed(
            command: "POST /graphql addPullRequestReviewThread",
            status: 422,
            message: "pull_request_review_thread.line must be part of the diff"
        )
        var state = CommentsFeature.State(threads: [], path: "a.swift")
        // The layer this refusal belongs to was left and re-opened, and a second comment is being
        // written in it — so the words have no composer to go back to.
        state.openDraft(replying: false, seedingHunk: nil, at: 11)
        state.updateBody("and this one")

        state.rejectSaving(annotation(text: "rename this"), with: refusal)

        #expect(state.content.draft?.body == "and this one")
        #expect(state.content.pending?.body == "rename this")
        #expect(state.content.pending?.failure == refusal.localizedDescription)
        #expect(state.content.pending?.isSending == false)
        // A refused row is the only account of those words left, so no read takes it down.
        _ = state.setThreads([thread("posted", anchor: .line(10, side: .new))])
        #expect(state.pending != nil)
    }

    @Test("A landed comment never claims another file's refusal parked in the same list",
          .tags(.pendingComment))
    func aSuccessDoesNotClaimAParkedRefusal() throws {
        let refusal = ReviewError.commandFailed(
            command: "POST /graphql addPullRequestReviewThread",
            status: 422,
            message: "pull_request_review_thread.line must be part of the diff"
        )
        var state = CommentsFeature.State(threads: [], path: "b.swift")
        state.openDraft(replying: false, seedingHunk: nil, at: 3)
        state.updateBody("about b")
        let sent = state.closeDraft()
        let own = try #require(sent)
        state.beginSaving(own)

        // Another file's write is refused while this one is still on its way.
        state.rejectSaving(annotation(text: "about a"), with: refusal)
        state.finishSaving(own)

        // The answer belongs to a comment that is no longer the one on screen, so it must not mark
        // the refusal sent — the next read would take the only account of those words down.
        _ = state.setThreads([thread("posted", anchor: .line(3, side: .new), path: "b.swift")])
        #expect(state.content.pending?.body == "about a")
        #expect(state.content.pending?.otherPath == "a.swift")
    }

    @Test("A refused comment keeps the layer open and the reviewer's words in the composer")
    func aRefusalKeepsTheWords() async {
        let refusal = ReviewError.commandFailed(
            command: "POST /graphql addPullRequestReviewThread",
            status: 422,
            message: "pull_request_review_thread.line must be part of the diff"
        )
        let store = TestStore(initialState: CommentsFeature.State(threads: [], path: "a.swift")) {
            CommentsFeature()
        }
        store.exhaustivity = .off

        await store.send(.draftRequested(seedingHunk: hunk(), at: 10))
        await store.send(.bodyChanged("rename this"))
        await store.send(.commitRequested)
        let annotation = Annotation(path: "a.swift", target: .newThread(line: 10), text: "rename this")
        await store.send(.saved(.failure(refusal), annotation))

        // The host's own sentence, and the words back where they were typed — nothing is lost.
        #expect(store.state.failure == refusal.localizedDescription)
        #expect(store.state.content.draft?.body == "rename this")
        #expect(store.state.isSaving == false)
        // The words are in the composer, so nothing stands in for them in the list as well.
        #expect(store.state.content.pending == nil)
    }

    @Test("A second save while the comment is in flight is swallowed, not a comment written twice")
    func savingSwallowsASecondCommit() async {
        let store = TestStore(initialState: CommentsFeature.State(threads: [], path: "a.swift")) {
            CommentsFeature()
        }
        store.exhaustivity = .off

        await store.send(.draftRequested(seedingHunk: hunk(), at: 10))
        await store.send(.bodyChanged("once"))
        await store.send(.commitRequested)
        #expect(store.state.isSaving)

        // No draft left to commit, and the guard on `isSaving` besides.
        await store.send(.commitRequested)
        await store.send(.draftRequested(seedingHunk: nil, at: 10))
        #expect(store.state.hasDraft == false)
    }

    // MARK: - Claude Code's proposals

    @Test("A proposal says where it comes from and how much it matters, a human's comment says neither", .tags(.claudeProposals))
    func proposalTags() {
        let state = CommentsFeature.State(
            threads: [
                proposalThread("high", line: 1, audience: .developer, priority: .high),
                proposalThread("hint", line: 2, audience: .reviewer, priority: .low),
                proposalThread("medium", line: 3, audience: .developer, priority: .medium),
                thread("person", anchor: .line(4, side: .new))
            ],
            path: "a.swift"
        )

        #expect(state.content.entries.map(\.tags) == [[.proposal, .highPriority], [.hint, .lowPriority], [.proposal], []])
    }

    @Test("An outdated proposal keeps its tags and adds the host's outdated chip", .tags(.claudeProposals))
    func outdatedProposalChip() {
        let state = CommentsFeature.State(
            threads: [proposalThread("old", line: 1, audience: .developer, priority: .high, isOutdated: true)],
            path: "a.swift"
        )

        #expect(state.content.entries.map(\.chip) == [.outdated])
        #expect(state.content.entries.map(\.tags) == [[.proposal, .highPriority]])
    }

    @Test("At one line the high proposals come first and the low ones last, and the diff order stays primary", .tags(.claudeProposals))
    func priorityOrdersWithinALine() {
        let state = CommentsFeature.State(
            threads: [
                thread("person", anchor: .line(5, side: .new)),
                proposalThread("low", line: 5, audience: .developer, priority: .low),
                proposalThread("medium", line: 5, audience: .developer, priority: .medium),
                proposalThread("high", line: 5, audience: .developer, priority: .high),
                proposalThread("lowEarlier", line: 3, audience: .developer, priority: .low)
            ],
            path: "a.swift"
        )

        #expect(state.orderedThreads.map(\.id) == ["lowEarlier", "person", "high", "medium", "low"])
    }

    @Test("The selected thread's proposal is what the keys act on", .tags(.claudeProposals))
    func selectedProposal() {
        var state = CommentsFeature.State(
            threads: [
                thread("person", anchor: .line(1, side: .new)),
                proposalThread("claude", line: 2, audience: .reviewer, priority: .high)
            ],
            path: "a.swift"
        )

        #expect(state.selectedProposal == nil)
        state.moveSelection(by: 1)
        #expect(state.selectedProposal == ReviewThread.Proposal(
            audience: .reviewer,
            priority: .high,
            state: .proposed,
            anchorText: "text of claude"
        ))
    }

    @Test("A composer opened on a proposal carries its words, and posting it hands the proposal on", .tags(.proposalJudgement))
    func editedProposalIsAdopted() async {
        let suggestion = Annotation.Suggestion(lines: 10..<12, original: ["a", "b"], replacement: ["A"])
        let seeded = Annotation(path: "a.swift", target: .newThread(line: 10), text: "Name this.", suggestion: suggestion)
        var state = CommentsFeature.State(threads: [], path: "a.swift")
        state.openDraft(seeding: seeded, proposal: "proposal-1")
        let store = TestStore(initialState: state) { CommentsFeature() }
        store.exhaustivity = .off

        #expect(store.state.content.draft?.body == "Name this.")
        #expect(store.state.content.draft?.suggestion == "A")
        await store.send(.bodyChanged("Name this better."))
        await store.send(.commitRequested)

        await store.receive(\.delegate.proposalAdopted)
        #expect(store.state.pending?.proposalID == "proposal-1")
        #expect(store.state.pending?.annotation.text == "Name this better.")
        #expect(store.state.pending?.annotation.suggestion?.replacement == ["A"])
    }

    @Test("A proposal on its way to the host is not listed twice: the pending row stands for it", .tags(.proposalJudgement))
    func theSendingProposalIsLeftOutOfTheList() throws {
        var state = CommentsFeature.State(
            threads: [
                proposalThread("claude", line: 2, audience: .developer, priority: .high),
                thread("person", anchor: .line(1, side: .new))
            ],
            path: "a.swift"
        )
        let posting = Annotation(path: "a.swift", target: .newThread(line: 2), text: "words")

        state.beginSaving(posting, proposal: "claude")

        #expect(state.content.entries.map(\.id) == ["person-c"])
        #expect(state.orderedThreads.map(\.id) == ["person"])
        #expect(state.content.pending?.body == "words")

        // Refused with the composer free: the words go back into it, and the proposal is listed again.
        state.rejectSaving(posting, with: ReviewError.writeFailed(path: "a.swift", reason: "refused"))
        #expect(state.content.entries.map(\.id) == ["person-c", "claude"])
        #expect(state.content.draft?.body == "words")
        #expect(state.draft?.proposalID == "claude")
    }

    @Test("A refusal parked in the list leaves the proposal on the list too, so it can still be judged", .tags(.proposalJudgement))
    func aParkedRefusalDoesNotHideTheProposal() {
        var state = CommentsFeature.State(
            threads: [proposalThread("claude", line: 2, audience: .developer, priority: .high)],
            path: "a.swift"
        )
        let posting = Annotation(path: "a.swift", target: .newThread(line: 2), text: "words")
        // The layer was left and re-opened while the words travelled, and a second draft holds the
        // composer, so the refused words cannot go back into it.
        state.openDraft(replying: false, seedingHunk: nil, at: 3)
        state.rejectSaving(posting, proposal: "claude", with: ReviewError.writeFailed(path: "a.swift", reason: "refused"))

        #expect(state.content.pending?.failure != nil)
        #expect(state.pending?.proposalID == "claude")
        #expect(state.content.entries.map(\.id) == ["claude"])
    }

    @Test("A refusal that finds the layer re-opened still names the proposal the words came from", .tags(.proposalJudgement))
    func theAnswerCarriesTheProposal() {
        var state = CommentsFeature.State(threads: [], path: "a.swift")
        let posting = Annotation(path: "a.swift", target: .newThread(line: 2), text: "words")

        state.rejectSaving(posting, proposal: "claude", with: ReviewError.writeFailed(path: "a.swift", reason: "refused"))

        #expect(state.draft?.proposalID == "claude")
        #expect(state.content.draft?.body == "words")
    }

    @Test("A suggestion is split off the words and set against the rows it replaces", .tags(.claudeProposals))
    func suggestionAsDiff() throws {
        let claude = proposalThread(
            "claude",
            line: 4,
            audience: .developer,
            priority: .medium,
            body: "Clear it after the await.\n\n```suggestion\nretry = nil\n```",
            original: ["let retry = cached"]
        )
        let state = CommentsFeature.State(threads: [claude], path: "a.swift")

        let entry = try #require(state.content.entries.first)
        #expect(entry.body == "Clear it after the await.")
        #expect(entry.suggestion == CommentContent.Suggestion(line: 4, original: ["let retry = cached"], replacement: ["retry = nil"]))
    }

    @Test("A person's suggestion shows its new rows alone: the list knows neither the old rows nor where they start")
    func personsSuggestion() throws {
        let person = thread("person", anchor: .line(7, side: .new), body: "```suggestion\nlet a = 1\nlet b = 2\n```")
        let state = CommentsFeature.State(threads: [person], path: "a.swift")

        let entry = try #require(state.content.entries.first)
        #expect(entry.body.isEmpty)
        #expect(entry.suggestion == CommentContent.Suggestion(line: nil, original: [], replacement: ["let a = 1", "let b = 2"]))
    }

    @Test("A remark with no suggestion keeps its words untouched")
    func remarkWithoutSuggestion() throws {
        let state = CommentsFeature.State(threads: [thread("person", anchor: .line(1, side: .new))], path: "a.swift")

        let entry = try #require(state.content.entries.first)
        #expect(entry.body == "a remark")
        #expect(entry.suggestion == nil)
    }

    // MARK: - Fixtures

    private func proposalThread(
        _ id: String,
        line: Int,
        audience: ReviewThread.Proposal.Audience,
        priority: ReviewThread.Proposal.Priority,
        state: ReviewThread.Proposal.State = .proposed,
        isOutdated: Bool = false,
        body: String = "words",
        original: [String]? = nil
    ) -> ReviewThread {
        ReviewThread(
            id: id,
            path: "a.swift",
            anchor: .line(line, side: .new),
            isOutdated: isOutdated,
            comments: [
                ReviewThread.Comment(
                    id: id,
                    author: "Claude",
                    body: body,
                    createdAt: Date(timeIntervalSince1970: 1_760_000_000),
                    proposal: ReviewThread.Proposal(
                        audience: audience,
                        priority: priority,
                        state: state,
                        anchorText: "text of \(id)",
                        original: original
                    )
                )
            ]
        )
    }

    private func thread(
        _ id: String,
        anchor: ReviewThread.Anchor,
        path: String = "a.swift",
        isResolved: Bool = false,
        isOutdated: Bool = false,
        body: String = "a remark"
    ) -> ReviewThread {
        ReviewThread(
            id: id,
            path: path,
            anchor: anchor,
            isResolved: isResolved,
            isOutdated: isOutdated,
            comments: [comment("\(id)-c", body: body)]
        )
    }

    private func annotation(text: String) -> Annotation {
        Annotation(path: "a.swift", target: .newThread(line: 10), text: text)
    }

    private func comment(
        _ id: String,
        isDraft: Bool = false,
        isMine: Bool = false,
        body: String = "a remark"
    ) -> ReviewThread.Comment {
        ReviewThread.Comment(
            id: id,
            author: isMine ? "me" : "octocat",
            body: body,
            createdAt: Date(timeIntervalSince1970: 1_760_000_000),
            isDraft: isDraft,
            isMine: isMine
        )
    }

    /// Two new-side lines starting at 10, which is the slice a composer seeds from.
    private func hunk() -> DiffHunk {
        DiffHunk(
            id: 0,
            oldStart: 10,
            oldCount: 1,
            newStart: 10,
            newCount: 2,
            heading: "",
            lines: [
                .removal(0, old: 10, "line ten"),
                .addition(1, new: 10, "line 10"),
                .context(2, old: 11, new: 11, "line 11")
            ]
        )
    }
}
