import Testing

/// One tag per user-facing capability — the app's feature list, held against the tests and the
/// manual by `FeatureCoverageTests` (ADR-001). The headings name the page `FeatureManual` maps to.
extension Tag {

    // MARK: - Open a local repository

    /// Point the app at a repository and see its uncommitted changes as a unified diff.
    @Tag static var openRepository: Self
    /// What is remembered is the reviewer's *grant* to the folder, not its path — and a folder
    /// chosen inside a repository is asked once for the toplevel the review needs.
    @Tag static var repositoryGrant: Self
    /// A linked worktree — or a submodule, which has the identical shape — keeps its git data in
    /// another repository, which is asked for once and held beside the review.
    @Tag static var linkedWorktree: Self
    /// An empty Recent group offers to create the example repository, which opens at once.
    @Tag static var exampleRepository: Self
    /// With the global ignore file granted in Settings, what it ignores stays out of a local
    /// review too. A pull request's file list is the host's, and no ignore rule reaches it.
    @Tag static var globalIgnoreGrant: Self

    // MARK: - Open a pull request

    /// A `github.com` pull request URL opens in the same review surface as a local repository.
    @Tag static var pullRequestReview: Self
    /// ⇧⌘O opens a pull request by URL or `owner/repo#123` from inside the app.
    @Tag static var openPullRequestPrompt: Self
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
    /// Settings ▸ General turns the clipboard offer off and on.
    @Tag static var clipboardWatchSetting: Self

    // MARK: - Reopen a recent review

    /// The app opens on a chooser of the reviews it was pointed at last, newest first, and resumes
    /// nothing by itself.
    @Tag static var recentReviews: Self
    /// The chooser drops a row whose folder is gone before it offers it, silently — a removed
    /// worktree above all.
    @Tag static var staleRecentRows: Self
    /// A chooser row names its pull request `repo#n` beside the title the host answered with, and
    /// says beneath it where the pull request went.
    @Tag static var pullRequestRowTitle: Self
    /// Approving a local repository commits the index — every viewed hunk, and nothing else.
    @Tag static var conclude: Self
    /// `Esc` out of the file list leaves the review and puts the window back on the chooser.
    @Tag static var leaveReview: Self
    /// The chooser opens on the newest row under *Recent* and is walked with `j`/`k`, opened with
    /// `l` — on first launch and every time `Esc` puts a window back on it.
    @Tag static var chooserKeys: Self
    /// Every chooser row carries a straight leading bar in its pull request's state colour, or the
    /// local repository's own; a legend under the cards names them.
    @Tag static var chooserStateBars: Self
    /// Every chooser group keeps its header once it has an answer; an empty one holds one quiet
    /// line instead of rows.
    @Tag static var emptyGroupPlaceholder: Self
    /// A pop-up under the app's name and version filters the chooser by owner, for every window at
    /// once and across launches; a local repository without a GitHub remote is listed only under *All*.
    @Tag static var ownerFilter: Self

    // MARK: - Set up a GitHub token

    /// The credential: an environment variable or the Keychain, and the prompt at the door when
    /// there is neither.
    @Tag static var gitHubToken: Self
    /// The token prompt offers the GitHub CLI's own token, copied into the Keychain.
    @Tag static var ghTokenHandover: Self
    /// The same prompt shows `gh auth token` and copies it, for the machine where the app cannot run
    /// `gh` but the reviewer can.
    @Tag static var ghTokenCommand: Self
    /// A refused token raises the prompt again, and Settings ▸ GitHub Token takes a new one on
    /// purpose — a credential that has stopped working is replaceable from inside the app.
    @Tag static var tokenReplacement: Self
    /// The chooser says so when no token is stored or the host refused the one that is: a tip under
    /// the Your Turn heading, whose one action opens Settings.
    @Tag static var tokenTip: Self

    // MARK: - Walk the changed files

