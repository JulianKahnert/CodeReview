import Foundation
import Models
import Testing

@testable import ReviewUI

/// Where a proposal hangs against the diff as it is now: the one rule that keeps Claude Code's words
/// off a line that says something else, and the thread the popover builds from them.
@Suite("Stored proposal", .tags(.claudeProposals))
struct StoredProposalTests {
    /// Ten lines of new side, numbered 10 to 19, as one hunk.
    private let file = hunked(
        "Sources/App.swift",
        newStart: 10,
        lines: (0..<10).map { index in
            .context(index, old: 10 + index, new: 10 + index, "    let value\(index) = \(index)")
        }
    )

    private func proposal(
        anchor: StoredProposal.Anchor = .line(12),
        lineText: String? = "    let value2 = 2",
        lineCount: Int = 1,
        original: [String]? = nil,
        suggestion: [String]? = nil,
        audience: ReviewThread.Proposal.Audience = .developer,
        state: ReviewThread.Proposal.State = .proposed
    ) -> StoredProposal {
        StoredProposal(
            id: "proposal-1",
            path: "Sources/App.swift",
            anchor: anchor,
            lineText: lineText,
            lineCount: lineCount,
            original: original,
            body: "Name this.",
            suggestion: suggestion,
            audience: audience,
            priority: .high,
            state: state,
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            head: "abc123"
        )
    }

    // MARK: - Resolution

    @Test("The exact line is where it hangs, whatever indentation the checkout used")
    func exactLineAnchors() {
        #expect(StoredProposal.resolve(line: 12, text: "    let value2 = 2", in: file) == .at(12))
        #expect(StoredProposal.resolve(line: 12, text: "let value2 = 2", in: file) == .at(12))
        #expect(StoredProposal.resolve(line: 12, text: "\tlet value2 = 2  ", in: file) == .at(12))
    }

    @Test("The same text found once within twenty lines re-hangs the proposal there")
    func movedWithinReach() {
        #expect(StoredProposal.resolve(line: 10, text: "let value5 = 5", in: file) == .moved(to: 15))
        #expect(StoredProposal.resolve(line: 18, text: "let value1 = 1", in: file) == .moved(to: 11))
    }

    @Test("A match further than twenty lines away is not the same line")
    func movedOutOfReach() {
        let far = hunked(
            "Sources/App.swift",
            newStart: 100,
            lines: [.context(0, old: 100, new: 100, "target"), .context(1, old: 101, new: 101, "other")]
        )

        // Line 79 is twenty-one lines above the only copy of the text, and shows no row of its own.
        #expect(StoredProposal.resolve(line: 79, text: "target", in: far) == .notShown)
        #expect(StoredProposal.resolve(line: 80, text: "target", in: far) == .moved(to: 100))
    }

    @Test("Two candidates are no answer: the proposal is refused instead of guessed")
    func ambiguousMatch() {
        let twins = hunked(
            "Sources/App.swift",
            newStart: 1,
            lines: [
                .context(0, old: 1, new: 1, "same"),
                .context(1, old: 2, new: 2, "different"),
                .context(2, old: 3, new: 3, "same")
            ]
        )

        #expect(StoredProposal.resolve(line: 2, text: "same", in: twins) == .mismatch(actual: "different"))
    }

    @Test("A line that reads differently is a mismatch carrying what it says, and one without a row is not shown")
    func mismatchAndNotShown() {
        #expect(StoredProposal.resolve(line: 12, text: "something else entirely", in: file) == .mismatch(actual: "    let value2 = 2"))
        #expect(StoredProposal.resolve(line: 40, text: "let value2 = 2", in: file) == .notShown)
        #expect(StoredProposal.resolve(line: 12, text: "let value2 = 2", in: nil) == .notShown)
    }

