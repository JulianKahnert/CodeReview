import Testing

/// Duplicated from `ReviewUITests/FeatureTags.swift`, the canonical registry — a test target
/// cannot see another target's sources (ADR-001).
extension Tag {
    /// The seven tools Claude Code calls over 127.0.0.1: listing and opening pull requests, reading
    /// the changes and the comments, and adding, changing and taking back proposals.
    @Tag static var mcpTools: Self
}
