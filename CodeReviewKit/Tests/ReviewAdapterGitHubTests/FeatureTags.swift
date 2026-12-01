import Testing

/// Duplicated from `ReviewUITests/FeatureTags.swift`, the canonical registry — a test
/// target cannot see another target's sources (ADR-001).
extension Tag {
    /// The chooser lists the open pull requests waiting on this reviewer in *Your Turn*, after their
    /// own, each naming who asked; with no token there are none once the search has answered.
    @Tag static var reviewRequests: Self
    /// The reviewer's own open pull requests fill the chooser's *Your Turn* and *Waiting* groups,
    /// each row saying why it is there and how many days ago it last changed.
    @Tag static var ownPullRequests: Self
    /// A row of *Your Turn* or *Waiting* shows its human review — a bot's never sets it — and the
    /// unresolved comments, a bot's included; the review decides the order and "Ready to merge".
    @Tag static var humanReview: Self
    /// Coming forward with a pull request address on the clipboard offers to open it, with its
    /// title and state, unless a window is already reviewing it.
    @Tag static var clipboardSuggestion: Self
    /// The credential: an environment variable or the Keychain, and the prompt at the door when
    /// there is neither.
    @Tag static var gitHubToken: Self
    /// The token prompt offers the GitHub CLI's own token, copied into the Keychain.
    @Tag static var ghTokenHandover: Self
    /// The chooser says so when no token is stored or the host refused the one that is: a tip above
    /// the list, whose one action opens Settings.
    @Tag static var tokenTip: Self
    /// `l` descends into a hunk's lines and `Space` stages the one under the cursor; what that
    /// leaves shows one ring out as an in-progress checkbox, with the staged lines dimmed.
    @Tag static var lineStaging: Self
    /// Marks round-trip through GitHub's per-file Viewed checkbox; everything finer than a file is a
    /// session overlay over it, down to the change line.
    @Tag static var pullRequestMarks: Self
    /// A comment can carry a suggestion GitHub can apply, and both go onto the pending review. An
    /// *edit* does not become one: a pull request's files are the author's, so `write(_:.text(_:))`
    /// refuses.
    @Tag static var suggestionComment: Self
    /// `c` opens a popover anchored at the commented line, listing that file's threads with their
    /// resolution state, and marking every commented line that is rendered.
    @Tag static var reviewComments: Self
    /// `i` and `t` open a composer carrying prose and, for `i`, the hunk's lines as a suggestion.
    @Tag static var commentComposer: Self
    /// `i` on a selected comment answers it, on the pending review.
    @Tag static var commentReply: Self
    /// The verdict card carries a comment, sent to the host as the review's body.
    @Tag static var verdictComment: Self
    /// `i` and `t` in file-mode open a draft the host anchors to the whole file rather than a line.
    @Tag static var wholeFileComment: Self
    /// The card carries the pull request's description and the facts that decide whether it can
    /// land — and the poll keeps them current, so an approval or a CI flip arrives without ⌘R.
    @Tag static var pullRequestInfo: Self
    /// A chooser row carries GitHub's own colour for the state its pull request is in, and keeps
    /// the neutral one where the state could not be read.
    @Tag static var pullRequestStateColour: Self
    /// The card's label chips, in the host's order and in the label's own colour, pulled into a
    /// band the appearance can read; a pull request with none says so.
    @Tag static var pullRequestLabels: Self
    /// A pull request stays live through a poll rather than FSEvents, and the surface cannot tell.
    @Tag static var pullRequestPolling: Self
    /// A hunk the index holds only part of renders as its change runs, each marking on its own.
    @Tag static var runSeam: Self
}
