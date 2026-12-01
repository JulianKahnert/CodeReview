import Testing

/// Duplicated from `ReviewUITests/FeatureTags.swift`, the canonical registry — a test
/// target cannot see another target's sources (ADR-001).
extension Tag {
    /// A `github.com` pull request URL opens in the same review surface as a working tree.
    @Tag static var pullRequestReview: Self
    /// `i` and `t` in file-mode open a session at the top of the file, and say so where the file has
    /// nothing to type into.
    @Tag static var wholeFileNote: Self
    /// The app opens on a chooser of the reviews it was pointed at last, newest first, and resumes
    /// nothing by itself.
    @Tag static var recentReviews: Self
}
