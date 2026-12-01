import Models
import SourceLexing

/// What the title bands and the banners above the content render — everything that is not one
/// pane's own, which is why it stays here after the split. A view lays out the
/// values it is handed, and every question about *which* state a row is in is answered once,
/// where a test can read the answer.
extension ReviewFeature.State {
    public var isDiffFocused: Bool { focus == .diff }

    /// The one insert-mode fact a view may ask for: the key chain sees a press
    /// before the text view does, so a view that answers `.handled` eats the typing (ADR-010).
    public var isEditing: Bool { focus == .insert }

    /// Whether the review has deliberately given the keyboard to a text surface of its own — the
    /// insert session, the comment composer, or the verdict card's box. The one property
    /// `takeKeyboard()` and `.focusable` both read, so the re-claim cannot yank the keyboard out
    /// of a draft.
    public var hasHandedOverKeyboard: Bool {
        isEditing || fileTree.isSearching || diff.comments?.hasDraft == true || submit?.isWritingComment == true
    }

    public var fileHeader: FileHeaderContent? {
        // The confirmation is keyed to the path it was copied from, so a live update that moves
        // the selection out from under it simply stops showing it.
        diff.selectedFile.map { file in
            FileHeaderContent(
                file: file,
                isFocused: isDiffFocused,
                isPathCopied: copiedPath == file.path,
                commentCount: fileTree.commentCounts[file.id]?.count ?? 0,
                hasDraft: fileTree.commentCounts[file.id]?.hasDraft ?? false,
                commentsResolved: fileTree.commentCounts[file.id]?.isResolved ?? false
            )
        }
    }

    /// The offer under the jump bar, absent unless the file being read carries an extension no
    /// lexer claims and that extension has not been answered for yet. A file with no text diff
    /// carries no colour to miss, so it asks for nothing.
    public var languageRequest: LanguageRequestContent? {
        // Never over another layer: two surfaces claiming the screen at once is what ended the
        // process in #157, and the offer is the one here that can wait.
        guard focus != .insert, submit == nil, !isHelpVisible, !isInfoVisible, welcomeTourStep == nil,
              tourStep == nil,
              let file = diff.selectedFile, !file.hunks.isEmpty,
              let fileExtension = SourceLanguage.unlexedExtension(of: file.path),
              !askedExtensions.contains(fileExtension) else { return nil }
        return LanguageRequestContent(fileExtension: fileExtension)
    }

    /// Absent while there is nothing to review.
    public var contextSteps: DiffContextSteps? {
        hasNothingToReview ? nil : DiffContextSteps(context: context)
    }

    /// The title band's `x/y`, resolved here rather than in `FileTreeFeature` because the guard needs
    /// `hasNothingToReview` — files *and* whether an insert session survives them — which only
    /// the parent can see: a `0/0` beside an empty tree would be a progress bar for a review that
    /// does not exist, but an orphaned session still reviewing nothing is not that review's end.
    public var progress: ReviewProgressContent? {
        guard !hasNothingToReview else { return nil }
        return ReviewProgressContent(viewed: fileTree.viewedFileCount, total: files.count)
    }

    /// A failure with nothing behind it yet, shown *instead of* content (ADR-006).
    public var initialFailure: String? { hasLoaded ? nil : loadFailure }

    /// A failed re-read *beside* content that is still on screen (ADR-006).
    public var updateFailure: String? { hasLoaded ? loadFailure : nil }

    /// What the answer on screen has to admit about itself — a withheld remainder, a baseline that
    /// is gone. `nil` for a working tree, which is read whole every time.
    public var noticeBanner: NoticeContent? { notice.map(NoticeContent.init) }

    /// Whether the card is really up — asked for *and* answered. The keyboard layer turns on this
    /// rather than on the ask alone: a card with nothing in it would silence every key behind
    /// nothing to read (ADR-008).
    public var isInfoVisible: Bool { isInfoOpen && pullRequest != nil }

    /// Whether a motion may reach the panes at all. A press is answered first by whichever layer
    /// or text surface owns the keyboard — the verdict card, the `?` overlay, the pull request's
    /// card, the comment layer, the editor — and only what none of them claimed reaches a pane
    /// (ADR-008, ADR-010). An effect that falls on its own has no such dispatch above it,
    /// so it asks here instead.
    var acceptsPaneMotion: Bool {
        focus != .insert && submit == nil && !isHelpVisible && !isInfoVisible && diff.comments == nil
    }

    /// The card itself, or `nil` while it is not up.
    public var pullRequestInfo: PullRequestInfoContent? {
        guard isInfoVisible, let pullRequest, case let .pullRequest(locator) = review else { return nil }
        return PullRequestInfoContent(
            address: locator.label,
            facts: pullRequest,
            scrollSteps: infoScrollSteps
        )
    }

    /// Which state the toolbar's badge stands in, and `nil` where there is no badge at all: a
    /// working tree has no pull request to describe, and a review whose first read has not landed
    /// has nothing to show yet — the badge appears with the facts rather than a moment before
    /// them, because an affordance that would refuse the press is not one (ADR-005, ADR-008).
    public var pullRequestBadge: PullRequestFacts.State? { pullRequest?.state }

    /// What the toolbar's decision glyph shows, and `nil` where there is nothing to show it about: a
    /// working tree has no verdict, and a pull request whose first read failed has nothing yet. Unlike
    /// the badge beside it, this one appears *before* the facts do — it is a statement, not an
    /// affordance that could refuse a press (ADR-005, ADR-008).
    public var reviewDecisionBadge: ReviewDecisionContent? {
        guard isPullRequest else { return nil }
        if isAskingForFacts { return .asking }
        guard let pullRequest else { return nil }
        guard let signals = pullRequest.signals else { return .unread }
        return .decided(signals.reviewDecision)
    }
}
