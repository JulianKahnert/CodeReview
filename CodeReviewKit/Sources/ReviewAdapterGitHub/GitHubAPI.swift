import Foundation
import Models

/// Everything this app says to GitHub, and the only place it does.
///
/// Hand-rolled rather than generated: the seam needs six endpoints and two mutations, and each
/// response is decoded into the handful of fields the review actually renders — a generated client
/// would bring thousands of types along for the same six calls, and every field it decoded would be
/// one more thing to keep in step.
///
/// The transport arrives as a closure, which is what makes every mapping, notice and refusal above
/// it testable without a network: a test scripts `fetch` and asserts on the requests it was handed.
/// The token is held here and put on each request; it is never logged, never part of an error
/// message and never encoded into a dump.
struct GitHubAPI: Sendable {
    typealias Fetch = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

    /// GitHub's own page size for the file list, and its cap: 100 per page, 3,000 files in total.
    static let pageSize = 100
    static let pageLimit = 30
    /// `compare` answers with at most 300 files and offers no pagination for the rest, so a list of
    /// exactly that length is the shape of a truncated answer rather than a coincidence.
    static let comparisonFileLimit = 300
    /// `mergeStateStatus` is still behind GitHub's `merge-info` preview, which is asked for by the
    /// Accept header — without it the field is not in the schema and the query carrying it is
    /// refused. Sent by that query alone, so a preview GitHub retires cannot take the node id, the
    /// incremental baseline and the pending review down with it (ADR-006).
    static let mergeInfoPreview = "application/vnd.github.merge-info-preview+json"

    let locator: PullRequestLocator
    let token: String
    let fetch: Fetch

    init(locator: PullRequestLocator, token: String, fetch: @escaping Fetch = GitHubAPI.urlSession) {
        self.locator = locator
        self.token = token
        self.fetch = fetch
    }

