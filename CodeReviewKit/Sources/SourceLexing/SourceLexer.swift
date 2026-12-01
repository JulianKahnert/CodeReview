/// The one place a language picks its lexer. Runs carry a semantic kind and never a colour, so a
/// caller renders them however its own layer does.
public enum SourceLexer {
    public static func runs(in text: String, language: SourceLanguage) -> [TokenRun] {
        switch language {
        case .swift: SwiftTokenizer.runs(in: text, from: SwiftTokenizer.entryState(for: text)).runs

        case .typescript: JavaScriptTokenizer.runs(
            in: text,
            from: JavaScriptTokenizer.entryState(for: text, dialect: .typeScript),
            dialect: .typeScript
        ).runs

        case .javascript: JavaScriptTokenizer.runs(
            in: text,
            from: JavaScriptTokenizer.entryState(for: text, dialect: .javaScript),
            dialect: .javaScript
        ).runs

        case .json: DataTokenizer.json(text)
        case .yaml: DataTokenizer.yaml(text)
        case .shell: DataTokenizer.shell(text)
        case .markdown: MarkdownTokenizer.runs(in: text)
        case .plain: []
        }
    }
}
