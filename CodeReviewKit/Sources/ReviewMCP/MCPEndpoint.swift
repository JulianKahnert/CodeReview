import Foundation
import MCP

/// The one file that imports the MCP SDK: an HTTP request in, the protocol over the tool catalog, a response out.
/// A fresh `Server` per request, because the SDK's refuses every `initialize` after its first (ADR-014).
struct MCPEndpoint: Sendable {
    let catalog: ToolCatalog

    private static let instructions = """
        CodeReview is the app the reviewer reads this pull request in. Nothing you write here is published: every comment you add is a \
        proposal in CodeReview, and the reviewer accepts or rejects each one. Start with review_list, or review_open with the pull request's \
        URL. Before comment_add, call changes_list to see which lines the review shows, and comments_list to see what is already said — \
        including proposals the reviewer rejected, which you must not propose again. Anchor a comment with the line number and that line's \
        exact text. Address the developer for a finding in the code, the reviewer for something they should check themselves.
        """

    /// `boundPort` is the port the listener holds, which the `Host` and `Origin` checks name.
    func handle(_ request: HTTPMessage.Request, boundPort: UInt16) async -> HTTPMessage.Response {
        let path = request.path.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init)
        guard path == "/mcp" else {
            return Self.plain(status: 404, "Nothing is served at that path. The MCP endpoint is /mcp.")
        }

        let server = Server(
            name: "codereview",
            version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0",
            title: "CodeReview",
            instructions: Self.instructions,
            capabilities: .init(tools: .init(listChanged: false))
        )
        await register(on: server)

        let transport = StatelessHTTPServerTransport(validationPipeline: StandardValidationPipeline(validators: [
            OriginValidator.localhost(port: Int(boundPort)),
            AcceptHeaderValidator(mode: .jsonOnly),
            ContentTypeValidator(),
            ProtocolVersionValidator()
        ]))
        do {
            try await server.start(transport: transport)
        } catch {
            return Self.plain(status: 500, "The MCP server could not start: \(error.localizedDescription)")
        }
        let response = await transport.handleRequest(
            HTTPRequest(method: request.method, headers: request.headers, body: request.body, path: path)
        )
        await server.stop()

        if case .stream = response {
            return Self.plain(status: 500, "The MCP server answered with a stream, which this endpoint does not serve.")
        }
        return HTTPMessage.Response(status: response.statusCode, headers: response.headers, body: response.bodyData ?? Data())
    }

    private func register(on server: Server) async {
        let catalog = catalog
        await server.withMethodHandler(ListTools.self) { _ in
            let schemas = JSONDecoder()
            return ListTools.Result(tools: try ToolCatalog.definitions.map { definition in
                Tool(
                    name: definition.name,
                    description: definition.description,
                    inputSchema: try schemas.decode(Value.self, from: Data(definition.inputSchema.utf8)),
                    annotations: Tool.Annotations(
                        readOnlyHint: definition.readOnly,
                        destructiveHint: definition.destructive,
                        idempotentHint: definition.idempotent,
                        openWorldHint: false
                    )
                )
            })
        }
        await server.withMethodHandler(CallTool.self) { parameters in
            let arguments = try JSONEncoder().encode(parameters.arguments ?? [:])
            let outcome = await catalog.call(parameters.name, arguments: arguments)
            return CallTool.Result(
                content: [.text(text: outcome.text, annotations: nil, _meta: nil)],
                isError: outcome.isError ? true : nil
            )
        }
    }

    private static func plain(status: Int, _ sentence: String) -> HTTPMessage.Response {
        HTTPMessage.Response(
            status: status,
            headers: ["Content-Type": "text/plain; charset=utf-8"],
            body: Data(sentence.utf8)
        )
    }
}