    static let urlSession: Fetch = { request in
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw ReviewError.network(reason: "the host's answer was not an HTTP response")
        }
        return (data, http)
    }

    // MARK: - REST

    /// The pull request itself: the two commits its diff spans, how many files that is, and the node
    /// id every mutation is addressed by (which REST hands over, so nothing has to ask GraphQL for
    /// it separately).
    ///
    /// `etag` in, `etag` out: a poll that answers 304 costs no rate limit at all, which is what lets
    /// this be asked every fifteen seconds. A 304 answers with `nil` for the pull request.
    func pullRequest(ifNoneMatch etag: String? = nil) async throws -> (pullRequest: PullRequest?, etag: String?) {
        let path = "pulls/\(locator.number)"
        var request = request("GET", url(path))
        if let etag {
            request.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }
        let (data, response) = try await send(request, describedAs: "GET \(path)", accepting: [200, 304])
        let tag = response.value(forHTTPHeaderField: "ETag")
        guard response.statusCode != 304 else { return (nil, tag ?? etag) }
        return (try decode(PullRequest.self, from: data, describedAs: "GET \(path)"), tag)
    }

    /// One page of the changed-file list. Pagination is the caller's loop rather than this method's,
    /// so the truncation the last page reveals is decided where the notice is built.
    func files(page: Int) async throws -> [FileEntry] {
        let path = "pulls/\(locator.number)/files"
        let (data, _) = try await send(
            request("GET", url(path, query: ["per_page": "\(Self.pageSize)", "page": "\(page)"])),
            describedAs: "GET \(path)?page=\(page)"
        )
        return try decode([FileEntry].self, from: data, describedAs: "GET \(path)?page=\(page)")
    }

    /// Every changed file, up to what the host will hand over. `total` is the pull request's own
    /// count, so a list that stops short of it stops because GitHub withheld the rest.
    ///
    /// `total` says how many pages there are, so the ones after the first are asked for **at
    /// once** rather than walked: over 619 files that is seven round trips either way, and
    /// serially it is seven times the latency for answers no page depends on.
    ///
    /// The first page is still fetched alone, because it is the one that can disprove the count:
    /// a page shorter than `pageSize` ends the list whatever `total` promised, and that is the
    /// shape a truncated answer arrives in. Asking for the rest before it has answered would
    /// spend a rate limit on pages the host has already said do not exist.
    func allFiles(upTo total: Int) async throws -> [FileEntry] {
        let first = try await files(page: 1)
        let pages = min(Int(ceil(Double(total) / Double(Self.pageSize))), Self.pageLimit)
        guard first.count == Self.pageSize, pages > 1 else { return first }

        var rest = [[FileEntry]](repeating: [], count: pages - 1)
        try await withThrowingTaskGroup(of: (Int, [FileEntry]).self) { group in
            for page in 2...pages {
                group.addTask { (page, try await files(page: page)) }
            }
            for try await (page, entries) in group {
                rest[page - 2] = entries
            }
        }

        // Re-assembled in page order and cut at the first short page: everything past it is a
        // page the host does not have.
        var collected = first
        for page in rest {
            collected.append(contentsOf: page)
            if page.count < Self.pageSize { break }
        }
        return collected
    }

    /// `base...head` — the incremental review's diff. Throws a 404-shaped refusal when the base
    /// commit is gone, which is exactly what a force-push followed by garbage collection leaves
    /// behind.
    func comparison(base: String, head: String) async throws -> Comparison {
        let path = "compare/\(base)...\(head)"
        let (data, _) = try await send(
            request("GET", url(path, query: ["per_page": "\(Self.pageSize)"])),
            describedAs: "GET \(path)"
        )
        return try decode(Comparison.self, from: data, describedAs: "GET \(path)")
    }

    /// A file's content at a commit, as the widener and the edit precondition need it.
    ///
    /// The contents endpoint answers with the bytes themselves and is capped at 1 MB; the blob
    /// endpoint answers base64 up to 100 MB. Asking the cheap one first and falling back is the
    /// order that keeps the common case one small response.
    func blob(path: String, at ref: String, blob sha: String?) async throws -> BlobText {
        let contents = "contents/\(path)"
        do {
            let (data, _) = try await send(
                request("GET", url(contents, query: ["ref": ref]), accepting: "application/vnd.github.raw+json"),
                describedAs: "GET \(contents)"
            )
            return BlobText(text(of: data))
        } catch let error as ReviewError {
            // A refusal about the credential or the window is not "too large to answer": retrying
            // the same content another way would fail identically and cost another call.
            switch error {
            case .unauthorized, .rateLimited, .network: throw error
            default: break
            }
            guard let sha else { throw error }
            let blobs = "git/blobs/\(sha)"
            let (data, _) = try await send(request("GET", url(blobs)), describedAs: "GET \(blobs)")
            let blob = try decode(Blob.self, from: data, describedAs: "GET \(blobs)")
            guard blob.encoding == "base64",
                  let decoded = Data(
                      base64Encoded: blob.content,
                      options: .ignoreUnknownCharacters
                  )
            else {
                throw ReviewError.unreadableDiff(
                    reason: "the host sent ‘\(path)’ in an encoding this app does not read (\(blob.encoding))"
                )
            }
            return BlobText(text(of: decoded))
        }
    }

    /// The open pull request a branch has, which is what `--pr` on its own resolves through.
    func openPullRequests(head: String) async throws -> [PullRequestSummary] {
        let path = "pulls"
        let (data, _) = try await send(
            request("GET", url(path, query: ["head": head, "state": "open", "per_page": "10"])),
            describedAs: "GET \(path)?head=\(head)"
        )
        return try decode([PullRequestSummary].self, from: data, describedAs: "GET \(path)?head=\(head)")
    }

    // MARK: - GraphQL

    /// One POST, and a 200 whose body carries `errors` is a failure: GraphQL reports a refused
    /// mutation *inside* a successful response, so treating the status code as the answer would let
    /// a mark claim what the host never recorded (ADR-009).
    func graphQL<Value: Decodable & Sendable>(
        _ query: String,
        _ variables: [String: GraphQLValue] = [:],
        as value: Value.Type,
        describedAs command: String,
        accepting accept: String = "application/vnd.github+json"
    ) async throws -> Value {
        try await Self.graphQL(
            query,
            variables,
            as: value,
            describedAs: command,
            accepting: accept,
            token: token,
            fetch: fetch
        )
    }

    /// The same POST for a question about the account, which has no locator to be an instance of.
    static func graphQL<Value: Decodable & Sendable>(
        _ query: String,
        _ variables: [String: GraphQLValue] = [:],
        as value: Value.Type,
        describedAs command: String,
        accepting accept: String = "application/vnd.github+json",
        token: String,
        fetch: Fetch
    ) async throws -> Value {
        guard let endpoint = graphQLEndpoint else {
            throw ReviewError.network(reason: "the GraphQL endpoint could not be addressed")
        }
        let body = Query(query: query, variables: variables)
        var request = request("POST", endpoint, token: token, accepting: accept)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // Thrown rather than swallowed: a body that did not encode would go out as an empty POST and
        // come back as a refusal about the query, which is not what went wrong.
        request.httpBody = try JSONEncoder().encode(body)

        let (data, _) = try await send(request, through: fetch, describedAs: command)
        let envelope = try decode(Envelope<Value>.self, from: data, describedAs: command)
        if let errors = envelope.errors, !errors.isEmpty {
            // GraphQL reports the rate limit inside a 200 as well, and it has to reach the poll's
            // backoff as the REST one does — it names no window, so there is none to carry.
            if errors.contains(where: { $0.type == "RATE_LIMITED" }) {
                throw ReviewError.rateLimited(resumesAt: nil)
            }
            // Verbatim: "You can not approve your own pull request" says more than any re-wording of
            // it would, and it is the host's answer the reviewer needs to read.
            throw ReviewError.commandFailed(
                command: command,
                status: 200,
                message: errors.map(\.message).joined(separator: " ")
            )
        }
        guard let value = envelope.data else {
            throw ReviewError.unreadableDiff(reason: "the host answered ‘\(command)’ with no data")
        }
        return value
    }

    private struct Query: Encodable {
        let query: String
        let variables: [String: GraphQLValue]
    }

    private struct Envelope<Value: Decodable>: Decodable {
        let data: Value?
        let errors: [Failure]?

        struct Failure: Decodable {
            let message: String
            /// GraphQL's own classification, present on the errors that have one — `RATE_LIMITED` is
            /// the only one this app acts on rather than reports.
            let type: String?
        }
    }

    // MARK: - Requests

    private func url(_ path: String, query: [String: String] = [:]) -> URL {
        let url = locator.apiBase.appending(path: path)
        guard !query.isEmpty else { return url }
        // Sorted so a scripted transport can assert on the URL it was handed.
        return url.appending(queryItems: query.sorted { $0.key < $1.key }.map(URLQueryItem.init))
    }

    /// One endpoint for every GraphQL question, about one pull request or the whole account.
    private static let graphQLEndpoint = URL(string: "https://\(PullRequestLocator.apiHost)/graphql")

    private func request(
        _ method: String,
        _ url: URL,
        accepting accept: String = "application/vnd.github+json"
    ) -> URLRequest {
        Self.request(method, url, token: token, accepting: accept)
    }

    /// The shape every request out of this app has. Static as well, because the one question that
    /// is about the *account* rather than about a pull request has no locator to be an instance of.
    static func request(
        _ method: String,
        _ url: URL,
        token: String,
        accepting accept: String = "application/vnd.github+json"
    ) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(accept, forHTTPHeaderField: "Accept")
        // Pinned, so a future default on GitHub's side cannot change the shapes this app decodes.
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        return request
    }

    private func send(
        _ request: URLRequest,
        describedAs command: String,
        accepting accepted: Set<Int> = [200, 201]
    ) async throws -> (Data, HTTPURLResponse) {
        try await Self.send(request, through: fetch, describedAs: command, accepting: accepted)
    }

    static func send(
        _ request: URLRequest,
        through fetch: Fetch,
        describedAs command: String,
        accepting accepted: Set<Int> = [200, 201]
    ) async throws -> (Data, HTTPURLResponse) {
        let answer: (data: Data, response: HTTPURLResponse)
        do {
            answer = try await fetch(request)
        } catch let error as ReviewError {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError {
            throw ReviewError.network(reason: error.localizedDescription)
        } catch {
            throw ReviewError.network(reason: error.localizedDescription)
        }

        guard accepted.contains(answer.response.statusCode) else {
            throw failure(of: answer.response, body: answer.data, command: command)
        }
        return answer
    }

    /// The one place a status code becomes a `ReviewError`, so every endpoint refuses the same
    /// way — and so the two failures the app has to *act* on (a missing credential, a spent window)
    /// are never buried in a generic one.
    static func failure(of response: HTTPURLResponse, body: Data, command: String) -> ReviewError {
        if response.statusCode == 401 {
            return .unauthorized(host: PullRequestLocator.host)
        }
        if response.statusCode == 403 || response.statusCode == 429 {
            if response.value(forHTTPHeaderField: "X-RateLimit-Remaining") == "0" {
                let reset = response.value(forHTTPHeaderField: "X-RateLimit-Reset").flatMap(Double.init)
                return .rateLimited(resumesAt: reset.map { Date(timeIntervalSince1970: $0) })
            }
            // The secondary limit — GitHub's abuse detection — spends no primary quota and names no
            // reset: it says "come back in n seconds" instead, and the poll has to back off for it
            // exactly as it does for a spent window.
            if let seconds = response.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init) {
                return .rateLimited(resumesAt: Date(timeIntervalSinceNow: max(0, seconds)))
            }
        }
        return .commandFailed(
            command: command,
            status: Int32(response.statusCode),
            message: message(of: body)
        )
    }

    /// GitHub's own explanation where there is one — "No commit found for SHA" is the whole answer
    /// to why a comparison failed. Truncated, because an HTML error page must not become the
    /// message a banner shows.
    private static func message(of body: Data) -> String {
        struct Refusal: Decodable {
            let message: String?
        }
        if let refusal = try? JSONDecoder().decode(Refusal.self, from: body), let message = refusal.message {
            return message
        }
        // swiftlint:disable:next optional_data_string_conversion
        let text = String(decoding: body, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.count > 200 ? String(text.prefix(200)) + "…" : text
    }

    private func decode<Value: Decodable>(
        _ type: Value.Type,
        from data: Data,
        describedAs command: String
    ) throws -> Value {
        try Self.decode(type, from: data, describedAs: command)
    }

    private static func decode<Value: Decodable>(
        _ type: Value.Type,
        from data: Data,
        describedAs command: String
    ) throws -> Value {
        let decoder = JSONDecoder()
        // GitHub speaks ISO 8601 everywhere it sends a timestamp, and a comment's `createdAt` is
        // the first one an endpoint through here decodes.
        decoder.dateDecodingStrategy = .iso8601
        do {
            return try decoder.decode(type, from: data)
        } catch {
            // `unreadableDiff` is the seam's "the answer could not be lined up with what we asked":
            // loud rather than a silently empty file list.
            throw ReviewError.unreadableDiff(reason: "‘\(command)’ answered in a shape this app does not read")
        }
    }

    /// Decoded leniently, exactly as the local diff is: one file in a legacy encoding costs a
    /// replacement character, where a failable decode would make the pull request unreviewable.
    private func text(of data: Data) -> String {
        // swiftlint:disable:next optional_data_string_conversion
        String(decoding: data, as: UTF8.self)
    }
}