    @Test("A stored line the review does not show is not searched around, where a line Claude Code names is")
    func hiddenRowIsNotSearched() {
        let narrower = hunked(
            "Sources/App.swift",
            newStart: 20,
            lines: (0..<10).map { index in .context(index, old: 20 + index, new: 20 + index, index == 5 ? "return nil" : "line\(index)") }
        )

        #expect(StoredProposal.resolve(line: 12, text: "return nil", in: narrower) == .moved(to: 25))
        #expect(StoredProposal.resolveStored(line: 12, text: "return nil", in: narrower) == .notShown)
        #expect(StoredProposal.resolveStored(line: 21, text: "return nil", in: narrower) == .moved(to: 25))
        #expect(StoredProposal.resolveStored(line: 25, text: "return nil", in: narrower) == .at(25))
        #expect(StoredProposal.resolveStored(line: 12, text: "return nil", in: nil) == .notShown)
    }

    @Test("Removed lines are not rows: only the new side can be anchored to")
    func removedLinesHaveNoRow() {
        let withRemoval = hunked(
            "Sources/App.swift",
            newStart: 1,
            lines: [.removal(0, old: 1, "gone"), .addition(1, new: 1, "kept")]
        )

        #expect(StoredProposal.resolve(line: 1, text: "gone", in: withRemoval) == .mismatch(actual: "kept"))
        #expect(StoredProposal.newSideRows(of: withRemoval) == [1: "kept"])
    }

    // MARK: - The thread

