import ConcurrencyExtras
import Foundation
import Models
import Testing

@testable import ReviewAdapterGitHub

// A scripted GitHub, shared by every test target that scripts one — every test that
// uses this answers the transport itself, so nothing here touches the network, a Keychain or a
// real token.

/// One request as the scripted host sees it. GraphQL always arrives at the same path, so what an
/// operation *is* has to be read out of the body — which is also how a test asserts that a mutation
/// was sent at all.
public struct GitHubCall: Equatable, Sendable {
    public var method: String
    /// Path and query, the query sorted by the client so it can be matched literally.
    public var path: String
    public var body: String
    public var headers: [String: String]

    public func names(_ fragment: String) -> Bool {
        path.contains(fragment) || body.contains(fragment)
    }
}

public struct GitHubAnswer: Sendable {
    public var status: Int
    public var body: String
    public var headers: [String: String]

    public init(status: Int = 200, body: String = "{}", headers: [String: String] = [:]) {
        self.status = status
        self.body = body
        self.headers = headers
    }

    public static func json(_ body: String, headers: [String: String] = [:]) -> Self {
        Self(status: 200, body: body, headers: headers)
    }

    /// A GraphQL answer is a 200 whose body is either `data` or `errors`.
    public static func graphQL(_ data: String) -> Self {
        .json("{\"data\": \(data)}")
    }

    /// `type` is GraphQL's own classification of the error — the host sends it on the ones that have
    /// one, and `RATE_LIMITED` is the one this app acts on rather than reports.
    public static func graphQLError(_ message: String, type: String? = nil) -> Self {
        let classification = type.map { ", \"type\": \"\($0)\"" } ?? ""
        return .json("{\"errors\": [{\"message\": \"\(message)\"\(classification)}]}")
    }

    public static func failure(_ status: Int, message: String = "", headers: [String: String] = [:]) -> Self {
        Self(status: status, body: "{\"message\": \"\(message)\"}", headers: headers)
    }
}

/// The transport under test, plus the log of what it was asked.
public final class GitHubHost: Sendable {
    public let calls = LockIsolated<[GitHubCall]>([])
    public let api: GitHubAPI

    init(locator: PullRequestLocator, answering answer: @escaping @Sendable (GitHubCall) -> GitHubAnswer) {
        api = GitHubAPI(
            locator: locator,
            token: "scripted-token",
            fetch: gitHubTransport(logging: calls, answering: answer)
        )
    }

    public var paths: [String] { calls.value.map(\.path) }
}

/// The scripted transport on its own — for the one call this app makes that is about the account
/// rather than about a pull request, and so builds no `GitHubAPI` to hold it.
public func gitHubTransport(
    logging calls: LockIsolated<[GitHubCall]>,
    answering answer: @escaping @Sendable (GitHubCall) -> GitHubAnswer
) -> GitHubAPI.Fetch {
    { request in
        let url = request.url
        let path = (url?.path() ?? "") + (url?.query().map { "?" + $0 } ?? "")
        // swiftlint:disable:next optional_data_string_conversion
        let body = request.httpBody.map { String(decoding: $0, as: UTF8.self) } ?? ""
        let call = GitHubCall(
            method: request.httpMethod ?? "GET",
            path: path,
            body: body,
            headers: request.allHTTPHeaderFields ?? [:]
        )
        calls.withValue { $0.append(call) }

        let scripted = answer(call)
        guard let url,
              let response = HTTPURLResponse(
                  url: url,
                  statusCode: scripted.status,
                  httpVersion: nil,
                  headerFields: scripted.headers
              )
        else { throw ReviewError.network(reason: "the scripted host was handed no URL") }
        return (Data(scripted.body.utf8), response)
    }
}

/// A `ChangedFile` as a read hands it over, built from the host's own patch — the resolution the
/// overlay's hunk and line ids are positions in.
public func hostFile(_ path: String, patch: String) -> ChangedFile {
    GitHubPullRequest.changedFile(
        from: GitHubAPI.FileEntry(
            filename: path,
            status: "modified",
            previousFilename: nil,
            sha: "blobsha",
            patch: patch
        )
    )
}

