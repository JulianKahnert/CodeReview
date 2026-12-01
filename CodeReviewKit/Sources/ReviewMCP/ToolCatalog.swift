import Foundation
import Models
import OSLog

struct ToolDefinition: Equatable, Sendable {
    let name: String
    let description: String
    /// JSON Schema text, decoded by the one file that speaks the SDK's types.
    let inputSchema: String
    let readOnly: Bool
    let destructive: Bool
    let idempotent: Bool
}

struct ToolOutcome: Equatable, Sendable {
    let text: String
    let isError: Bool
}

/// The seven tools Claude Code sees: their wording, argument rules and answers. Every argument is checked here,
/// before a window hears of it, and the SDK stays out of this file (ADR-014).
struct ToolCatalog: Sendable {
    let router: MCPRouter

    static let definitions: [ToolDefinition] = [
        ToolDefinition(
            name: "review_list",
            description: "Lists the pull requests open in CodeReview's windows, with the head commit each one was read at. Call it first.",
            inputSchema: #"{"type":"object","properties":{},"additionalProperties":false}"#,
            readOnly: true,
            destructive: false,
            idempotent: false
        ),
        ToolDefinition(
            name: "review_open",
            description: "Opens a pull request in CodeReview — in a window on its chooser, or a new one. Takes the pull request's URL.",
            inputSchema: schema(["review": reviewProperty], required: ["review"]),
            readOnly: false,
            destructive: false,
            idempotent: false
        ),
        ToolDefinition(
            name: "changes_list",
            description: """
                Lists the files a review shows, whether the reviewer has marked each one viewed, and the new-side line spans \
                the diff shows. comment_add can anchor only to those lines.
                """,
            inputSchema: schema(["review": reviewProperty], required: ["review"]),
            readOnly: true,
            destructive: false,
            idempotent: false
        ),
        ToolDefinition(
            name: "comments_list",
            description: """
                Lists a review's comment threads and every proposal you made on it, rejected ones included. \
                Do not propose again what the reviewer rejected.
                """,
            inputSchema: schema(
                [
                    "review": reviewProperty,
                    "path": #"{"type":"string","description":"Only this file's comments, as changes_list names it."}"#
                ],
                required: ["review"]
            ),
            readOnly: true,
            destructive: false,
            idempotent: false
        ),
        ToolDefinition(
            name: "comment_add",
            description: """
                Adds a proposal to a review. Nothing is posted: the reviewer accepts or rejects it in CodeReview. \
                Address the developer for a finding in the code, the reviewer for something they should check themselves. \
                To anchor at a line, give its number and its exact text.
                """,
            inputSchema: schema(
                [
                    "review": reviewProperty,
                    "path": #"{"type":"string","description":"The file, as changes_list names it."}"#,
                    "body": #"{"type":"string","description":"What you want to say."}"#,
                    "audience": """
                        {"type":"string","enum":["developer","reviewer"],"description":"developer: a finding for the pull request's \
                        author, posted as a comment once the reviewer accepts it. reviewer: a hint for the reviewer, which never \
                        leaves CodeReview."}
                        """,
                    "priority": #"{"type":"string","enum":["high","medium","low"],"description":"How much it matters. Defaults to medium."}"#,
                    "line": #"{"type":"integer","minimum":1,"description":"New-side line number. Leave it out to comment on the file."}"#,
                    "lineText": #"{"type":"string","description":"The exact text of that line. Required with line; a line that reads differently is refused."}"#,
                    "endLine": #"{"type":"integer","minimum":1,"description":"The last line a suggestion replaces. Defaults to line."}"#,
                    "suggestion": """
                        {"type":"string","description":"What line through endLine should read instead, as GitHub applies it. An empty \
                        string deletes those lines. Only for the developer, and only with line."}
                        """,
                    "replyTo": #"{"type":"string","description":"The id of a thread from comments_list to answer instead of starting a new one."}"#,
                    "head": #"{"type":"string","description":"The commit you read the file at, when you know it."}"#
                ],
                required: ["review", "path", "body", "audience"]
            ),
            readOnly: false,
            destructive: false,
            idempotent: false
        ),
        ToolDefinition(
            name: "comment_update",
            description: "Changes the words of a proposal the reviewer has not judged yet.",
            inputSchema: schema(
                [
                    "review": reviewProperty,
                    "id": proposalIDProperty,
                    "body": #"{"type":"string","description":"The new words."}"#
                ],
                required: ["review", "id", "body"]
            ),
            readOnly: false,
            destructive: false,
            idempotent: true
        ),
        ToolDefinition(
            name: "comment_remove",
            description: "Takes back a proposal the reviewer has not judged yet.",
            inputSchema: schema(["review": reviewProperty, "id": proposalIDProperty], required: ["review", "id"]),
            readOnly: false,
            destructive: true,
            idempotent: false
        )
    ]

