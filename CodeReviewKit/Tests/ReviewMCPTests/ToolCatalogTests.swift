import ConcurrencyExtras
import Dependencies
import DependenciesTestSupport
import Foundation
import Models
import Testing

@testable import ReviewMCP

/// The seven tools as Claude Code meets them: what each one is called, what it accepts, and what
/// it says back — with a window standing in for the app.
@Suite("Tool catalog", .tags(.mcpTools), .dependencies {
    $0.gitHubTokenStore.read = { "token" }
    $0.continuousClock = TestClock()
})
struct ToolCatalogTests {
    private static let url = "https://github.com/octo/widget/pull/7"

    private let review: ReviewRef
    private let router = MCPRouter()

    init() throws {
        review = .pullRequest(try #require(PullRequestLocator(owner: "octo", repository: "widget", number: 7)))
    }

    /// A window on the review that records every call and answers each with `answer`.
    private func window(
        answering answer: @escaping @Sendable (MCPCall) -> MCPAnswer = { _ in .refused("unscripted") }
    ) -> (calls: LockIsolated<[MCPCall]>, stop: @Sendable () -> Void) {
        let calls = LockIsolated<[MCPCall]>([])
        let requests = router.requests(showing: review)
        let listening = Task {
            for await request in requests {
                calls.withValue { $0.append(request.call) }
                request.answer(answer(request.call))
            }
        }
        return (calls, { listening.cancel() })
    }

    private func call(_ name: String, _ arguments: [String: Any]) async throws -> ToolOutcome {
        let data = try JSONSerialization.data(withJSONObject: arguments)
        return await ToolCatalog(router: router).call(name, arguments: data)
    }

    // MARK: - Definitions

    @Test("The seven tools, with the annotations the surface promises")
    func definitionsAndAnnotations() {
        let flags = ToolCatalog.definitions.map { ($0.name, $0.readOnly, $0.destructive, $0.idempotent) }

        #expect(flags.map(\.0) == [
            "review_list", "review_open", "changes_list", "comments_list", "comment_add", "comment_update", "comment_remove"
        ])
        #expect(flags.filter(\.1).map(\.0) == ["review_list", "changes_list", "comments_list"])
        #expect(flags.filter(\.2).map(\.0) == ["comment_remove"])
        #expect(flags.filter(\.3).map(\.0) == ["comment_update"])
    }

    @Test("Every input schema is a JSON object type that requires what the tool cannot work without")
    func schemasRequireTheirArguments() throws {
        let expected: [String: [String]] = [
            "review_list": [],
            "review_open": ["review"],
            "changes_list": ["review"],
            "comments_list": ["review"],
            "comment_add": ["audience", "body", "path", "review"],
            "comment_update": ["body", "id", "review"],
            "comment_remove": ["id", "review"]
        ]

        for definition in ToolCatalog.definitions {
            let schema = try #require(
                JSONSerialization.jsonObject(with: Data(definition.inputSchema.utf8)) as? [String: Any],
                "\(definition.name) has a schema that is not a JSON object"
            )
            #expect(schema["type"] as? String == "object", "\(definition.name)")
            let required = (schema["required"] as? [String] ?? []).sorted()
            #expect(required == expected[definition.name], "\(definition.name)")
        }
    }

    // MARK: - The review argument

    @Test(
        "A working-tree path is refused by every tool that takes a review, with the sentence that says why",
        arguments: ["review_open", "changes_list", "comments_list", "comment_add", "comment_update", "comment_remove"],
        ["/Users/me/repo", "~/code/repo", "file:///Users/me/repo"]
    )
    func workingTreesAreRefused(tool: String, path: String) async throws {
        let outcome = try await call(tool, [
            "review": path, "path": "a.swift", "body": "words", "audience": "developer", "id": "proposal-1"
        ])

        #expect(outcome == ToolOutcome(
            text: "Working-tree reviews are not available to Claude Code yet; CodeReview takes proposals on pull requests only.",
            isError: true
        ))
    }

    @Test("A pull request is named by its URL, by a tab of it, or by owner/name#number", arguments: [
        "https://github.com/octo/widget/pull/7",
        "https://github.com/octo/widget/pull/7/files",
        "octo/widget#7",
        "  octo/widget#7\n"
    ])
    func pullRequestForms(_ form: String) async throws {
        let (calls, stop) = window { _ in .changes(MCPChangesSummary(head: nil, range: .all, truncated: nil, files: [])) }
        defer { stop() }

        let outcome = try await call("changes_list", ["review": form])

        #expect(outcome.isError == false)
        #expect(calls.value == [.listChanges])
    }

    @Test("Anything else is refused with the forms that would have worked", arguments: ["", "octo/widget", "https://example.com/x", "pull 7"])
    func unknownForms(_ form: String) async throws {
        let outcome = try await call("changes_list", ["review": form])

        #expect(outcome.isError)
        #expect(outcome.text.contains("https://github.com/owner/name/pull/123, or owner/name#123"))
    }

    // MARK: - Reading

    @Test("review_list reports each pull request on screen with its title and head")
    func reviewList() async throws {
        let (_, stop) = window { _ in
            .described(MCPReviewSummary(review: review, title: "Add the server", head: "abc123"))
        }
        defer { stop() }

        let outcome = try await call("review_list", [:])

        #expect(outcome == ToolOutcome(
            text: #"{"reviews":[{"head":"abc123","review":"\#(Self.url)","title":"Add the server"}]}"#,
            isError: false
        ))
    }

    @Test("review_list with nothing open is an empty list, not an error")
    func reviewListWithNothingOpen() async throws {
        let outcome = try await call("review_list", [:])

        #expect(outcome == ToolOutcome(text: #"{"reviews":[]}"#, isError: false))
    }

    @Test("review_open reports a pull request that is already on screen")
    func reviewOpenAlreadyShown() async throws {
        let (_, stop) = window()
        defer { stop() }

        let outcome = try await call("review_open", ["review": Self.url])

        #expect(outcome == ToolOutcome(text: #"{"review":"\#(Self.url)","status":"alreadyOpen"}"#, isError: false))
    }

    @Test("review_open with no window to take the address passes the router's sentence on")
    func reviewOpenWithoutAWindow() async throws {
        let outcome = try await call("review_open", ["review": Self.url])

        #expect(outcome == ToolOutcome(
            text: "CodeReview has no window open. Ask the reviewer to open one with ⌘N, then call review_open again.",
            isError: true
        ))
    }

    @Test("review_open reports a pull request a chooser window took")
    func reviewOpenThroughTheChooser() async throws {
        let chooser = router.requests(showing: nil)
        let taking = Task {
            for await request in chooser {
                request.answer(.accepted)
                // The chooser installs the review, which is a window now showing it.
                _ = router.requests(showing: review)
            }
        }
        defer { taking.cancel() }

        let outcome = try await call("review_open", ["review": Self.url])

        #expect(outcome == ToolOutcome(text: #"{"review":"\#(Self.url)","status":"opened"}"#, isError: false))
    }

    @Test("changes_list names the head, the range, the truncation and each file's lines")
    func changesList() async throws {
        let (calls, stop) = window { _ in
            .changes(MCPChangesSummary(
                head: "abc123",
                range: .sinceLastReview,
                truncated: .init(shown: 300, total: 700),
                files: [
                    MCPChangedFile(path: "Sources/A.swift", change: .modified, isViewed: true, lineSpans: [3...9, 20...24]),
                    MCPChangedFile(path: "Sources/B.swift", change: .renamed(from: "Sources/Old.swift"), isViewed: false, lineSpans: [])
                ]
            ))
        }
        defer { stop() }

        let outcome = try await call("changes_list", ["review": Self.url])

        #expect(calls.value == [.listChanges])
        #expect(outcome == ToolOutcome(
            text: """
                {"files":[\
                {"change":"modified","lines":[[3,9],[20,24]],"path":"Sources/A.swift","previousPath":null,"viewed":true},\
                {"change":"renamed","lines":[],"path":"Sources/B.swift","previousPath":"Sources/Old.swift","viewed":false}\
                ],"head":"abc123","range":"sinceLastReview","review":"\(Self.url)","truncated":{"shown":300,"total":700}}
                """,
            isError: false
        ))
    }

    @Test("changes_list says null where nothing was cut off")
    func changesListWithoutTruncation() async throws {
        let (_, stop) = window { _ in .changes(MCPChangesSummary(head: nil, range: .all, truncated: nil, files: [])) }
        defer { stop() }

        let outcome = try await call("changes_list", ["review": Self.url])

        #expect(outcome.text == #"{"files":[],"head":null,"range":"all","review":"\#(Self.url)","truncated":null}"#)
    }

    @Test("comments_list carries the host's threads and every proposal, judged ones included")
    func commentsList() async throws {
        let thread = ReviewThread(
            id: "PRRT_1",
            path: "Sources/A.swift",
            anchor: .line(12, side: .new),
            isResolved: true,
            comments: [ReviewThread.Comment(id: "c1", author: "octocat", body: "Why?", createdAt: .distantPast, isDraft: true)]
        )
        let (calls, stop) = window { _ in
            .comments(MCPCommentsSummary(threads: [thread], proposals: [
                MCPProposalSummary(
                    id: "proposal-1",
                    path: "Sources/A.swift",
                    line: 12,
                    lineText: "let x = 1",
                    replyTo: nil,
                    audience: .developer,
                    priority: .high,
                    state: .rejected,
                    body: "Name it.",
                    suggestion: ["let count = 1"],
                    isOutdated: false
                ),
                MCPProposalSummary(
                    id: "proposal-2",
                    path: "Sources/A.swift",
                    line: nil,
                    lineText: nil,
                    replyTo: "PRRT_1",
                    audience: .reviewer,
                    priority: .low,
                    state: .done,
                    body: "Check it.",
                    suggestion: nil,
                    isOutdated: true
                )
            ]))
        }
        defer { stop() }

        let outcome = try await call("comments_list", ["review": Self.url, "path": "Sources/A.swift"])

        #expect(calls.value == [.listComments(path: "Sources/A.swift")])
        #expect(outcome == ToolOutcome(
            text: """
                {"proposals":[\
                {"audience":"developer","body":"Name it.","id":"proposal-1","line":12,"lineText":"let x = 1","outdated":false,\
                "path":"Sources/A.swift","priority":"high","replyTo":null,"state":"rejected","suggestion":"let count = 1\\n"},\
                {"audience":"reviewer","body":"Check it.","id":"proposal-2","line":null,"lineText":null,"outdated":true,\
                "path":"Sources/A.swift","priority":"low","replyTo":"PRRT_1","state":"done","suggestion":null}\
                ],"threads":[\
                {"comments":[{"author":"octocat","body":"Why?","draft":true}],"id":"PRRT_1","line":12,"outdated":false,\
                "path":"Sources/A.swift","resolved":true,"side":"new"}\
                ]}
                """,
            isError: false
        ))
    }

    // MARK: - Writing

    @Test("comment_add hands the window a draft with the defaults filled in, and reports where it landed")
    func commentAdd() async throws {
        let (calls, stop) = window { _ in .added(MCPAddReceipt(id: "proposal-1", line: 14, movedFrom: 12, head: "abc123")) }
        defer { stop() }

        let outcome = try await call("comment_add", [
            "review": Self.url, "path": "Sources/A.swift", "body": "Name it.", "audience": "developer",
            "line": 12, "lineText": "let x = 1", "endLine": 13, "suggestion": "let count = 1\n", "head": "abc123"
        ])

        #expect(calls.value == [.addProposal(MCPProposalDraft(
            path: "Sources/A.swift",
            target: .line(12, text: "let x = 1", endLine: 13),
            body: "Name it.",
            audience: .developer,
            priority: .medium,
            suggestion: ["let count = 1"],
            head: "abc123"
        ))])
        #expect(outcome == ToolOutcome(text: #"{"head":"abc123","id":"proposal-1","line":14,"movedFrom":12}"#, isError: false))
    }

    @Test("comment_add without a line comments on the file, and with replyTo answers a thread")
    func commentAddTargets() async throws {
        let (calls, stop) = window { _ in .added(MCPAddReceipt(id: "proposal-1", line: nil, movedFrom: nil, head: nil)) }
        defer { stop() }

        let file = try await call("comment_add", [
            "review": Self.url, "path": "a.swift", "body": "Whole file.", "audience": "reviewer", "priority": "low"
        ])
        _ = try await call("comment_add", [
            "review": Self.url, "path": "a.swift", "body": "Reply.", "audience": "developer", "replyTo": "PRRT_1"
        ])

        #expect(file.text == #"{"head":null,"id":"proposal-1","line":null,"movedFrom":null}"#)
        #expect(calls.value.map { call -> MCPProposalDraft.Target? in
            guard case let .addProposal(draft) = call else { return nil }
            return draft.target
        } == [.file, .reply(threadID: "PRRT_1")])
    }

    @Test("A suggestion is lines: empty deletes, and a closing newline does not open another", arguments: [
        ("", [] as [String]),
        ("a", ["a"]),
        ("a\nb", ["a", "b"]),
        ("a\nb\n", ["a", "b"]),
        ("\n", [""]),
        ("a\n\nb", ["a", "", "b"])
    ])
    func suggestionLines(text: String, expected: [String]) async throws {
        let (calls, stop) = window { _ in .added(MCPAddReceipt(id: "p", line: 1, movedFrom: nil, head: nil)) }
        defer { stop() }

        _ = try await call("comment_add", [
            "review": Self.url, "path": "a.swift", "body": "Change it.", "audience": "developer",
            "line": 1, "lineText": "x", "suggestion": text
        ])

        guard case let .addProposal(draft)? = calls.value.first else {
            Issue.record("the window heard nothing")
            return
        }
        #expect(draft.suggestion == expected)
    }

    @Test("comment_add refuses what a window could not make sense of, before any window hears of it", arguments: [
        (["body": ""], "The body cannot be empty."),
        (["body": "  \n"], "The body cannot be empty."),
        (["body": String(repeating: "x", count: 60_001)], "The body is longer than 60,000 characters."),
        (["line": 3, "replyTo": "PRRT_1", "lineText": "x"], "Give either line or replyTo, not both: a reply stays on its thread's line."),
        (["line": 3], "lineText is required with line: pass that line's exact text."),
        (["line": 3, "lineText": "a\nb"], "lineText is one line of text."),
        (["line": 0, "lineText": "x"], "line starts at 1."),
        (["line": 5, "lineText": "x", "endLine": 4], "endLine must not be smaller than line."),
        (["line": 3, "lineText": "x", "endLine": 1_003, "suggestion": "y"], "A suggestion replaces at most 1,000 lines; endLine is further than that below line."),
        (["line": 3, "lineText": "x", "endLine": Int.max, "suggestion": "y"], "A suggestion replaces at most 1,000 lines; endLine is further than that below line."),
        (["line": 3, "lineText": "x", "endLine": 5], "endLine is only for a suggestion; a remark without one sits on line alone."),
        (["endLine": 4], "endLine needs line."),
        (["suggestion": "x"], "A suggestion needs a line to replace."),
        (["line": 3, "lineText": "x", "suggestion": "y", "audience": "reviewer"], "A hint to the reviewer carries no suggestion.")
    ] as [([String: any Sendable], String)])
    func commentAddRules(overrides: [String: any Sendable], sentence: String) async throws {
        let (calls, stop) = window()
        defer { stop() }
        var arguments: [String: Any] = ["review": Self.url, "path": "a.swift", "body": "words", "audience": "developer"]
        arguments.merge(overrides) { _, new in new }

        let outcome = try await call("comment_add", arguments)

        #expect(outcome == ToolOutcome(text: sentence, isError: true))
        #expect(calls.value.isEmpty)
    }

    @Test("A suggestion may replace a thousand lines and not one more")
    func suggestionSpanLimit() async throws {
        let (calls, stop) = window { _ in .added(MCPAddReceipt(id: "proposal-1", line: 3, movedFrom: nil, head: nil)) }
        defer { stop() }
        let arguments: [String: Any] = [
            "review": Self.url, "path": "a.swift", "body": "Change it.", "audience": "developer",
            "line": 3, "lineText": "x", "suggestion": "y"
        ]

        let allowed = try await call("comment_add", arguments.merging(["endLine": 1_002]) { _, new in new })
        let refused = try await call("comment_add", arguments.merging(["endLine": 1_003]) { _, new in new })

        #expect(allowed.isError == false)
        #expect(refused.isError)
        #expect(calls.value.count == 1)
    }

    @Test("comment_update and comment_remove name the proposal back")
    func updateAndRemove() async throws {
        let (calls, stop) = window { call in
            switch call {
            case let .updateProposal(id, _): .updated(id: id)
            case let .removeProposal(id): .removed(id: id)
            default: .refused("unexpected")
            }
        }
        defer { stop() }

        let updated = try await call("comment_update", ["review": Self.url, "id": "proposal-1", "body": "Better words."])
        let removed = try await call("comment_remove", ["review": Self.url, "id": "proposal-1"])

        #expect(calls.value == [.updateProposal(id: "proposal-1", body: "Better words."), .removeProposal(id: "proposal-1")])
        #expect(updated == ToolOutcome(text: #"{"id":"proposal-1","updated":true}"#, isError: false))
        #expect(removed == ToolOutcome(text: #"{"id":"proposal-1","removed":true}"#, isError: false))
    }

    @Test("comment_update holds the new words to the same rules as comment_add")
    func updateChecksTheBody() async throws {
        let (calls, stop) = window()
        defer { stop() }

        let outcome = try await call("comment_update", ["review": Self.url, "id": "proposal-1", "body": ""])

        #expect(outcome == ToolOutcome(text: "The body cannot be empty.", isError: true))
        #expect(calls.value.isEmpty)
    }

    // MARK: - Failures

    @Test("A window's refusal is the tool's error, in the window's words")
    func windowRefusal() async throws {
        let (_, stop) = window { _ in .refused("The reviewer has already judged that proposal.") }
        defer { stop() }

        let outcome = try await call("comment_remove", ["review": Self.url, "id": "proposal-1"])

        #expect(outcome == ToolOutcome(text: "The reviewer has already judged that proposal.", isError: true))
    }

    @Test("A review no window shows is refused with the way to open it")
    func nobodyShowingTheReview() async throws {
        let outcome = try await call("changes_list", ["review": Self.url])

        #expect(outcome == ToolOutcome(
            text: "No window in CodeReview shows octo/widget #7. Call review_open with its URL first.",
            isError: true
        ))
    }

    @Test("An unknown tool is named and the real ones listed")
    func unknownTool() async throws {
        let outcome = try await call("review_delete", [:])

        #expect(outcome.isError)
        #expect(outcome.text.hasPrefix("There is no tool called “review_delete”."))
        #expect(outcome.text.contains("comment_remove"))
    }

    @Test("An argument that is missing, mistyped or out of range is named", arguments: [
        ("changes_list", [:] as [String: any Sendable], "The argument “review” is required."),
        ("comment_add", ["review": url, "path": "a", "body": "b", "audience": "maintainer"], "The argument “audience” must be developer or reviewer."),
        ("comment_add", ["review": url, "path": "a", "body": "b", "audience": "developer", "priority": "urgent"], "The argument “priority” must be high, medium or low."),
        ("comment_add", ["review": url, "path": "a", "body": "b", "audience": "developer", "line": "five"], "The argument “line” has the wrong type."),
        ("comment_remove", ["review": url, "id": 7], "The argument “id” has the wrong type.")
    ] as [(String, [String: any Sendable], String)])
    func badArguments(tool: String, arguments: [String: any Sendable], sentence: String) async throws {
        let outcome = try await call(tool, arguments)

        #expect(outcome == ToolOutcome(text: sentence, isError: true))
    }
}