/// Every change line of the named hunks, which is what crediting a hunk whole means to the overlay
/// now that its atom is the line (ADR-009).
public func wholeHunks(_ ids: [DiffHunk.ID], of file: ChangedFile) -> [DiffHunk.ID: Set<DiffLine.ID>] {
    var credited: [DiffHunk.ID: Set<DiffLine.ID>] = [:]
    for hunk in file.hunks where ids.contains(hunk.id) {
        credited[hunk.id] = Set(hunk.changeLineIDs)
    }
    return credited
}

/// The overlay stamp a host patch resolves to — what the positional ids recorded against it are
/// positions in, so a case can record against one resolution and read back another.
public func resolution(ofPatch patch: String, path: String = "a.swift") -> MarkOverlay.Resolution {
    MarkOverlay.Resolution(of: hostFile(path, patch: patch))
}

/// The pull request every scripted test addresses.
public func gitHubLocator(sourceLocation: SourceLocation = #_sourceLocation) throws -> PullRequestLocator {
    let url = try #require(URL(string: "https://github.com/octo/review/pull/41"), sourceLocation: sourceLocation)
    return try #require(PullRequestLocator(url: url), sourceLocation: sourceLocation)
}

public func gitHubHost(
    answering answer: @escaping @Sendable (GitHubCall) -> GitHubAnswer,
    sourceLocation: SourceLocation = #_sourceLocation
) throws -> GitHubHost {
    GitHubHost(locator: try gitHubLocator(sourceLocation: sourceLocation), answering: answer)
}

/// The response bodies, in the shapes verified against api.github.com — only the fields the client
/// decodes, which is the point of decoding only those.
public enum GitHubFixtures {
    public static func pullRequest(
        changedFiles: Int = 1,
        head: String = "headsha",
        base: String = "basesha",
        nodeID: String = "PR_kwDOtest",
        title: String = "Read the pull request's own facts",
        body: String? = "The description, as the host sends it.",
        author: String? = "octocat",
        headRef: String = "issue-80-facts",
        baseRef: String = "develop",
        state: String = "open",
        draft: Bool = false,
        merged: Bool = false,
        autoMergeMethod: String? = nil,
        mergeable: Bool? = true,
        labels: [(name: String, color: String)]? = nil
    ) -> String {
        var object: [String: Any] = [
            "node_id": nodeID,
            "state": state,
            "changed_files": changedFiles,
            "head": ["sha": head, "ref": headRef],
            "base": ["sha": base, "ref": baseRef],
            "title": title,
            "draft": draft,
            "merged": merged,
            "body": body ?? NSNull(),
            "mergeable": mergeable ?? NSNull(),
            "user": author.map { ["login": $0] } ?? NSNull()
        ]
        if let autoMergeMethod {
            object["auto_merge"] = ["merge_method": autoMergeMethod]
        }
        if let labels {
            object["labels"] = labels.map { ["name": $0.name, "color": $0.color] }
        }
        return json(of: object)
    }

    /// The batched facts query's answer: one entry per alias `GitHubAPI.facts(for:)` built, in
    /// locator order — `nil` where the host answered that alias with `null`.
    public static func batchedPullRequests(_ entries: [String?]) -> String {
        let aliases = entries.enumerated().map { index, entry in "\"pr\(index)\": \(entry ?? "null")" }
        return "{\(aliases.joined(separator: ","))}"
    }