// MARK: - What is decoded

extension GitHubAPI {
    struct PullRequest: Decodable, Equatable, Sendable {
        let head: Commit
        let base: Commit
        let changedFiles: Int
        /// The `PR_kwDO…` id every GraphQL mutation is addressed by.
        let nodeID: String
        let title: String
        /// Null for a pull request nobody wrote a description for.
        let body: String?
        let draft: Bool
        /// `open` or `closed`; `merged` is a field of its own, and it outranks this one.
        let state: String
        let merged: Bool
        /// Absent for a comment whose author's account is gone, and for a pull request opened by
        /// one.
        let user: Account?
        /// Null unless auto-merge is armed.
        let autoMerge: AutoMerge?
        /// Null while GitHub is still computing it — never the same claim as `false` (ADR-006).
        let mergeable: Bool?
        /// Absent from an answer no version of the API actually sends, which is why it is read as none.
        let labels: [Label]?

        struct Commit: Decodable, Equatable, Sendable {
            let sha: String
            let ref: String
        }

        struct Account: Decodable, Equatable, Sendable {
            let login: String
        }

        struct AutoMerge: Decodable, Equatable, Sendable {
            /// `merge`, `squash` or `rebase`.
            let mergeMethod: String

            enum CodingKeys: String, CodingKey {
                case mergeMethod = "merge_method"
            }
        }

