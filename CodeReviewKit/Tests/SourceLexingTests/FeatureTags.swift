import Testing

/// Duplicated from `ReviewUITests/FeatureTags.swift`, the canonical registry — a test
/// target cannot see another target's sources (ADR-001).
extension Tag {
    /// Swift source is token-coloured, in the diff and while editing.
    @Tag static var swiftSyntax: Self
    /// JSON, YAML and shell are token-coloured too, through the same seam as Swift.
    @Tag static var configurationSyntax: Self
    /// TypeScript and JavaScript are token-coloured too, dialect-aware — `type` and `interface`
    /// are keywords in one and plain identifiers in the other.
    @Tag static var typeScriptSyntax: Self
    /// A file whose extension no lexer claims offers to ask for it, once per extension.
    @Tag static var languageRequest: Self
    /// Markdown is token-coloured on the kinds that already exist — no new colour in either palette.
    @Tag static var markdownSyntax: Self
}