    /// One alias of the batched facts query, in the shape `GitHubAPI.facts(for:)` decodes.
    public static func batchedPullRequest(
        title: String = "Widen the context around a change",
        body: String = "",
        author: String? = "octo",
        baseRef: String = "main",
        headRef: String = "widen-context",
        state: String = "OPEN",
        isDraft: Bool = false,
        mergeable: String = "MERGEABLE",
        autoMergeMethod: String? = nil,
        labels: [(name: String, color: String)] = []
    ) -> String {
        let pullRequest: [String: Any] = [
            "title": title,
            "body": body,
            "isDraft": isDraft,
            "state": state,
            "mergeable": mergeable,
            "baseRefName": baseRef,
            "headRefName": headRef,
            "author": author.map { ["login": $0] } ?? NSNull(),
            "autoMergeRequest": autoMergeMethod.map { ["mergeMethod": $0] } ?? NSNull(),
            "labels": ["nodes": labels.map { ["name": $0.name, "color": $0.color] }]
        ]
        return "{\"pullRequest\": \(json(of: pullRequest))}"
    }

    /// One entry of `pulls/{n}/files`. The patch starts at `@@`, with no `diff --git` line — which is
    /// the whole reason the client synthesises one.
    public static func file(
        _ filename: String,
        status: String = "modified",
        patch: String? = nil,
        previous: String? = nil,
        sha: String? = "blobsha"
    ) -> String {
        var object: [String: Any] = ["filename": filename, "status": status]
        if let patch { object["patch"] = patch }
        if let previous { object["previous_filename"] = previous }
        if let sha { object["sha"] = sha }
        return json(of: object)
    }

    public static func list(_ entries: [String]) -> String {
        "[\(entries.joined(separator: ","))]"
    }

    /// The node query: the id every mutation is addressed by, the viewer's last review, and their
    /// pending one. Deliberately none of the card's signals — those are a query of their own, so
    /// that a preview GitHub retires cannot take this one with it (ADR-006).
    public static func node(lastReviewed: String? = nil, pending: String? = nil, identifier: String = "PR_kwDOtest") -> String {
        let review = lastReviewed.map { "{\"commit\": {\"oid\": \"\($0)\"}}" } ?? "null"
        let pendingNodes = pending.map { "[{\"id\": \"\($0)\", \"viewerDidAuthor\": true}]" } ?? "[]"
        return """
        {"repository": {"pullRequest": {
          "id": "\(identifier)",
          "viewerLatestReview": \(review),
          "reviews": {"nodes": \(pendingNodes)}
        }}}
        """
    }

    /// The signals query: the three facts no entity tag can see move.
    public static func signals(
        reviewDecision: String? = nil,
        mergeStateStatus: String? = "CLEAN",
        checks: String? = "SUCCESS"
    ) -> String {
        let rollup = checks.map { "{\"state\": \"\($0)\"}" } ?? "null"
        return """
        {"repository": {"pullRequest": {
          "reviewDecision": \(reviewDecision.map { "\"\($0)\"" } ?? "null"),
          "mergeStateStatus": \(mergeStateStatus.map { "\"\($0)\"" } ?? "null"),
          "commits": {"nodes": [{"commit": {"statusCheckRollup": \(rollup)}}]}
        }}}
        """
    }

    /// One page of the viewed states. `nextCursor` is what the page hands the loop to ask for the
    /// one after it — absent, this is the last page.
    public static func viewedStates(_ states: [(path: String, state: String)], nextCursor: String? = nil) -> String {
        let nodes = states
            .map { "{\"path\": \"\($0.path)\", \"viewerViewedState\": \"\($0.state)\"}" }
            .joined(separator: ",")
        let cursor = nextCursor.map { "\"\($0)\"" } ?? "null"
        return """
        {"repository": {"pullRequest": {"files": {
          "pageInfo": {"hasNextPage": \(nextCursor != nil), "endCursor": \(cursor)},
          "nodes": [\(nodes)]
        }}}}
        """
    }

    /// One review thread as the host answers it. Every field the client reads, with the shapes a
    /// real answer carries — an absent line, an absent `diffSide`, a comment with no author.
    public struct Thread: Sendable {
        public var id: String
        public var path: String
        public var line: Int?
        public var side: String
        public var subjectType: String
        public var isResolved: Bool
        public var isOutdated: Bool
        /// Author, `state`, and whether the viewer wrote it.
        public var comments: [(author: String, state: String, mine: Bool)]