        struct Label: Decodable, Equatable, Sendable {
            let name: String
            let color: String
        }

        enum CodingKeys: String, CodingKey {
            case head
            case base
            case changedFiles = "changed_files"
            case nodeID = "node_id"
            case title
            case body
            case draft
            case state
            case merged
            case user
            case autoMerge = "auto_merge"
            case mergeable
            case labels
        }

        /// The four states as one answer: merged wins over closed, and a draft is an open pull
        /// request the author has not offered yet.
        var reviewState: PullRequestFacts.State {
            if merged { return .merged }
            if state == "closed" { return .closed }
            return draft ? .draft : .open
        }

        /// The REST half of the facts, which arrives with the read that resolves the diff — the
        /// GraphQL half is added by the caller, or left absent where it could not be read.
        func facts(signals: PullRequestFacts.Signals?) -> PullRequestFacts {
            PullRequestFacts(
                title: title,
                body: body ?? "",
                author: user?.login ?? "",
                baseBranch: base.ref,
                headBranch: head.ref,
                state: reviewState,
                autoMerge: autoMerge.map { PullRequestFacts.AutoMerge(method: Self.method(of: $0.mergeMethod)) },
                hasConflicts: mergeable.map { !$0 },
                signals: signals,
                labels: (labels ?? []).map { PullRequestFacts.Label(name: $0.name, color: $0.color) },
                headCommit: head.sha
            )
        }

        private static func method(of mergeMethod: String) -> PullRequestFacts.AutoMerge.Method {
            switch mergeMethod {
            case "squash": .squash
            case "rebase": .rebase
            default: .merge
            }
        }
    }

    /// One entry of `pulls/{n}/files` — and of `compare`, which answers with the same shape.
    struct FileEntry: Decodable, Equatable, Sendable {
        let filename: String
        let status: String
        let previousFilename: String?
        /// The file's blob, which is what the widener reads when the contents endpoint refuses.
        let sha: String?
        /// Absent for a binary blob and for a patch too large to send — GitHub does not say which,
        /// which is why `FileDiff.unavailable` is a claim about the *answer*.
        let patch: String?

        enum CodingKeys: String, CodingKey {
            case filename
            case status
            case previousFilename = "previous_filename"
            case sha
            case patch
        }
    }

    struct Comparison: Decodable, Equatable, Sendable {
        let totalCommits: Int
        let files: [FileEntry]?

        enum CodingKeys: String, CodingKey {
            case totalCommits = "total_commits"
            case files
        }
    }

    struct Blob: Decodable, Equatable, Sendable {
        let content: String
        let encoding: String
    }

    struct PullRequestSummary: Decodable, Equatable, Sendable {
        let number: Int
    }
}

// MARK: - The GraphQL half

extension GitHubAPI {
    /// GitHub's per-file Viewed state. `DISMISSED` is read as unviewed: it says the file changed
    /// after it was ticked, which dates the tick and says nothing about a mark of this head (ADR-009).
    enum ViewedState: String, Decodable, Equatable, Sendable, CaseIterable {
        case viewed = "VIEWED"
        case unviewed = "UNVIEWED"
        case dismissed = "DISMISSED"
    }

    /// Everything the mutations, the incremental range and the pending review need — in one query,
    /// because each of the three would otherwise cost a round trip of its own on every read.
    struct Node: Equatable, Sendable {
        /// What every mutation addresses the pull request by.
        let id: String
        /// The commit the viewer's last review was left at, `nil` when they have not reviewed yet.
        let lastReviewedCommit: String?
        /// The viewer's unpublished review, if they already have one. Only its author can see it,
        /// which is why asking for `PENDING` reviews is asking for the viewer's own.
        let pendingReviewID: String?
    }