    /// The two-pane focus model and the moves between panes — descend into the diff, ascend back
    /// to the file list.
    @Tag static var paneFocus: Self
    /// `j`/`k`/`↓`/`↑` walk the changed files in file-mode; the diff pane follows.
    @Tag static var fileMotion: Self
    /// `f` lists only the files not yet viewed, keeping the one under the cursor and the one the
    /// last mark completed.
    @Tag static var fileFilter: Self
    /// `/` opens a field over the file list and narrows it to the files whose path contains what
    /// is typed, case-insensitively; `Esc` clears it, `↩` keeps it.
    @Tag static var fileSearch: Self

    // MARK: - Walk the hunks

    /// `j`/`k` walk hunks in hunk-mode; exactly one is highlighted at all times.
    @Tag static var hunkMotion: Self
    /// Motion past a file's last hunk rolls into the next file and never wraps.
    @Tag static var continuousFlow: Self
    /// Moving to a hunk scrolls its first lines into view, top edge first.
    @Tag static var hunkReveal: Self
    /// The banner opens with git's line range — the run's own, on a split hunk.
    @Tag static var hunkBanner: Self

    // MARK: - Read around a change

    /// Widen or narrow the context around every change, one line at a time or the whole file.
    @Tag static var contextExpand: Self
    /// `Ctrl-j`/`Ctrl-k` scroll the diff half a pane; the highlight stays put.
    @Tag static var halfPageScroll: Self

    // MARK: - Mark what you have read

    /// `Space` marks the whole file from the file list.
    @Tag static var fileMark: Self
    /// A file completes itself once every one of its hunks is marked.
    @Tag static var fileCompletes: Self
    /// `Space` marks the highlighted hunk, which folds to its banner; the highlight stays.
    @Tag static var hunkMark: Self
    /// `Enter` folds or un-folds a hunk without touching its mark.
    @Tag static var manualFold: Self
    /// Descending into an already-viewed file re-opens its lines for a second read.
    @Tag static var lookAgain: Self
    /// The `x/y` viewed count and the progress bar.
    @Tag static var markProgress: Self
    /// Settings ▸ General moves the review on to the next file, hunk or line when a mark ticks
    /// something off; off to begin with.
    @Tag static var markAdvanceSetting: Self
    /// Settings ▸ General turns the app's motion off — the checkmark's draw-on, the fold's curve
    /// and the glide to the next hunk; on to begin with, and off while macOS reduces motion.
    @Tag static var showAnimationsSetting: Self
    /// Settings ▸ Appearance sizes the file list and the diff pane — tree, path band, hunk
    /// headers, code, comments and the editor — in four steps; Default to begin with.
    @Tag static var textSizeSetting: Self

    // MARK: - Stage line by line

    /// `l` descends into a hunk's lines and `Space` stages the one under the cursor; what that
    /// leaves shows one ring out as an in-progress checkbox, with the staged lines dimmed.
    @Tag static var lineStaging: Self
    /// The line cursor walks the page that is on screen and the pane holds still until it reaches
    /// an edge — every editor's scrolling, and not the hunk step's top-edge reveal.
    @Tag static var lineCursorScroll: Self

    // MARK: - Edit while reviewing

    /// `i` opens the file in a card that comes out of the hunk; leaving commits the buffer.
    @Tag static var editSession: Self
    /// One-level undo of the last commit.
    @Tag static var undoEdit: Self
    /// A refused commit keeps the reviewer's text behind a banner.
    @Tag static var editFailure: Self
    /// `t` inserts a review-marker line at the hunk with one key.
    @Tag static var reviewTodo: Self
    /// `i` and `t` open in line-mode too, at the line under the cursor rather than at the hunk's
    /// first change.
    @Tag static var lineAnchoredEdit: Self
    /// `i` and `t` in file-mode open a session at the top of the file, and say so where the file has
    /// nothing to type into.
    @Tag static var wholeFileNote: Self

    // MARK: - Comment on a pull request