        public init(
            id: String,
            path: String,
            line: Int?,
            side: String = "RIGHT",
            subjectType: String = "LINE",
            isResolved: Bool = false,
            isOutdated: Bool = false,
            comments: [(author: String, state: String, mine: Bool)] = [("octocat", "SUBMITTED", false)]
        ) {
            self.id = id
            self.path = path
            self.line = line
            self.side = side
            self.subjectType = subjectType
            self.isResolved = isResolved
            self.isOutdated = isOutdated
            self.comments = comments
        }
    }

    /// One page of `reviewThreads`. `nextCursor` is what the page hands the loop to ask for the one
    /// after it — absent, this is the last page.
    public static func reviewThreads(_ threads: [Thread], nextCursor: String? = nil) -> String {
        let nodes = threads.map { thread in
            let comments = thread.comments.enumerated().map { index, comment in
                """
                {"id": "\(thread.id)C\(index)", "author": {"login": "\(comment.author)"},
                 "body": "a remark", "createdAt": "2026-08-13T09:41:00Z",
                 "state": "\(comment.state)", "viewerDidAuthor": \(comment.mine)}
                """
            }
            return """
            {"id": "\(thread.id)", "isResolved": \(thread.isResolved), "isOutdated": \(thread.isOutdated),
             "path": "\(thread.path)", "line": \(thread.line.map(String.init) ?? "null"),
             "diffSide": "\(thread.side)", "subjectType": "\(thread.subjectType)",
             "comments": {"nodes": [\(comments.joined(separator: ","))]}}
            """
        }
        let cursor = nextCursor.map { "\"\($0)\"" } ?? "null"
        return """
        {"repository": {"pullRequest": {"reviewThreads": {
          "pageInfo": {"hasNextPage": \(nextCursor != nil), "endCursor": \(cursor)},
          "nodes": [\(nodes.joined(separator: ","))]
        }}}}
        """
    }

    private static func json(of value: Any) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: value) else { return "{}" }
        // swiftlint:disable:next optional_data_string_conversion
        return String(decoding: data, as: UTF8.self)
    }
}

/// A rendezvous for the concurrent page fetches: everyone who arrives waits until the expected
/// number has, and then they all go on. A serial fetch loop never reaches the second arrival,
/// which is what makes "these requests overlap" assertable rather than a matter of timing.
public actor PageGate {
    private let expected: Int
    private var arrived = 0
    private var waiting: [CheckedContinuation<Void, Never>] = []
    /// Latched, not momentary. Releasing only those already queued would let a *serial* caller
    /// park its next page on a gate nobody is coming to open — the run would hang instead of
    /// failing, which is the one thing a guard against serialisation must not do.
    private var isOpen = false
    public private(set) var everyoneArrived = false

    public init(expecting expected: Int) {
        self.expected = expected
    }

    public func arriveAndWait() async {
        arrived += 1
        guard !isOpen else { return }
        guard arrived < expected else {
            everyoneArrived = true
            open()
            return
        }
        await withCheckedContinuation { waiting.append($0) }
    }

    /// Lets everyone through whether or not the rendezvous was reached, so an implementation that
    /// serialised the pages fails an expectation instead of hanging the whole suite.
    ///
    /// Generous, because it is a deadline and not a measurement: a full run has dozens of suites
    /// competing for the same cores, and a rendezvous that is merely *slow* to fill must not be
    /// reported as one that never filled. It costs nothing when the work is concurrent — the
    /// caller cancels this the moment it finishes.
    public func releaseAfterGivingUp() async {
        try? await Task.sleep(for: .seconds(20))
        open()
    }

    private func open() {
        isOpen = true
        let waiters = waiting
        waiting = []
        for waiter in waiters {
            waiter.resume()
        }
    }
}