    func node() async throws -> Node {
        let answer = try await graphQL(
            """
            query($owner: String!, $name: String!, $number: Int!) {
              repository(owner: $owner, name: $name) {
                pullRequest(number: $number) {
                  id
                  viewerLatestReview { commit { oid } }
                  reviews(states: PENDING, last: 10) { nodes { id viewerDidAuthor } }
                }
              }
            }
            """,
            locatorVariables,
            as: RepositoryAnswer<PullRequestNode>.self,
            describedAs: "POST /graphql pullRequest"
        )
        let node = answer.repository.pullRequest
        return Node(
            id: node.id,
            lastReviewedCommit: node.viewerLatestReview?.commit?.oid,
            pendingReviewID: node.reviews.nodes?.first(where: \.viewerDidAuthor)?.id
        )
    }

    /// The three facts REST cannot answer, in a query of their own.
    ///
    /// Apart from `node()` deliberately: this is the one query behind GitHub's `merge-info`
    /// preview, and folding it into the query every mutation depends on would let a retired preview
    /// take marks, comments and the incremental range down with the card (ADR-006).
    func signals() async throws -> PullRequestFacts.Signals {
        let answer = try await graphQL(
            """
            query($owner: String!, $name: String!, $number: Int!) {
              repository(owner: $owner, name: $name) {
                pullRequest(number: $number) {
                  reviewDecision
                  mergeStateStatus
                  commits(last: 1) { nodes { commit { statusCheckRollup { state } } } }
                }
              }
            }
            """,
            locatorVariables,
            as: RepositoryAnswer<SignalsNode>.self,
            describedAs: "POST /graphql signals",
            accepting: Self.mergeInfoPreview
        )
        let node = answer.repository.pullRequest
        return PullRequestFacts.Signals(
            reviewDecision: Self.decision(of: node.reviewDecision),
            mergeState: Self.mergeState(of: node.mergeStateStatus),
            checks: Self.checks(of: node.commits?.nodes?.first?.commit.statusCheckRollup?.state)
        )
    }

    /// Null is not a fourth verdict: it is a pull request nobody has been asked about.
    private static func decision(of reviewDecision: String?) -> PullRequestFacts.ReviewDecision {
        switch reviewDecision {
        case "APPROVED": .approved
        case "CHANGES_REQUESTED": .changesRequested
        case "REVIEW_REQUIRED": .reviewRequired
        default: .none
        }
    }

    private static func mergeState(of status: String?) -> PullRequestFacts.MergeState {
        switch status {
        // `HAS_HOOKS` is mergeable with pre-receive hooks, which is the same answer to a reviewer.
        case "CLEAN", "HAS_HOOKS": .clean
        case "BLOCKED": .blocked
        case "BEHIND": .behind
        case "DIRTY": .dirty
        case "UNSTABLE": .unstable
        case "DRAFT": .draft
        default: .unknown
        }
    }

    /// No rollup at all is a head commit nothing ran on, which is not the same as a run that
    /// has not finished.
    private static func checks(of state: String?) -> PullRequestFacts.Checks {
        switch state {
        case "SUCCESS": .passing
        case "FAILURE", "ERROR": .failing
        case "PENDING", "EXPECTED": .pending
        default: .none
        }
    }

    /// One POST for every row the recent-reviews list is showing, not one per row: GitHub answers a
    /// burst of individual reads with its secondary rate limit, and the owner, repository and number
    /// each alias needs are already known locally from the row's own URL.
    ///
    /// Aligned by index with `locators`. `nil` where the host had nothing to say about that one — a
    /// deleted repository or a renumbered pull request reads as `null` in GraphQL, not as an error.
    static func facts(
        for locators: [PullRequestLocator],
        token: String,
        fetch: @escaping Fetch = GitHubAPI.urlSession
    ) async throws -> [PullRequestFacts?] {
        guard !locators.isEmpty else { return [] }

        var declarations: [String] = []
        var fields: [String] = []
        var variables: [String: GraphQLValue] = [:]
        for (index, locator) in locators.enumerated() {
            declarations.append("$owner\(index): String!, $name\(index): String!, $number\(index): Int!")
            fields.append(
                """
                pr\(index): repository(owner: $owner\(index), name: $name\(index)) {
                  pullRequest(number: $number\(index)) {
                    title body isDraft state mergeable
                    author { login }
                    baseRefName headRefName
                    autoMergeRequest { mergeMethod }
                    labels(first: 20) { nodes { name color } }
                  }
                }
                """
            )
            variables["owner\(index)"] = .string(locator.owner)
            variables["name\(index)"] = .string(locator.repository)
            variables["number\(index)"] = .integer(locator.number)
        }

        // Any one locator reaches the same `/graphql` endpoint every other one would — the batch
        // is not addressed to a repository, the query variables are.
        let batch = GitHubAPI(locator: locators[0], token: token, fetch: fetch)
        let answer = try await batch.graphQL(
            "query(\(declarations.joined(separator: ", "))) {\n\(fields.joined(separator: "\n"))\n}",
            variables,
            as: BatchFactsAnswer.self,
            describedAs: "POST /graphql pullRequests"
        )
        return locators.indices.map { index in
            answer.entries["pr\(index)"]?.pullRequest.map(Self.batchFacts(of:))
        }
    }

