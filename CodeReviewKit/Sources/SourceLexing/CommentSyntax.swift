/// The line-comment token for a file, by the language it is read as. JSON has none and keeps `//`
/// for the reason an unknown file does: a wrong token is fixable, a refusal is a dead end. Markdown
/// keeps it too — `<!--` is half a pair, and inserted alone it hides the rest of the rendered page.
public enum CommentSyntax {
    public static func lineToken(for language: SourceLanguage) -> String {
        switch language {
        case .yaml, .shell: "#"
        case .swift, .typescript, .javascript, .json, .markdown, .plain: "//"
        }
    }
}