    private static let reviewProperty = """
        {"type":"string","description":"The pull request: its URL, https://github.com/owner/name/pull/123, or owner/name#123."}
        """
    private static let proposalIDProperty = #"{"type":"string","description":"The proposal's id, as comment_add returned it."}"#

    private static func schema(_ properties: [String: String], required: [String]) -> String {
        let members = properties.sorted { $0.key < $1.key }.map { #""\#($0.key)":\#($0.value)"# }
        let names = required.map { #""\#($0)""# }
        return #"{"type":"object","properties":{\#(members.joined(separator: ","))},"required":[\#(names.joined(separator: ","))]}"#
    }

    private static let maximumBodyLength = 60_000
    private static let maximumSuggestionLines = 1_000

    /// Debug level, so nothing is persisted unless someone streams it:
    /// `/usr/bin/log stream --level debug --predicate 'category == "mcp"'`.
    private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "CodeReview", category: "mcp")

    func call(_ name: String, arguments: Data) async -> ToolOutcome {
        let started = ContinuousClock.now
        Self.logger.debug("→ \(name, privacy: .public) \(String(bytes: arguments, encoding: .utf8) ?? "(not UTF-8)", privacy: .public)")
        let outcome = await dispatch(name, arguments: arguments)
        let milliseconds = Int(started.duration(to: .now) / .milliseconds(1))
        Self.logger.debug(
            "← \(name, privacy: .public) \(outcome.isError ? "error" : "ok", privacy: .public) in \(milliseconds) ms: \(outcome.text, privacy: .public)"
        )
        return outcome
    }

    private func dispatch(_ name: String, arguments: Data) async -> ToolOutcome {
        do {
            switch name {
            case "review_list": return try await reviewList()
            case "review_open": return try await reviewOpen(decode(ReviewArguments.self, arguments))
            case "changes_list": return try await changesList(decode(ReviewArguments.self, arguments))
            case "comments_list": return try await commentsList(decode(CommentsListArguments.self, arguments))
            case "comment_add": return try await commentAdd(decode(CommentAddArguments.self, arguments))
            case "comment_update": return try await commentUpdate(decode(CommentUpdateArguments.self, arguments))
            case "comment_remove": return try await commentRemove(decode(CommentRemoveArguments.self, arguments))
            default: throw Refusal("There is no tool called “\(name)”. The tools are \(Self.definitions.map(\.name).joined(separator: ", ")).")
            }
        } catch let refusal as Refusal {
            return ToolOutcome(text: refusal.sentence, isError: true)
        } catch {
            return ToolOutcome(text: "CodeReview could not answer: \(error.localizedDescription)", isError: true)
        }
    }

    // MARK: - The tools

    private func reviewList() async throws -> ToolOutcome {
        let summaries = await router.describeAll()
        let reviews = summaries.compactMap { summary -> ReviewListResult.Entry? in
            guard case let .pullRequest(locator) = summary.review else { return nil }
            return ReviewListResult.Entry(
                review: locator.webURL.absoluteString,
                title: Nullable(summary.title),
                head: Nullable(summary.head)
            )
        }
        return try success(ReviewListResult(reviews: reviews))
    }

    private func reviewOpen(_ arguments: ReviewArguments) async throws -> ToolOutcome {
        let locator = try Self.locator(arguments.review)
        let status: String
        switch await router.open(locator) {
        case .opened: status = "opened"
        case .alreadyOpen: status = "alreadyOpen"
        case let .refused(sentence): throw Refusal(sentence)
        }
        return try success(ReviewOpenResult(review: locator.webURL.absoluteString, status: status))
    }

    private func changesList(_ arguments: ReviewArguments) async throws -> ToolOutcome {
        let locator = try Self.locator(arguments.review)
        guard case let .changes(summary) = try await answer(.listChanges, about: locator) else { throw Refusal.unexpected }
        return try success(ChangesResult(review: locator.webURL.absoluteString, summary: summary))
    }

    private func commentsList(_ arguments: CommentsListArguments) async throws -> ToolOutcome {
        let locator = try Self.locator(arguments.review)
        guard case let .comments(summary) = try await answer(.listComments(path: arguments.path), about: locator) else {
            throw Refusal.unexpected
        }
        return try success(CommentsResult(summary))
    }

    private func commentAdd(_ arguments: CommentAddArguments) async throws -> ToolOutcome {
        let locator = try Self.locator(arguments.review)
        let draft = try arguments.draft()
        guard case let .added(receipt) = try await answer(.addProposal(draft), about: locator) else { throw Refusal.unexpected }
        return try success(AddedResult(receipt))
    }

    private func commentUpdate(_ arguments: CommentUpdateArguments) async throws -> ToolOutcome {
        let locator = try Self.locator(arguments.review)
        try Self.validate(body: arguments.body)
        guard case let .updated(id) = try await answer(.updateProposal(id: arguments.id, body: arguments.body), about: locator) else {
            throw Refusal.unexpected
        }
        return try success(UpdatedResult(id: id, updated: true))
    }

    private func commentRemove(_ arguments: CommentRemoveArguments) async throws -> ToolOutcome {
        let locator = try Self.locator(arguments.review)
        guard case let .removed(id) = try await answer(.removeProposal(id: arguments.id), about: locator) else {
            throw Refusal.unexpected
        }
        return try success(RemovedResult(id: id, removed: true))
    }

    // MARK: - Shared steps

    /// A window's refusal is the tool's error, in the window's own words.
    private func answer(_ call: MCPCall, about locator: PullRequestLocator) async throws -> MCPAnswer {
        let answer = await router.ask(call, about: .pullRequest(locator))
        if case let .refused(sentence) = answer { throw Refusal(sentence) }
        return answer
    }

    private func success(_ result: some Encodable) throws -> ToolOutcome {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let text = String(data: try encoder.encode(result), encoding: .utf8) else {
            throw Refusal("CodeReview could not write its answer as text.")
        }
        return ToolOutcome(text: text, isError: false)
    }

    private func decode<Arguments: Decodable>(_ type: Arguments.Type, _ data: Data) throws -> Arguments {
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch let error as DecodingError {
            throw Refusal(Self.describe(error))
        }
    }

    private static func describe(_ error: DecodingError) -> String {
        switch error {
        case let .keyNotFound(key, _):
            return "The argument “\(key.stringValue)” is required."

        case let .typeMismatch(_, context), let .valueNotFound(_, context):
            return "The argument “\(argumentName(in: context))” has the wrong type."

        case let .dataCorrupted(context):
            let name = argumentName(in: context)
            switch name {
            case "audience": return "The argument “audience” must be developer or reviewer."
            case "priority": return "The argument “priority” must be high, medium or low."
            default: return "The argument “\(name)” could not be read."
            }

        @unknown default:
            return "The arguments could not be read."
        }
    }

    private static func argumentName(in context: DecodingError.Context) -> String {
        context.codingPath.first?.stringValue ?? "arguments"
    }

    /// `PullRequestLocator(url:)` then the shorthand, because both are how a pull request is named in
    /// the wild; a path is a working tree, which this step does not take.
    static func locator(_ text: String) throws -> PullRequestLocator {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("/") || text.hasPrefix("~") || text.hasPrefix("file:") {
            throw Refusal("Working-tree reviews are not available to Claude Code yet; CodeReview takes proposals on pull requests only.")
        }
        if let url = URL(string: text), let locator = PullRequestLocator(url: url) {
            return locator
        }
        if let locator = PullRequestLocator(shorthand: text) {
            return locator
        }
        throw Refusal("“\(text)” is not a pull request. Give its URL, https://github.com/owner/name/pull/123, or owner/name#123.")
    }

    fileprivate static func validate(body: String) throws {
        guard !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw Refusal("The body cannot be empty.")
        }
        guard body.count <= maximumBodyLength else {
            throw Refusal("The body is longer than 60,000 characters.")
        }
    }