    private static func batchFacts(of node: BatchFactsPullRequest) -> PullRequestFacts {
        PullRequestFacts(
            title: node.title,
            body: node.body,
            author: node.author?.login ?? "",
            baseBranch: node.baseRefName,
            headBranch: node.headRefName,
            state: batchState(state: node.state, isDraft: node.isDraft),
            autoMerge: node.autoMergeRequest.map { PullRequestFacts.AutoMerge(method: batchMergeMethod(of: $0.mergeMethod)) },
            hasConflicts: batchHasConflicts(mergeable: node.mergeable),
            labels: (node.labels?.nodes ?? []).map { PullRequestFacts.Label(name: $0.name, color: $0.color) }
        )
    }

    /// GraphQL's `state` already tells merged and closed apart, so — unlike REST's `merged` flag
    /// beside it — there is nothing left here to outrank.
    private static func batchState(state: String, isDraft: Bool) -> PullRequestFacts.State {
        switch state {
        case "MERGED": .merged
        case "CLOSED": .closed
        default: isDraft ? .draft : .open
        }
    }

    private static func batchMergeMethod(of value: String) -> PullRequestFacts.AutoMerge.Method {
        switch value {
        case "SQUASH": .squash
        case "REBASE": .rebase
        default: .merge
        }
    }

    /// `UNKNOWN` is the host still computing it — the same tri-state REST's null `mergeable` is.
    private static func batchHasConflicts(mergeable: String) -> Bool? {
        switch mergeable {
        case "CONFLICTING": true
        case "MERGEABLE": false
        default: nil
        }
    }

    /// Which files the viewer has already ticked on GitHub, all of them: the list is paginated, and
    /// stopping at the first page would show a reviewer's own ticks as unticked past file 100.
    func viewedStates() async throws -> [String: ViewedState] {
        var states: [String: ViewedState] = [:]
        var after: GraphQLValue = .null
        for _ in 1...Self.pageLimit {
            let answer = try await graphQL(
                """
                query($owner: String!, $name: String!, $number: Int!, $after: String) {
                  repository(owner: $owner, name: $name) {
                    pullRequest(number: $number) {
                      files(first: 100, after: $after) {
                        pageInfo { hasNextPage endCursor }
                        nodes { path viewerViewedState }
                      }
                    }
                  }
                }
                """,
                locatorVariables.merging(["after": after]) { _, new in new },
                as: RepositoryAnswer<ViewedFilesNode>.self,
                describedAs: "POST /graphql files"
            )
            guard let page = answer.repository.pullRequest.files else { break }
            for entry in page.nodes ?? [] {
                states[entry.path] = entry.viewerViewedState
            }
            guard page.pageInfo.hasNextPage, let cursor = page.pageInfo.endCursor else { break }
            after = .string(cursor)
        }
        return states
    }

    /// Every comment thread on the pull request, as the review's own value. Paginated for the reason
    /// `viewedStates()` is: stopping at the first page would hide the comments on a large review.
    ///
    /// The comments of one thread are capped at a page: a hundred-reply argument is read on the web,
    /// and this surface is for the remark and the answer to it.
    func reviewThreads() async throws -> [ReviewThread] {
        var threads: [ReviewThread] = []
        var after: GraphQLValue = .null
        for _ in 1...Self.pageLimit {
            let answer = try await graphQL(
                """
                query($owner: String!, $name: String!, $number: Int!, $after: String) {
                  repository(owner: $owner, name: $name) {
                    pullRequest(number: $number) {
                      reviewThreads(first: 100, after: $after) {
                        pageInfo { hasNextPage endCursor }
                        nodes {
                          id isResolved isOutdated path line diffSide subjectType
                          comments(first: 50) {
                            nodes { id author { login } body createdAt state viewerDidAuthor }
                          }
                        }
                      }
                    }
                  }
                }
                """,
                locatorVariables.merging(["after": after]) { _, new in new },
                as: RepositoryAnswer<ReviewThreadsNode>.self,
                describedAs: "POST /graphql reviewThreads"
            )
            guard let page = answer.repository.pullRequest.reviewThreads else { break }
            threads += (page.nodes ?? []).map(Self.reviewThread)
            guard page.pageInfo.hasNextPage, let cursor = page.pageInfo.endCursor else { break }
            after = .string(cursor)
        }
        return threads
    }

    private static func reviewThread(_ node: ReviewThreadNode) -> ReviewThread {
        ReviewThread(
            id: node.id,
            path: node.path,
            // `subjectType == FILE` and a thread the host answers with no line are the same thing:
            // a comment about the file. Neither may be guessed onto a line.
            anchor: node.subjectType == "FILE" ? .file : node.line.map {
                // `LEFT` is the removed side. Never assumed: writing is always `RIGHT`, but reading
                // has to carry what the host said, or a removed-side thread would claim a new-side
                // row that says something else.
                .line($0, side: node.diffSide == "LEFT" ? .old : .new)
            } ?? .file,
            isResolved: node.isResolved,
            isOutdated: node.isOutdated,
            comments: (node.comments.nodes ?? []).map { comment in
                ReviewThread.Comment(
                    id: comment.id,
                    author: comment.author?.login ?? "",
                    body: comment.body,
                    createdAt: comment.createdAt,
                    isDraft: comment.state == "PENDING",
                    isMine: comment.viewerDidAuthor
                )
            }
        )
    }