    /// Marks round-trip through GitHub's per-file Viewed checkbox; everything finer than a file is a
    /// session overlay over it, down to the change line.
    @Tag static var pullRequestMarks: Self
    /// A comment can carry a suggestion GitHub can apply, and both go onto the pending review. An
    /// *edit* does not become one: a pull request's files are the author's, so `write(_:.text(_:))`
    /// refuses.
    @Tag static var suggestionComment: Self
    /// `⌘⏎` opens the verdict overlay and submits the pending review.
    @Tag static var reviewVerdict: Self
    /// The verdict card carries a comment, sent to the host as the review's body.
    @Tag static var verdictComment: Self
    /// `r` asks the seam for the changes since the viewer's last review instead of all of them.
    @Tag static var incrementalRange: Self
    /// `c` opens a popover anchored at the commented line, listing that file's threads with their
    /// resolution state, and marking every commented line that is rendered.
    @Tag static var reviewComments: Self
    /// `i` and `t` open a composer carrying prose and, for `i`, the hunk's lines as a suggestion.
    @Tag static var commentComposer: Self
    /// `i` on a selected comment answers it, on the pending review.
    @Tag static var commentReply: Self
    /// `i` and `t` in file-mode open a draft the host anchors to the whole file rather than a line.
    @Tag static var wholeFileComment: Self
    /// A comment marker takes the draft colour wherever unsent work hangs under it — the line, the
    /// hunk banner and the file row alike.
    @Tag static var draftMarkerColour: Self
    /// A comment stays in the list while it is on its way to the host, and a refused one brings its
    /// popover back with the words in the composer.
    @Tag static var pendingComment: Self

    // MARK: - Review with Claude Code

    /// Settings ▸ General ▸ Claude Code turns the app's local server on and off, says what the port
    /// is doing, and hands over the line that adds the app to Claude Code.
    @Tag static var claudeCodeServer: Self
    /// What Claude Code writes arrives as a proposal in the comments popover, anchored by a line's
    /// text, kept per pull request on this Mac until the review is submitted.
    @Tag static var claudeProposals: Self
    /// `⌘⏎` posts a proposal like a comment typed by hand, `i` opens its words to change, `x` rejects it.
    @Tag static var proposalJudgement: Self
    /// A hint is Claude Code's note to the reviewer: ticked off with `⌘⏎`, and never sent to the host.
    @Tag static var reviewerHints: Self
    /// The seven tools Claude Code calls over 127.0.0.1: listing and opening pull requests, reading
    /// the changes and the comments, and adding, changing and taking back proposals.
    @Tag static var mcpTools: Self

    // MARK: - Read the pull request's info

    /// The card carries the pull request's description and the facts that decide whether it can
    /// land — and the poll keeps them current, so an approval or a CI flip arrives without ⌘R.
    @Tag static var pullRequestInfo: Self
    /// A chooser row carries GitHub's own colour for the state its pull request is in, and keeps
    /// the neutral one where the state could not be read.
    @Tag static var pullRequestStateColour: Self
    /// The card's label chips, in the host's order and in the label's own colour, pulled into a
    /// band the appearance can read; a pull request with none says so.
    @Tag static var pullRequestLabels: Self
    /// `owner/repo #123` under the title opens the pull request's own page on click, and the
    /// keyboard is unaffected while the card stays open.
    @Tag static var pullRequestAddress: Self
    /// The toolbar carries the pull request's own verdict beside the state badge, and turns to a
    /// spinner while a read the reviewer is waiting on is in flight.
    @Tag static var reviewDecisionInToolbar: Self

    // MARK: - Open what you are reading

    /// `o` opens the file in Xcode, at the line you are reading. Clicking the diff band's path
    /// only copies it, in both modes.
    @Tag static var openInEditor: Self
    /// Over a pull request, `o` opens the pull request's own diff on github.com, at this file.
    @Tag static var openOnGitHub: Self
    /// Which Xcode project `o` opens the file in is the reviewer's to name, per repository, for a
    /// repository another workspace already has open. Unnamed, it is the repository itself.
    @Tag static var xcodeProjectChoice: Self
    /// With Xcode's DerivedData folder granted, the project is found rather than configured: the
    /// workspace whose resolved packages include the repository.
    @Tag static var xcodeProjectDiscovery: Self

    // MARK: - Work in several windows

