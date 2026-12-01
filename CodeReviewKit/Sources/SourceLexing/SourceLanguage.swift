/// Which lexer a file's content is read by — the extension point the Swift lexer kept open, now
/// that something else has come through it.
///
/// Every case beside Swift earns its place by needing no new ``TokenKind`` — and therefore no new
/// colour in either palette — so admitting one is a lexer change and not a `Theme` change.
/// TypeScript and JavaScript are one lexer behind two cases, because `type`, `interface` and
/// `keyof` are keywords in one dialect and ordinary identifiers in the other. Markdown holds to the
/// same rule by reusing kinds rather than fitting them: a heading takes a key's colour, emphasis a
/// keyword's, a link's text a member's.
public enum SourceLanguage: Equatable, Sendable {
    case swift
    case typescript
    case javascript
    case json
    case yaml
    case shell
    case markdown
    /// Rendered exactly as it was before there was a tokenizer at all.
    case plain

    public init(path: String) {
        let name = path.split(separator: "/").last.map(String.init) ?? path
        // By suffix rather than by a parsed extension, so `.github/workflows/pr.yml` and a dotfile
        // like `.zshrc` are answered by the same rule.
        switch true {
        case name.hasSuffix(".swift"): self = .swift

        // Each of the eight needs its own row: `hasSuffix(".ts")` is false for `app.mts`, and
        // `hasSuffix(".js")` is false for `app.jsx` and `app.mjs` — the shared trailing letters
        // are not the whole suffix. A `.d.ts` declaration file ends in `.ts` and is typescript too.
        case name.hasSuffix(".ts"), name.hasSuffix(".tsx"), name.hasSuffix(".mts"), name.hasSuffix(".cts"):
            self = .typescript

        case name.hasSuffix(".js"), name.hasSuffix(".jsx"), name.hasSuffix(".mjs"), name.hasSuffix(".cjs"):
            self = .javascript

        case name.hasSuffix(".md"), name.hasSuffix(".markdown"): self = .markdown
        case name.hasSuffix(".json"): self = .json
        case name.hasSuffix(".yml"), name.hasSuffix(".yaml"): self = .yaml
        case name.hasSuffix(".sh"), name.hasSuffix(".bash"), name.hasSuffix(".zsh"): self = .shell

        // A shell file is routinely named for what it *is* rather than for its syntax; these three
        // are the ones this repository and its siblings actually contain.
        case name == ".zshrc", name == ".bashrc", name == ".profile": self = .shell
        default: self = .plain
        }
    }

    /// The extension of a file no lexer claims — lowercased and with its dot, `nil` for anything
    /// there would be nothing to ask about: a lexed file, and a name carrying no extension at all.
    public static func unlexedExtension(of path: String) -> String? {
        let name = path.split(separator: "/").last.map(String.init) ?? path
        // From the *last* dot, and never the leading one: `.gitignore` is a name, not an extension.
        guard Self(path: path) == .plain,
              let dot = name.lastIndex(of: "."), dot != name.startIndex else { return nil }
        let suffix = name[name.index(after: dot)...]
        return suffix.isEmpty ? nil : ".\(suffix.lowercased())"
    }
}