    /// An answer on the pending review, so it is a draft like everything else this app writes.
    func replyToThread(review: String, thread: String, body: String) async throws {
        _ = try await graphQL(
            """
            mutation($review: ID!, $thread: ID!, $body: String!) {
              addPullRequestReviewThreadReply(input: {
                pullRequestReviewId: $review, pullRequestReviewThreadId: $thread, body: $body
              }) {
                comment { id }
              }
            }
            """,
            ["review": .string(review), "thread": .string(thread), "body": .string(body)],
            as: Acknowledgement.self,
            describedAs: "POST /graphql addPullRequestReviewThreadReply"
        )
    }

    func setFileViewed(_ viewed: Bool, path: String, pullRequest id: String) async throws {
        let mutation = viewed ? "markFileAsViewed" : "unmarkFileAsViewed"
        _ = try await graphQL(
            """
            mutation($pullRequestId: ID!, $path: String!) {
              \(mutation)(input: {pullRequestId: $pullRequestId, path: $path}) { clientMutationId }
            }
            """,
            ["pullRequestId": .string(id), "path": .string(path)],
            as: Acknowledgement.self,
            describedAs: "POST /graphql \(mutation)"
        )
    }

    /// A review with no event: GitHub keeps it PENDING, which is what makes every comment this app
    /// writes a draft that survives quitting the app (ADR-010).
    func createPendingReview(pullRequest id: String) async throws -> String {
        let answer = try await graphQL(
            """
            mutation($pullRequestId: ID!) {
              addPullRequestReview(input: {pullRequestId: $pullRequestId}) {
                pullRequestReview { id }
              }
            }
            """,
            ["pullRequestId": .string(id)],
            as: AddedReview.self,
            describedAs: "POST /graphql addPullRequestReview"
        )
        return answer.addPullRequestReview.pullRequestReview.id
    }

    /// One comment thread on the pending review. `line == nil` is the file-level fallback: a comment
    /// that cannot be anchored to a line of GitHub's own diff still has to land somewhere visible,
    /// because dropping it silently would lose the reviewer's work (ADR-010).
    func addThread(
        review: String,
        path: String,
        body: String,
        line: Int?,
        startLine: Int? = nil
    ) async throws {
        var declarations = ["$review: ID!", "$path: String!", "$body: String!"]
        var fields = ["pullRequestReviewId: $review", "path: $path", "body: $body"]
        var variables: [String: GraphQLValue] = [
            "review": .string(review),
            "path": .string(path),
            "body": .string(body)
        ]
        if let line {
            declarations.append("$line: Int!")
            fields.append(contentsOf: ["line: $line", "side: RIGHT"])
            variables["line"] = .integer(line)
            if let startLine, startLine < line {
                declarations.append("$startLine: Int!")
                fields.append(contentsOf: ["startLine: $startLine", "startSide: RIGHT"])
                variables["startLine"] = .integer(startLine)
            }
        } else {
            fields.append("subjectType: FILE")
        }

        _ = try await graphQL(
            """
            mutation(\(declarations.joined(separator: ", "))) {
              addPullRequestReviewThread(input: {\(fields.joined(separator: ", "))}) {
                thread { id }
              }
            }
            """,
            variables,
            as: Acknowledgement.self,
            describedAs: "POST /graphql addPullRequestReviewThread"
        )
    }

    /// The verdict, and the comment it carries as the review's body. An empty comment is left out
    /// of the mutation entirely, so a wordless *Approve* is sent exactly as it was before there was
    /// a box to type one in (issue #122).
    func submit(review: String, event: String, body: String) async throws {
        var declarations = ["$review: ID!", "$event: PullRequestReviewEvent!"]
        var fields = ["pullRequestReviewId: $review", "event: $event"]
        var variables: [String: GraphQLValue] = ["review": .string(review), "event": .string(event)]
        if !body.isEmpty {
            declarations.append("$body: String!")
            fields.append("body: $body")
            variables["body"] = .string(body)
        }

        _ = try await graphQL(
            """
            mutation(\(declarations.joined(separator: ", "))) {
              submitPullRequestReview(input: {\(fields.joined(separator: ", "))}) {
                pullRequestReview { id }
              }
            }
            """,
            variables,
            as: Acknowledgement.self,
            describedAs: "POST /graphql submitPullRequestReview"
        )
    }

    private var locatorVariables: [String: GraphQLValue] {
        [
            "owner": .string(locator.owner),
            "name": .string(locator.repository),
            "number": .integer(locator.number)
        ]
    }
}

/// The two levels every one of these queries goes through. Generic over the node so each operation
/// decodes only its own fields, and flat rather than nested so no shape here is five types deep.
private struct RepositoryAnswer<Value: Decodable & Sendable>: Decodable, Sendable {
    let repository: Wrapper

    struct Wrapper: Decodable, Sendable {
        let pullRequest: Value
    }
}

private struct PullRequestNode: Decodable, Sendable {
    let id: String
    let viewerLatestReview: LatestReview?
    let reviews: PendingReviews
}

