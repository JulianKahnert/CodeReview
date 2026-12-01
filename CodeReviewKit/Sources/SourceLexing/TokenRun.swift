/// What a lexer says about a stretch of source, with no opinion about how it looks: the
/// classification is the state's to resolve and the colour is the `Theme`'s to pick.
public enum TokenKind: String, Equatable, Sendable, CaseIterable {
    case keyword
    case string
    case comment
    case number
    /// A capitalised identifier — a heuristic, not a resolved type.
    case type
    /// An identifier immediately followed by `(`.
    case call
    /// A leading-dot member, where the type is inferred: the `callout` of `.callout`. A member
    /// reached *through* an instance — the `bar` of `foo.bar` — deliberately has no kind: GitHub
    /// renders it as plain code, and a kind coloured like `codeForeground` is a run that says
    /// nothing.
    case dotAccess
    /// `@attribute`, `#macro`, `#if` — everything the compiler reads before the code means anything.
    case preprocessing
}

/// One classified stretch of the text it was lexed from, in **UTF-16 offsets** — what
/// `NSTextStorage` speaks. A run always ends on a character boundary.
public struct TokenRun: Equatable, Sendable {
    public let kind: TokenKind
    public let range: Range<Int>

    public init(kind: TokenKind, range: Range<Int>) {
        self.kind = kind
        self.range = range
    }
}