    @Test("A proposal hangs as one comment by Claude, carrying its audience, priority and state")
    func threadShape() {
        let (thread, movedTo) = proposal().thread(in: [file], hostThreads: [])

        #expect(thread.id == "proposal-1")
        #expect(thread.path == "Sources/App.swift")
        #expect(thread.anchor == .line(12, side: .new))
        #expect(thread.isOutdated == false)
        #expect(movedTo == nil)
        let comment = thread.comments.first
        #expect(thread.comments.count == 1)
        #expect(comment?.id == "proposal-1")
        #expect(comment?.author == "Claude")
        #expect(comment?.body == "Name this.")
        #expect(comment?.isDraft == false)
        #expect(comment?.proposal == ReviewThread.Proposal(
            audience: .developer,
            priority: .high,
            state: .proposed,
            anchorText: "    let value2 = 2"
        ))
        // An open proposal reads as unsent work to the gutter marker.
        #expect(thread.hasDraftComment)
    }

    @Test("A proposal whose text moved hangs on the new line and says so")
    func threadFollowsAMove() {
        let (thread, movedTo) = proposal(anchor: .line(10), lineText: "let value5 = 5").thread(in: [file], hostThreads: [])

        #expect(thread.anchor == .line(15, side: .new))
        #expect(thread.isOutdated == false)
        #expect(movedTo == 15)
    }

    @Test("A line that stopped fitting reads outdated and keeps its number, and a file-level proposal needs none")
    func outdatedAndFileLevel() {
        let mismatched = proposal(lineText: "gone").thread(in: [file], hostThreads: []).0
        let onFile = proposal(anchor: .file, lineText: nil).thread(in: [file], hostThreads: []).0

        #expect(mismatched.isOutdated)
        #expect(mismatched.anchor == .line(12, side: .new))
        #expect(mismatched.markableLine == nil)
        #expect(onFile.isOutdated == false)
        #expect(onFile.anchor == .file)
    }

    @Test("A suggestion is outdated once any line it replaces reads differently or leaves the diff, not only its first")
    func suggestionChecksEveryReplacedLine() {
        let suggestion = proposal(
            lineCount: 2,
            original: ["    let value2 = 2", "    let value3 = 3"],
            suggestion: ["    let count = 2"]
        )
        let rewritten = hunked(
            "Sources/App.swift",
            newStart: 10,
            lines: (0..<10).map { index in
                .context(index, old: 10 + index, new: 10 + index, index == 3 ? "    let renamed = 3" : "    let value\(index) = \(index)")
            }
        )
        let cutShort = hunked(
            "Sources/App.swift",
            newStart: 10,
            lines: (0..<3).map { index in .context(index, old: 10 + index, new: 10 + index, "    let value\(index) = \(index)") }
        )

        #expect(suggestion.placement(in: [file], hostThreads: []) == .line(12))
        #expect(suggestion.placement(in: [rewritten], hostThreads: []) == .outdated)
        #expect(suggestion.placement(in: [cutShort], hostThreads: []) == .outdated)
    }

    @Test("A proposal on a file that left the review is outdated, whatever it is anchored to")
    func fileLeftTheReview() {
        let other = hunked("Sources/Other.swift", lines: [.addition(0, new: 1, "x")])

        #expect(proposal().thread(in: [other], hostThreads: []).0.isOutdated)
        #expect(proposal(anchor: .file, lineText: nil).thread(in: [], hostThreads: []).0.isOutdated)
    }

    @Test("A reply hangs where the thread it answers does, and is outdated once that thread is gone")
    func replyFollowsItsParent() {
        let parent = ReviewThread(id: "PRRT_1", path: "Sources/App.swift", anchor: .line(14, side: .new), comments: [])
        let reply = proposal(anchor: .reply(threadID: "PRRT_1"), lineText: nil)

        let (thread, _) = reply.thread(in: [file], hostThreads: [parent])
        let orphan = reply.thread(in: [file], hostThreads: []).0

        #expect(thread.anchor == .line(14, side: .new))
        #expect(thread.isOutdated == false)
        #expect(orphan.isOutdated)
    }

    @Test("A suggestion shows under the words in the fence GitHub would apply, and a deletion as an empty one")
    func displayBody() {
        #expect(proposal().displayBody == "Name this.")
        #expect(proposal(suggestion: ["let count = 2"]).displayBody == "Name this.\n\n```suggestion\nlet count = 2\n```")
        #expect(proposal(suggestion: ["a", "b"]).displayBody == "Name this.\n\n```suggestion\na\nb\n```")
        #expect(proposal(suggestion: []).displayBody == "Name this.\n\n```suggestion\n```")
    }

    // MARK: - Posting

    @Test("Posting a line proposal writes a thread at the line it now hangs on, carrying the suggestion's rows")
    func lineAnnotation() {
        let stored = proposal(
            lineCount: 2,
            original: ["    let value2 = 2", "    let value3 = 3"],
            suggestion: ["    let count = 2"]
        )

        let annotation = stored.annotation(at: .line(12))

        #expect(annotation == Annotation(
            path: "Sources/App.swift",
            target: .newThread(line: 12),
            text: "Name this.",
            suggestion: Annotation.Suggestion(
                lines: 12..<14,
                original: ["    let value2 = 2", "    let value3 = 3"],
                replacement: ["    let count = 2"]
            )
        ))
    }

    @Test("Posting a file-level or reply proposal writes the matching target, and an outdated one writes nothing")
    func otherAnnotations() {
        let fileLevel = proposal(anchor: .file, lineText: nil)
        let reply = proposal(anchor: .reply(threadID: "PRRT_1"), lineText: nil)

        #expect(fileLevel.annotation(at: .file)?.target == .wholeFile)
        #expect(reply.annotation(at: .reply(.line(3, side: .new)))?.target == .reply(threadID: "PRRT_1"))
        #expect(proposal().annotation(at: .outdated) == nil)
        #expect(fileLevel.annotation(at: .line(3)) == nil)
    }

    // MARK: - The file

    @Test("The record survives the file it is kept in")
    func codableRoundTrip() throws {
        let stored = [
            proposal(),
            proposal(anchor: .file, lineText: nil),
            proposal(anchor: .reply(threadID: "PRRT_1"), lineText: nil, suggestion: nil, audience: .reviewer, state: .done)
        ]

        let decoded = try JSONDecoder().decode([StoredProposal].self, from: JSONEncoder().encode(stored))

        #expect(decoded == stored)
    }
}
