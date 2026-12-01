import Foundation
import Models
import Testing
import TestSupport

@testable import ReviewAdapterGitHub

/// Authoring in a pull request is one call: a comment, optionally carrying a suggestion, optionally
/// answering a thread — all of it on the viewer's pending review (ADR-010). What is tested
/// here is the arithmetic in between: the precondition, the anchor, the fence, and the one case
/// GitHub will not take. Reading the comments back is at the foot of the file.
@Suite("GitHub edits and comments")
struct GitHubEditTests {
    // MARK: - Writing to a file, which a pull request has none of

    @Test("A file edit is refused: a pull request's content is the author's", .tags(.suggestionComment))
    func aTextContributionIsRefused() async throws {
        let review = try ReviewRef.pullRequest(gitHubLocator())
        let edit = FileEdit(
            path: "a.swift",
            lines: 1..<2,
            replacement: ["x"],
            expecting: ["y"],
            hasTrailingNewline: true
        )

        await #expect(throws: ReviewError.writeFailed(
            path: "a.swift",
            reason: "a pull request's files are the author's; a change is offered as a suggestion in a comment"
        )) {
            try await ReviewAdapter.gitHubPullRequest.write(review, .text(TextContribution(edit)))
        }
    }

    // MARK: - The precondition, at the host

    @Test("A suggestion whose lines still say what the reviewer saw is sent", .tags(.commentComposer))
    func theSoundPrecondition() throws {
        try GitHubPullRequest.verify(
            Annotation.Suggestion(lines: 2..<3, original: ["two"], replacement: ["TWO"]),
            of: "a.swift",
            against: BlobText("one\ntwo\nthree\n")
        )
    }

    @Test("A suggestion against lines that have moved is stale, not something to guess at")
    func aMovedHeadConflicts() {
        let suggestion = Annotation.Suggestion(lines: 2..<3, original: ["two"], replacement: ["TWO"])

        #expect(throws: ReviewError.editConflicted(path: "a.swift")) {
            try GitHubPullRequest.verify(suggestion, of: "a.swift", against: BlobText("one\nsomething else\nthree\n"))
        }
        // Past the end of the file is the same answer.
        #expect(throws: ReviewError.editConflicted(path: "a.swift")) {
            try GitHubPullRequest.verify(suggestion, of: "a.swift", against: BlobText("one\n"))
        }
    }

    @Test("Only the lines of the host's own patch can be commented on")
    func anchorableLinesComeFromTheHostsPatch() {
        let entry = GitHubAPI.FileEntry(
            filename: "a.swift",
            status: "modified",
            previousFilename: nil,
            sha: "blobsha",
            patch: """
            @@ -8,6 +8,7 @@
             line 8
             line 9
            -line 10
            +line ten
            +line eleven
             line 11
             line 12
            """
        )

        // Context and additions have a new-side line; a removal does not, and neither does anything
        // this app widened the patch to.
        #expect(GitHubPullRequest.anchorableLines(of: entry) == [8, 9, 10, 11, 12, 13])
    }

    // MARK: - What lands on GitHub

    @Test("A comment at a line of the host's diff is a plain comment, not a suggestion")
    func aCommentIsPlain() async throws {
        let host = try editHost()

        try await GitHubPullRequest.annotate(
            Annotation(path: "a.swift", target: .newThread(line: 10), text: "why is this here?"),
            from: host.api
        )

        let thread = try #require(host.calls.value.last)
        #expect(thread.names("addPullRequestReviewThread"))
        #expect(thread.body.contains("why is this here?"))
        #expect(thread.body.contains("suggestion") == false)
        #expect(thread.body.contains("line: $line"))
        #expect(thread.body.contains("side: RIGHT"))
        // Nothing was published: the thread went to the review that is still pending.
        #expect(thread.body.contains("PRR_pending"))
    }

    @Test("A comment carrying a suggestion sends the prose and the applicable block under it")
    func aSuggestionRidesUnderTheProse() async throws {
        let host = try editHost()

        try await GitHubPullRequest.annotate(
            Annotation(
                path: "a.swift",
                target: .newThread(line: 10),
                text: "rename this",
                suggestion: Annotation.Suggestion(lines: 10..<11, original: ["line ten"], replacement: ["line TEN"])
            ),
            from: host.api
        )

        let thread = try #require(host.calls.value.last)
        #expect(thread.body.contains("rename this\\n\\n```suggestion\\nline TEN\\n```"))
        #expect(thread.body.contains("\"line\":10"))
        // One line, so both ends are the same and GitHub reads it as a one-line suggestion.
        #expect(thread.body.contains("startLine") == false)
    }

    @Test("A multi-line suggestion carries both ends of the range")
    func aMultiLineSuggestion() async throws {
        let host = try editHost()

        try await GitHubPullRequest.annotate(
            Annotation(
                path: "a.swift",
                target: .newThread(line: 9),
                text: "fold these",
                suggestion: Annotation.Suggestion(
                    lines: 9..<11,
                    original: ["line 9", "line ten"],
                    replacement: ["nine", "ten"]
                )
            ),
            from: host.api
        )

        let thread = try #require(host.calls.value.last)
        #expect(thread.body.contains("startLine: $startLine"))
        #expect(thread.body.contains("startSide: RIGHT"))
        #expect(thread.body.contains("\"startLine\":9"))
        #expect(thread.body.contains("\"line\":10"))
    }

    @Test("A comment in a context this app widened to falls back to a file comment, never to nothing")
    func aCommentOutsideTheHostsDiffFallsBack() async throws {
        let host = try editHost()

        // Line 2 is in the file, and nowhere in GitHub's own three-line patch.
        try await GitHubPullRequest.annotate(
            Annotation(
                path: "a.swift",
                target: .newThread(line: 2),
                text: "this one too",
                suggestion: Annotation.Suggestion(lines: 2..<3, original: ["line 2"], replacement: ["TWO"])
            ),
            from: host.api
        )

        let thread = try #require(host.calls.value.last)
        #expect(thread.body.contains("subjectType: FILE"))
        #expect(thread.body.contains("Line 2:"))
        #expect(thread.body.contains("this one too"))
        // A `suggestion` fence at file level is one GitHub cannot apply, so the block goes plain.
        #expect(thread.body.contains("suggestion") == false)
    }

    @Test("A prose comment outside the host's diff names its line and falls back too")
    func aProseCommentFallsBack() async throws {
        let host = try editHost()

        try await GitHubPullRequest.annotate(
            Annotation(path: "a.swift", target: .newThread(line: 2), text: "and this"),
            from: host.api
        )

        let thread = try #require(host.calls.value.last)
        #expect(thread.body.contains("subjectType: FILE"))
        #expect(thread.body.contains("Line 2:\\n\\nand this"))
    }

    @Test("A multi-line fallback names both ends of the range")
    func aMultiLineFallbackNamesTheRange() async throws {
        let host = try editHost()

        try await GitHubPullRequest.annotate(
            Annotation(
                path: "a.swift",
                target: .newThread(line: 2),
                text: "",
                suggestion: Annotation.Suggestion(
                    lines: 2..<4,
                    original: ["line 2", "line 3"],
                    replacement: ["TWO", "THREE"]
                )
            ),
            from: host.api
        )

        #expect(host.calls.value.last?.body.contains("Lines 2–3:") == true)
    }

    @Test("A whole-file remark goes straight to the host's FILE subject", .tags(.wholeFileComment))
    func aWholeFileRemarkIsAFileThread() async throws {
        let host = try editHost()

        try await GitHubPullRequest.annotate(
            Annotation(path: "a.swift", target: .wholeFile, text: "this file is doing two jobs"),
            from: host.api
        )

        let threads = host.calls.value.filter { $0.names("addPullRequestReviewThread") }
        // One attempt, not the anchored-then-fallback pair: nothing here wanted a line.
        #expect(threads.count == 1)
        #expect(threads.last?.body.contains("subjectType: FILE") == true)
        #expect(threads.last?.body.contains("line: $line") == false)
        // The prose as it was typed — the "Line N:" heading belongs to a comment that wanted a line.
        #expect(threads.last?.body.contains("this file is doing two jobs") == true)
        #expect(threads.last?.body.contains("Line ") == false)
    }

    @Test("A host that refuses the anchor gets the comment as a file comment instead")
    func aRefusedAnchorFallsBack() async throws {
        let host = try editHost(refusingThreads: "pull_request_review_thread.line must be part of the diff")

        try await GitHubPullRequest.annotate(
            Annotation(path: "a.swift", target: .newThread(line: 10), text: "here"),
            from: host.api
        )

        // Two attempts: the anchored one, then the file-level one. The reviewer's work is not dropped.
        let threads = host.calls.value.filter { $0.names("addPullRequestReviewThread") }
        #expect(threads.count == 2)
        #expect(threads.last?.body.contains("subjectType: FILE") == true)
    }

    @Test("A deletion is a suggestion with nothing in it, which is how GitHub spells ‘remove these’")
    func aDeletionIsAnEmptySuggestion() async throws {
        let host = try editHost()

        try await GitHubPullRequest.annotate(
            Annotation(
                path: "a.swift",
                target: .newThread(line: 10),
                text: "",
                suggestion: Annotation.Suggestion(lines: 10..<11, original: ["line ten"], replacement: [])
            ),
            from: host.api
        )

        // An *empty* block, with no line between the fences: a block holding one blank line is how
        // GitHub spells "replace these with a blank line", which is a different suggestion.
        #expect(host.calls.value.last?.body.contains("```suggestion\\n```") == true)
        #expect(host.calls.value.last?.body.contains("```suggestion\\n\\n```") == false)
    }

    @Test("A suggestion over no lines at all is refused rather than turned into a range")
    func anEmptyRangeIsRefused() async throws {
        let host = try editHost()

        // The composer cannot produce one — it seeds a hunk's whole new side — but the type permits
        // it, and `5..<5` as a closed range is a trap rather than an error.
        await #expect(throws: ReviewError.editConflicted(path: "a.swift")) {
            try await GitHubPullRequest.annotate(
                Annotation(
                    path: "a.swift",
                    target: .newThread(line: 5),
                    text: "insert this",
                    suggestion: Annotation.Suggestion(lines: 5..<5, original: [], replacement: ["added"])
                ),
                from: host.api
            )
        }
    }

    @Test("A suggestion whose content is itself fenced gets a longer fence, so nothing closes early")
    func fencedContentWidensTheFence() async throws {
        let host = try editHost()

        try await GitHubPullRequest.annotate(
            Annotation(
                path: "a.swift",
                target: .newThread(line: 10),
                text: "",
                suggestion: Annotation.Suggestion(
                    lines: 10..<11,
                    original: ["line ten"],
                    replacement: ["```swift", "let x = 1", "```"]
                )
            ),
            from: host.api
        )

        // Three backticks in the content would close the block after `let x = 1`, and GitHub would
        // commit the remainder as content when the author applied it.
        let thread = try #require(host.calls.value.last)
        #expect(thread.body.contains("````suggestion\\n```swift\\nlet x = 1\\n```\\n````"))
    }

    @Test("Plain content keeps the three-backtick fence, on the suggestion and on the fallback")
    func plainContentKeepsThreeBackticks() async throws {
        let host = try editHost()

        try await GitHubPullRequest.annotate(
            Annotation(
                path: "a.swift",
                target: .newThread(line: 10),
                text: "",
                suggestion: Annotation.Suggestion(lines: 10..<11, original: ["line ten"], replacement: ["LINE TEN"])
            ),
            from: host.api
        )
        let suggestion = try #require(host.calls.value.last)
        #expect(suggestion.body.contains("```suggestion\\nLINE TEN\\n```"))
        #expect(suggestion.body.contains("````") == false)

        // Line 2 is outside GitHub's own patch, so this one goes to the file-level fallback — whose
        // plain code block carries content just as capable of closing a fence.
        try await GitHubPullRequest.annotate(
            Annotation(
                path: "a.swift",
                target: .newThread(line: 2),
                text: "",
                suggestion: Annotation.Suggestion(
                    lines: 2..<3,
                    original: ["line 2"],
                    replacement: ["```", "still content"]
                )
            ),
            from: host.api
        )
        let fallback = try #require(host.calls.value.last)
        #expect(fallback.body.contains("subjectType: FILE"))
        #expect(fallback.body.contains("````\\n```\\nstill content\\n````"))
    }

    @Test("A file the pull request no longer changes cannot carry a suggestion")
    func aSuggestionOnAFileOutsideThePullRequest() async throws {
        let host = try editHost()

        await #expect(throws: ReviewError.editConflicted(path: "elsewhere.swift")) {
            try await GitHubPullRequest.annotate(
                Annotation(
                    path: "elsewhere.swift",
                    target: .newThread(line: 1),
                    text: "",
                    suggestion: Annotation.Suggestion(lines: 1..<2, original: ["y"], replacement: ["x"])
                ),
                from: host.api
            )
        }
    }

    @Test("A review that has no pending review yet gets one created for it")
    func aPendingReviewIsCreatedWhenThereIsNone() async throws {
        let host = try editHost(pending: nil)

        try await GitHubPullRequest.annotate(
            Annotation(path: "a.swift", target: .newThread(line: 10), text: "here"),
            from: host.api
        )

        #expect(host.calls.value.contains(where: { $0.names("addPullRequestReview(input") }))
        #expect(host.calls.value.last?.body.contains("PRR_created") == true)
    }

    // MARK: - Replying

    @Test("A reply is addressed to the thread and reaches nothing in the diff", .tags(.commentReply))
    func aReplyCarriesTheThreadID() async throws {
        let host = try editHost()

        try await GitHubPullRequest.annotate(
            Annotation(path: "a.swift", target: .reply(threadID: "PRRT_7"), text: "still true"),
            from: host.api
        )

        let reply = try #require(host.calls.value.last)
        #expect(reply.names("addPullRequestReviewThreadReply"))
        #expect(reply.body.contains("\"thread\":\"PRRT_7\""))
        #expect(reply.body.contains("still true"))
        #expect(reply.body.contains("PRR_pending"))
        // A reply asks nothing about the diff: no file list, no blob, no anchoring.
        #expect(host.paths.contains { $0.contains("/files") } == false)
    }

    // MARK: - Reading the comments back

    @Test("Every thread is read, over as many pages as the host has", .tags(.reviewComments))
    func threadsArePaginated() async throws {
        let host = try gitHubHost { call in
            guard call.body.contains("reviewThreads") else { return .json(GitHubFixtures.pullRequest()) }
            let isFirstPage = !call.body.contains("\"after\":\"cursor1\"")
            return .graphQL(GitHubFixtures.reviewThreads(
                isFirstPage
                    ? [.init(id: "T1", path: "a.swift", line: 10)]
                    : [.init(id: "T2", path: "b.swift", line: 4)],
                nextCursor: isFirstPage ? "cursor1" : nil
            ))
        }

        let threads = try await host.api.reviewThreads()

        #expect(threads.map(\.id) == ["T1", "T2"])
        #expect(threads.first?.anchor == .line(10, side: .new))
    }

    @Test("Which side a thread hangs on comes from the host, never from an assumption")
    func diffSideIsCarriedBothWays() async throws {
        let host = try threadHost([
            .init(id: "T_new", path: "a.swift", line: 10, side: "RIGHT"),
            .init(id: "T_old", path: "a.swift", line: 7, side: "LEFT")
        ])

        let threads = try await host.api.reviewThreads()

        #expect(threads.map(\.anchor) == [.line(10, side: .new), .line(7, side: .old)])
        // A removed-side thread has no row to mark, and must not borrow the new side's.
        #expect(threads.last?.markableLine == nil)
    }

    @Test("A thread about the file carries no line, and an outdated one keeps its anchor unmarked")
    func fileLevelAndOutdatedThreads() async throws {
        let host = try threadHost([
            .init(id: "T_file", path: "a.swift", line: nil, subjectType: "FILE"),
            .init(id: "T_outdated", path: "a.swift", line: 10, isOutdated: true)
        ])

        let threads = try await host.api.reviewThreads()

        #expect(threads.first?.anchor == .file)
        #expect(threads.first?.markableLine == nil)
        #expect(threads.last?.anchor == .line(10, side: .new))
        #expect(threads.last?.markableLine == nil)
    }

    @Test("A pending comment is a draft, and so is the thread it was replied into")
    func draftsAreToldApart() async throws {
        let host = try threadHost([
            .init(id: "T_draft", path: "a.swift", line: 10, comments: [("mine", "PENDING", true)]),
            .init(
                id: "T_published",
                path: "a.swift",
                line: 11,
                comments: [("theirs", "SUBMITTED", false), ("mine", "PENDING", true)]
            )
        ])

        let threads = try await host.api.reviewThreads()

        #expect(threads.first?.hasDraftComment == true)
        #expect(threads.first?.comments.first?.isMine == true)
        // A thread already on the pull request still holds unsent work when a reply is pending
        // under it, and the marker says so.
        #expect(threads.last?.hasDraftComment == true)
        #expect(threads.last?.comments.map(\.isDraft) == [false, true])
    }

    @Test("A thread read that fails costs the comments and not the review")
    func aFailedThreadReadCostsOnlyTheComments() async throws {
        let host = try commentlessHost()

        let changes = try await GitHubPullRequest.changeSet(
            from: host.api,
            context: GitHubPullRequest.hostContext,
            range: .all,
            overlay: MarkOverlay(),
            cache: BlobCache()
        )

        // The files that arrived are real: the review opens, without its comments.
        #expect(changes.files.map(\.path) == ["a.swift"])
        // Absent rather than empty, so nothing above the seam has to read a banner to tell a pull
        // request with no comments from one whose comments were not read.
        #expect(changes.threads == nil)
        #expect(changes.notice == .commentsUnavailable)
    }

    @Test("A notice that withholds nothing does not take the comments' place", .tags(.reviewComments))
    func theCommentFailureOutranksTheWholePullRequest() async throws {
        let host = try commentlessHost(lastReviewed: nil)

        let changes = try await GitHubPullRequest.changeSet(
            from: host.api,
            context: GitHubPullRequest.hostContext,
            range: .sinceLastReview,
            overlay: MarkOverlay(),
            cache: BlobCache()
        )

        // "Showing the whole pull request" announces more content, not less, so it must not be the
        // reason the missing comments go unsaid.
        #expect(changes.notice == .commentsUnavailable)
    }

    @Test("A withheld file list outranks the comments, which the answer carries as absent", .tags(.reviewComments))
    func aTruncatedListOutranksTheCommentFailure() async throws {
        let host = try commentlessHost(changedFiles: 700)

        let changes = try await GitHubPullRequest.changeSet(
            from: host.api,
            context: GitHubPullRequest.hostContext,
            range: .all,
            overlay: MarkOverlay(),
            cache: BlobCache()
        )

        #expect(changes.notice == .truncated(shown: 1, total: 700))
        // The failure the banner had no room for is still on the answer, which is what keeps the
        // review from mistaking it for a pull request nobody has commented on.
        #expect(changes.threads == nil)
    }

    // MARK: - The verdict

    @Test(
        "Each verdict is submitted as GitHub's own event",
        arguments: [
            (ReviewVerdict.approve, "APPROVE"),
            (.requestChanges, "REQUEST_CHANGES"),
            (.comment, "COMMENT")
        ]
    )
    func verdictsAreSubmitted(verdict: ReviewVerdict, event: String) async throws {
        let host = try editHost()

        try await GitHubPullRequest.submitReview(verdict, comment: "", from: host.api)

        let submission = try #require(host.calls.value.last)
        #expect(submission.names("submitPullRequestReview"))
        #expect(submission.body.contains("\"event\":\"\(event)\""))
        #expect(submission.body.contains("PRR_pending"))
    }

    @Test("Submitting without a pending review creates one and submits that")
    func submittingWithoutAPendingReview() async throws {
        let host = try editHost(pending: nil)

        try await GitHubPullRequest.submitReview(.approve, comment: "", from: host.api)

        #expect(host.calls.value.contains(where: { $0.names("addPullRequestReview(input") }))
        #expect(host.calls.value.last?.body.contains("PRR_created") == true)
    }

    @Test("The verdict carries the comment as the review's body, and none at all when there is none",
          .tags(.verdictComment))
    func theCommentIsSubmittedAsTheBody() async throws {
        let host = try editHost()

        try await GitHubPullRequest.submitReview(.requestChanges, comment: "Two lines are wrong", from: host.api)
        let commented = try #require(host.calls.value.last)
        #expect(commented.names("submitPullRequestReview"))
        #expect(commented.body.contains("\"body\":\"Two lines are wrong\""))

        // Asserted on its absence rather than on the payload: the cases above check what a
        // submission *contains*, so a `body` field that appeared empty would leave them green.
        try await GitHubPullRequest.submitReview(.approve, comment: "", from: host.api)
        let wordless = try #require(host.calls.value.last)
        #expect(wordless.names("submitPullRequestReview"))
        #expect(wordless.body.contains("body") == false)

        // GitHub refuses a wordless Comment but accepts a wordless Request changes, same as Approve.
        try await GitHubPullRequest.submitReview(.requestChanges, comment: "", from: host.api)
        let wordlessRequestChanges = try #require(host.calls.value.last)
        #expect(wordlessRequestChanges.names("submitPullRequestReview"))
        #expect(wordlessRequestChanges.body.contains("body") == false)
    }

    @Test("The host's own words are what a refused submission says")
    func aRefusedSubmissionSurfacesTheMessage() async throws {
        let host = try editHost(refusingSubmission: "Can not approve your own pull request")

        await #expect(
            throws: ReviewError.commandFailed(
                command: "POST /graphql submitPullRequestReview",
                status: 200,
                message: "Can not approve your own pull request"
            )
        ) {
            try await GitHubPullRequest.submitReview(.approve, comment: "", from: host.api)
        }
    }

    // MARK: - Fixtures

    /// A twenty-line file whose tenth line changed, and a host that answers every call the comment
    /// path makes: the pull request, its file list, the file itself, and the GraphQL operations.
    private func editHost(
        pending: String? = "PRR_pending",
        refusingThreads: String? = nil,
        refusingSubmission: String? = nil
    ) throws -> GitHubHost {
        let blob = (1...20).map { $0 == 10 ? "line ten" : "line \($0)" }.joined(separator: "\n") + "\n"
        let patch = """
        @@ -7,7 +7,7 @@
         line 7
         line 8
         line 9
        -line 10
        +line ten
         line 11
         line 12
         line 13
        """

        return try gitHubHost { call in
            if call.path.contains("/files") {
                return .json(GitHubFixtures.list([GitHubFixtures.file("a.swift", patch: patch)]))
            }
            if call.path.contains("/contents/") {
                return .json(blob)
            }
            guard call.path.contains("/graphql") else { return .json(GitHubFixtures.pullRequest()) }

            if call.body.contains("addPullRequestReviewThread(input"), let refusingThreads,
               !call.body.contains("subjectType: FILE") {
                return .graphQLError(refusingThreads)
            }
            if call.body.contains("submitPullRequestReview"), let refusingSubmission {
                return .graphQLError(refusingSubmission)
            }
            if call.body.contains("addPullRequestReview(input") {
                return .graphQL("{\"addPullRequestReview\": {\"pullRequestReview\": {\"id\": \"PRR_created\"}}}")
            }
            if call.body.contains("viewerLatestReview") {
                return .graphQL(GitHubFixtures.node(pending: pending))
            }
            return .graphQL("{\"thread\": {\"id\": \"PRRT_1\"}}")
        }
    }

    /// A host that answers every call the read makes except the comments', which it refuses.
    private func commentlessHost(changedFiles: Int = 1, lastReviewed: String? = nil) throws -> GitHubHost {
        try gitHubHost { call in
            if call.body.contains("reviewThreads") {
                return .graphQLError("Something went wrong while executing your query")
            }
            if call.body.contains("viewerLatestReview") {
                return .graphQL(GitHubFixtures.node(lastReviewed: lastReviewed, pending: "PRR_pending"))
            }
            if call.body.contains("viewerViewedState") {
                return .graphQL(GitHubFixtures.viewedStates([]))
            }
            if call.path.contains("/files") {
                return .json(GitHubFixtures.list([GitHubFixtures.file("a.swift", patch: "@@ -1,1 +1,1 @@\n-a\n+b")]))
            }
            return .json(GitHubFixtures.pullRequest(changedFiles: changedFiles))
        }
    }

    /// A host that answers the thread read with one page and nothing else.
    private func threadHost(_ threads: [GitHubFixtures.Thread]) throws -> GitHubHost {
        try gitHubHost { call in
            guard call.body.contains("reviewThreads") else { return .json(GitHubFixtures.pullRequest()) }
            return .graphQL(GitHubFixtures.reviewThreads(threads))
        }
    }
}