    // MARK: - Arguments

    private struct ReviewArguments: Decodable {
        let review: String
    }

    private struct CommentsListArguments: Decodable {
        let review: String
        let path: String?
    }

    private struct CommentUpdateArguments: Decodable {
        let review: String
        let id: String
        let body: String
    }

    private struct CommentRemoveArguments: Decodable {
        let review: String
        let id: String
    }

    private struct CommentAddArguments: Decodable {
        let review: String
        let path: String
        let body: String
        let audience: ReviewThread.Proposal.Audience
        let priority: ReviewThread.Proposal.Priority?
        let line: Int?
        let lineText: String?
        let endLine: Int?
        let suggestion: String?
        let replyTo: String?
        let head: String?

        /// Every rule a window should never have to check again.
        func draft() throws -> MCPProposalDraft {
            try ToolCatalog.validate(body: body)
            if let line {
                guard line >= 1 else { throw Refusal("line starts at 1.") }
                guard replyTo == nil else {
                    throw Refusal("Give either line or replyTo, not both: a reply stays on its thread's line.")
                }
                guard let lineText else {
                    throw Refusal("lineText is required with line: pass that line's exact text.")
                }
                guard !lineText.contains("\n") else { throw Refusal("lineText is one line of text.") }
                if let endLine, endLine < line {
                    throw Refusal("endLine must not be smaller than line.")
                }
                if let endLine, endLine - line >= ToolCatalog.maximumSuggestionLines {
                    throw Refusal("A suggestion replaces at most 1,000 lines; endLine is further than that below line.")
                }
                if let endLine, endLine > line, suggestion == nil {
                    throw Refusal("endLine is only for a suggestion; a remark without one sits on line alone.")
                }
            } else {
                guard endLine == nil else { throw Refusal("endLine needs line.") }
                guard suggestion == nil else { throw Refusal("A suggestion needs a line to replace.") }
            }
            if suggestion != nil, audience == .reviewer {
                throw Refusal("A hint to the reviewer carries no suggestion.")
            }

            let target: MCPProposalDraft.Target
            if let replyTo {
                target = .reply(threadID: replyTo)
            } else if let line, let lineText {
                target = .line(line, text: lineText, endLine: endLine)
            } else {
                target = .file
            }
            return MCPProposalDraft(
                path: path,
                target: target,
                body: body,
                audience: audience,
                priority: priority ?? .medium,
                suggestion: suggestion.map(Self.lines),
                head: head
            )
        }