    /// Several windows, each holding its own review, and a new window opening on the chooser.
    @Tag static var manyWindows: Self
    /// The window opens at the size and place the reviewer last left it, and a second review
    /// cascades instead of landing on the first.
    @Tag static var rememberedWindowFrame: Self
    /// A window that becomes key again takes the keyboard back on its own, and so does a review
    /// that lost it inside its own window — no click into a pane.
    @Tag static var keyboardReclaim: Self

    // MARK: - Keep the review up to date

    /// The review always reflects the local repository; an external edit re-reads it.
    @Tag static var liveReload: Self
    /// A pull request stays live through a poll rather than FSEvents, and the surface cannot tell.
    @Tag static var pullRequestPolling: Self
    /// ⌘R asks the surface in front of the reviewer for its state again: the host for a pull
    /// request, the tree for a local repository, *Your Turn*, *Waiting* and the sweep for the chooser.
    @Tag static var manualRefresh: Self

    // MARK: - Keymap

    /// The context-sensitive keybinding hint bar along the bottom.
    @Tag static var hintBar: Self
    /// `?` shows the full keymap as an overlay that silences every other key.
    @Tag static var helpOverlay: Self
    /// Every bound key has a legend entry, and the arrows alias `hjkl` through one motion table.
    @Tag static var keymapLegend: Self

    // MARK: - Marks and progress

    /// A viewed hunk is a staged hunk: marks live in git's index.
    @Tag static var marksInIndex: Self
    /// Changes already staged open as viewed, and reset when their content changes.
    @Tag static var stagedOpensViewed: Self
    /// A hunk the index holds only part of renders as its change runs, each marking on its own.
    @Tag static var runSeam: Self
    /// While a mark is with the store its checkbox shows an indicator rather than either value.
    @Tag static var markPending: Self
    /// A refused stage shows a banner and the checkbox does not flip.
    @Tag static var markFailure: Self
    /// A path the app cannot stage without changing what it means — one behind a git filter it
    /// cannot run — refuses the mark instead of writing something else.
    @Tag static var unmarkablePath: Self
    /// Content staged and then reverted on disk renders as removal rows under its own banner
    /// instead of an empty diff; Space stages the revert, line-mode and insert refuse on it.
    @Tag static var residueRows: Self

    // MARK: - Copy code out of the diff

    /// A drag selects across the lines of a hunk; ⌘C copies the code, numbers excluded.
    @Tag static var codeCopy: Self

    // MARK: - Language support

    /// Swift source is token-coloured, in the diff and while editing.
    @Tag static var swiftSyntax: Self
    /// A changed line marks the parts that actually differ from the line it replaces, so a moved
    /// space is visible and a one-word edit does not read like a rewrite.
    @Tag static var intralineDiff: Self
    /// JSON, YAML and shell are token-coloured too, through the same seam as Swift.
    @Tag static var configurationSyntax: Self
    /// TypeScript and JavaScript are token-coloured too, dialect-aware — `type` and `interface`
    /// are keywords in one and plain identifiers in the other.
    @Tag static var typeScriptSyntax: Self
    /// A file whose extension no lexer claims offers to ask for it, once per extension.
    @Tag static var languageRequest: Self
    /// Markdown is token-coloured on the kinds that already exist — no new colour in either palette.
    @Tag static var markdownSyntax: Self

    // MARK: - Local repositories and pull requests

    /// What the answer has to admit about itself — a withheld patch, a truncated list, a baseline
    /// that is gone — reaches the reviewer as a banner.
    @Tag static var changeSetNotice: Self

    // MARK: - Open from the terminal

    /// A folder handed to the app as a Launch Services document open — `open -b … <path>`, Finder's
    /// "Open With", or a Dock drag — opens as a review.
    @Tag static var terminalOpen: Self
    /// The App-menu card and Settings ▸ General ▸ Terminal both hand over the alias, and copy it
    /// on click.
    @Tag static var terminalCommand: Self

    // MARK: - Your first review

