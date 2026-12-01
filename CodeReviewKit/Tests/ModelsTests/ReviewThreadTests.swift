import Foundation
import Testing

@testable import Models

/// What a thread says about the work still in it, which the gutter marker's colour reads (#74).
@Suite("Review thread")
struct ReviewThreadTests {
    private func thread(_ comments: ReviewThread.Comment...) -> ReviewThread {
        ReviewThread(id: "thread", path: "Sources/File.swift", anchor: .line(3, side: .new), comments: comments)
    }

    private func comment(
        isDraft: Bool = false,
        proposal: ReviewThread.Proposal? = nil
    ) -> ReviewThread.Comment {
        ReviewThread.Comment(
            id: UUID().uuidString,
            author: proposal == nil ? "octocat" : "Claude",
            body: "words",
            createdAt: .distantPast,
            isDraft: isDraft,
            proposal: proposal
        )
    }

    private func proposal(_ state: ReviewThread.Proposal.State) -> ReviewThread.Proposal {
        ReviewThread.Proposal(audience: .developer, priority: .medium, state: state)
    }

    @Test("A published comment leaves nothing unsent")
    func publishedCommentIsNotDraft() {
        #expect(thread(comment()).hasDraftComment == false)
    }

    @Test("A draft comment is unsent work")
    func draftCommentIsDraft() {
        #expect(thread(comment(), comment(isDraft: true)).hasDraftComment == true)
    }

    @Test("An open proposal is unsent work, exactly like a draft")
    func openProposalIsDraft() {
        #expect(thread(comment(proposal: proposal(.proposed))).hasDraftComment == true)
    }

    @Test("A proposal the reviewer has judged leaves nothing unsent", arguments: [
        ReviewThread.Proposal.State.rejected,
        .done
    ])
    func judgedProposalIsNotDraft(state: ReviewThread.Proposal.State) {
        #expect(thread(comment(proposal: proposal(state))).hasDraftComment == false)
    }

    @Test("Comments carry no proposal unless one is given")
    func commentsDefaultToNoProposal() {
        #expect(comment().proposal == nil)
    }
}