        /// `""` is a deletion, and a trailing newline closes the last line rather than opening another.
        private static func lines(of suggestion: String) -> [String] {
            guard !suggestion.isEmpty else { return [] }
            var lines = suggestion.components(separatedBy: "\n")
            if suggestion.hasSuffix("\n") {
                lines.removeLast()
            }
            return lines
        }
    }

    // MARK: - Results

    private struct ReviewListResult: Encodable {
        struct Entry: Encodable {
            let review: String
            let title: Nullable<String>
            let head: Nullable<String>
        }

        let reviews: [Entry]
    }

    private struct ReviewOpenResult: Encodable {
        let review: String
        let status: String
    }

    private struct ChangesResult: Encodable {
        struct Truncation: Encodable {
            let shown: Int
            let total: Int
        }

        struct File: Encodable {
            let path: String
            let change: String
            let previousPath: Nullable<String>
            let viewed: Bool
            let lines: [[Int]]
        }

        let review: String
        let head: Nullable<String>
        let range: String
        let truncated: Nullable<Truncation>
        let files: [File]

        init(review: String, summary: MCPChangesSummary) {
            self.review = review
            head = Nullable(summary.head)
            range = summary.range == .all ? "all" : "sinceLastReview"
            truncated = Nullable(summary.truncated.map { Truncation(shown: $0.shown, total: $0.total) })
            files = summary.files.map { file in
                File(
                    path: file.path,
                    change: Self.name(of: file.change),
                    previousPath: Nullable(file.change.sourcePath),
                    viewed: file.isViewed,
                    lines: file.lineSpans.map { [$0.lowerBound, $0.upperBound] }
                )
            }
        }