    /// The first review walks the reviewer through the three modes, one step at a time, each one
    /// retiring as the move it describes is made; the pull request's info badge joins on the first
    /// pull request.
    @Tag static var guidedTour: Self
    /// Settings ▸ General starts the walk-through over, and the chooser's token tip is unaffected.
    @Tag static var tourReplay: Self

    // MARK: - Getting in touch

    /// Settings ▸ General shows the support address and composes a mail to it.
    @Tag static var supportContact: Self
}

/// The manual page that describes each feature, by the page file's base name — the declaration
/// `FeatureCoverageTests` holds against the tags, in place of searching the articles (ADR-001).
enum FeatureManual {
    static let pages: [String: [String]] = [
        "OpeningALocalRepository": [
            "openRepository", "repositoryGrant", "linkedWorktree", "exampleRepository", "globalIgnoreGrant"
        ],
        "OpeningAPullRequest": [
            "pullRequestReview", "openPullRequestPrompt", "reviewRequests", "ownPullRequests",
            "humanReview", "clipboardSuggestion", "clipboardWatchSetting"
        ],
        "ReopeningARecentReview": [
            "recentReviews", "staleRecentRows", "pullRequestRowTitle",
            "leaveReview", "chooserKeys", "chooserStateBars", "ownerFilter", "emptyGroupPlaceholder"
        ],
        "SettingUpAGitHubToken": [
            "gitHubToken", "ghTokenHandover", "ghTokenCommand", "tokenReplacement", "tokenTip"
        ],
        "WalkingTheChangedFiles": ["paneFocus", "fileMotion", "fileFilter", "fileSearch"],
        "WalkingHunks": ["hunkMotion", "continuousFlow", "hunkReveal", "hunkBanner"],
        "ReadingAroundAChange": ["contextExpand", "halfPageScroll", "textSizeSetting"],
        "MarkingWhatYouHaveRead": [
            "fileMark", "fileCompletes", "hunkMark", "manualFold", "lookAgain", "markProgress",
            "markAdvanceSetting", "showAnimationsSetting"
        ],
        "StagingLineByLine": ["lineStaging", "lineCursorScroll"],
        "EditingWhileReviewing": [
            "editSession", "undoEdit", "editFailure", "reviewTodo", "lineAnchoredEdit", "wholeFileNote"
        ],
        "CommentingOnAPullRequest": [
            "pullRequestMarks", "suggestionComment", "reviewVerdict", "verdictComment", "incrementalRange",
            "reviewComments", "commentComposer", "commentReply", "draftMarkerColour", "pendingComment",
            "wholeFileComment"
        ],
        "ReviewingWithClaudeCode": [
            "claudeCodeServer", "claudeProposals", "proposalJudgement", "reviewerHints", "mcpTools"
        ],
        "ReadingThePullRequestInfo": [
            "pullRequestInfo", "pullRequestStateColour", "pullRequestLabels", "pullRequestAddress",
            "reviewDecisionInToolbar"
        ],
        "OpeningWhatYouAreReading": ["openInEditor", "openOnGitHub", "xcodeProjectChoice", "xcodeProjectDiscovery"],
        "WorkingInSeveralWindows": ["manyWindows", "rememberedWindowFrame", "keyboardReclaim"],
        "KeepingTheReviewUpToDate": ["liveReload", "pullRequestPolling", "manualRefresh"],
        "Keymap": ["hintBar", "helpOverlay", "keymapLegend"],
        "MarksAndProgress": [
            "marksInIndex", "stagedOpensViewed", "runSeam", "markPending", "markFailure", "unmarkablePath",
            "residueRows"
        ],
        "CopyingCode": ["codeCopy"],
        "LanguageSupport": [
            "swiftSyntax", "intralineDiff", "configurationSyntax", "typeScriptSyntax", "languageRequest", "markdownSyntax"
        ],
        "LocalRepositoriesAndPullRequests": ["changeSetNotice", "conclude"],
        "OpeningFromTheTerminal": ["terminalOpen", "terminalCommand"],
        "YourFirstReview": ["guidedTour", "tourReplay"],
        "GettingInTouch": ["supportContact"]
    ]
}