private struct SignalsNode: Decodable, Sendable {
    /// Null until somebody has been asked to review.
    let reviewDecision: String?
    let mergeStateStatus: String?
    let commits: CommitPage?
}

private struct CommitPage: Decodable, Sendable {
    let nodes: [CommitNode]?
}

private struct CommitNode: Decodable, Sendable {
    let commit: RollupCommit
}

private struct RollupCommit: Decodable, Sendable {
    /// Null on a commit nothing ran on.
    let statusCheckRollup: StatusCheckRollup?
}

private struct StatusCheckRollup: Decodable, Sendable {
    let state: String
}

/// One answer per alias `facts(for:)` built, decoded by name rather than by a fixed key — the
/// aliases (`pr0`, `pr1`, …) are only known once the query has been assembled.
private struct BatchFactsAnswer: Decodable, Sendable {
    let entries: [String: BatchFactsRepository]

    private struct AliasKey: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { return nil }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: AliasKey.self)
        var entries: [String: BatchFactsRepository] = [:]
        for key in container.allKeys {
            if let repository = try container.decodeIfPresent(BatchFactsRepository.self, forKey: key) {
                entries[key.stringValue] = repository
            }
        }
        self.entries = entries
    }
}

/// `nil` for a repository the token can no longer see — renamed, deleted, or made private since it
/// was last opened — which GraphQL answers with `null` rather than an error.
private struct BatchFactsRepository: Decodable, Sendable {
    let pullRequest: BatchFactsPullRequest?
}

private struct BatchFactsPullRequest: Decodable, Sendable {
    let title: String
    let body: String
    let isDraft: Bool
    let state: String
    let mergeable: String
    let author: BatchFactsAuthor?
    let baseRefName: String
    let headRefName: String
    let autoMergeRequest: BatchFactsAutoMerge?
    let labels: BatchFactsLabelPage?
}

private struct BatchFactsAuthor: Decodable, Sendable {
    let login: String
}

private struct BatchFactsAutoMerge: Decodable, Sendable {
    let mergeMethod: String
}

private struct BatchFactsLabelPage: Decodable, Sendable {
    let nodes: [BatchFactsLabel]?
}

private struct BatchFactsLabel: Decodable, Sendable {
    let name: String
    let color: String
}

private struct LatestReview: Decodable, Sendable {
    let commit: ReviewCommit?
}

private struct ReviewCommit: Decodable, Sendable {
    let oid: String
}

private struct PendingReviews: Decodable, Sendable {
    let nodes: [AuthoredReview]?
}

private struct AuthoredReview: Decodable, Sendable {
    let id: String
    let viewerDidAuthor: Bool
}

private struct ViewedFilesNode: Decodable, Sendable {
    let files: FilePage?
}

private struct ReviewThreadsNode: Decodable, Sendable {
    let reviewThreads: ReviewThreadPage?
}

private struct ReviewThreadPage: Decodable, Sendable {
    let pageInfo: PageInfo
    let nodes: [ReviewThreadNode]?
}

private struct ReviewThreadNode: Decodable, Sendable {
    let id: String
    let isResolved: Bool
    let isOutdated: Bool
    let path: String
    /// Absent on a thread the host no longer places in the diff, and on a file-level one.
    let line: Int?
    let diffSide: String?
    let subjectType: String?
    let comments: ReviewCommentPage
}

private struct ReviewCommentPage: Decodable, Sendable {
    let nodes: [ReviewCommentNode]?
}

private struct ReviewCommentNode: Decodable, Sendable {
    let id: String
    /// Absent for a comment whose author's account is gone.
    let author: CommentAuthor?
    let body: String
    let createdAt: Date
    /// `PENDING` while the review it belongs to is unpublished.
    let state: String
    let viewerDidAuthor: Bool
}

private struct CommentAuthor: Decodable, Sendable {
    let login: String
}

private struct FilePage: Decodable, Sendable {
    let pageInfo: PageInfo
    let nodes: [ViewedFile]?
}

private struct PageInfo: Decodable, Sendable {
    let hasNextPage: Bool
    let endCursor: String?
}

private struct ViewedFile: Decodable, Sendable {
    let path: String
    let viewerViewedState: GitHubAPI.ViewedState
}

private struct AddedReview: Decodable, Sendable {
    let addPullRequestReview: AddedReviewPayload
}

private struct AddedReviewPayload: Decodable, Sendable {
    let pullRequestReview: Identified
}

private struct Identified: Decodable, Sendable {
    let id: String
}

/// A mutation whose answer carries nothing this app reads. Decoding it as an empty shape is not
/// laziness: the thing that has to be checked about a mutation is the `errors` array, and that is
/// the envelope's job.
private struct Acknowledgement: Decodable, Sendable {}

/// A GraphQL variable. Three cases because three is what these operations pass: an id, a line
/// number, and a cursor that is null on the first page.
enum GraphQLValue: Encodable, Equatable, Sendable {
    case string(String)
    case integer(Int)
    case null

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case let .string(value): try container.encode(value)
        case let .integer(value): try container.encode(value)
        case .null: try container.encodeNil()
        }
    }
}