        private static func name(of change: FileChange) -> String {
            switch change {
            case .added: "added"
            case .modified: "modified"
            case .deleted: "deleted"
            case .renamed: "renamed"
            case .copied: "copied"
            }
        }
    }

    private struct CommentsResult: Encodable {
        struct ThreadEntry: Encodable {
            struct Comment: Encodable {
                let author: String
                let body: String
                let draft: Bool
            }

            let id: String
            let path: String
            let line: Nullable<Int>
            let side: Nullable<String>
            let resolved: Bool
            let outdated: Bool
            let comments: [Comment]
        }

        struct ProposalEntry: Encodable {
            let id: String
            let path: String
            let line: Nullable<Int>
            let lineText: Nullable<String>
            let replyTo: Nullable<String>
            let audience: String
            let priority: String
            let state: String
            let outdated: Bool
            let body: String
            let suggestion: Nullable<String>
        }

        let threads: [ThreadEntry]
        let proposals: [ProposalEntry]

        init(_ summary: MCPCommentsSummary) {
            threads = summary.threads.map { thread in
                var line: Int?
                var side: String?
                if case let .line(number, anchoredSide) = thread.anchor {
                    line = number
                    side = anchoredSide == .new ? "new" : "old"
                }
                return ThreadEntry(
                    id: thread.id,
                    path: thread.path,
                    line: Nullable(line),
                    side: Nullable(side),
                    resolved: thread.isResolved,
                    outdated: thread.isOutdated,
                    comments: thread.comments.map { ThreadEntry.Comment(author: $0.author, body: $0.body, draft: $0.isDraft) }
                )
            }
            proposals = summary.proposals.map { proposal in
                ProposalEntry(
                    id: proposal.id,
                    path: proposal.path,
                    line: Nullable(proposal.line),
                    lineText: Nullable(proposal.lineText),
                    replyTo: Nullable(proposal.replyTo),
                    audience: proposal.audience.rawValue,
                    priority: proposal.priority.rawValue,
                    state: proposal.state.rawValue,
                    outdated: proposal.isOutdated,
                    body: proposal.body,
                    // Each line closes with a newline, so `[""]` (one blank line) differs from `[]` (a deletion).
                    suggestion: Nullable(proposal.suggestion.map { $0.map { "\($0)\n" }.joined() })
                )
            }
        }
    }

    private struct AddedResult: Encodable {
        let id: String
        let line: Nullable<Int>
        let movedFrom: Nullable<Int>
        let head: Nullable<String>

        init(_ receipt: MCPAddReceipt) {
            id = receipt.id
            line = Nullable(receipt.line)
            movedFrom = Nullable(receipt.movedFrom)
            head = Nullable(receipt.head)
        }
    }

    private struct UpdatedResult: Encodable {
        let id: String
        let updated: Bool
    }

    private struct RemovedResult: Encodable {
        let id: String
        let removed: Bool
    }
}

/// An optional that encodes as `null` rather than disappearing, so each result keeps one shape.
private struct Nullable<Wrapped: Encodable>: Encodable {
    let value: Wrapped?

    init(_ value: Wrapped?) {
        self.value = value
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        if let value {
            try container.encode(value)
        } else {
            try container.encodeNil()
        }
    }
}

/// The sentence a tool call ends with when it cannot go on; Claude Code reads it as the error.
private struct Refusal: Error {
    let sentence: String

    init(_ sentence: String) {
        self.sentence = sentence
    }

    static let unexpected = Refusal("CodeReview answered with something this tool did not ask for.")
}
