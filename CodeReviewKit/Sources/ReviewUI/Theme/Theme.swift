import Models
import SourceLexing
import SwiftUI

/// Every colour and font the app draws with, read through `@Environment(\.theme)`: the
/// palettes, the fonts, the metrics and this initialiser are all `fileprivate`, so no
/// component can name an appearance and be wrong in the other one.
struct Theme: Equatable, Sendable {
    let colors: Colors
    let fonts: Fonts
    let metrics: Metrics

    fileprivate init(colors: Colors, fonts: Fonts = .standard(), metrics: Metrics = .standard) {
        self.colors = colors
        self.fonts = fonts
        self.metrics = metrics
    }

    /// The only way in: a caller passes the colour scheme it is rendering in and cannot
    /// name an appearance itself. `ResolvedPaneTheme` is the only other caller of this overload.
    static func resolved(for scheme: ColorScheme, textSize: ReviewTextSize = .standard) -> Theme {
        guard textSize != .standard else {
            return scheme == .dark ? .dark : .light
        }
        return Theme(colors: scheme == .dark ? .dark : .light, fonts: .standard(textSize))
    }

    fileprivate static let light = Theme(colors: .light)
    fileprivate static let dark = Theme(colors: .dark)
}

extension Theme {
    /// GitHub's "Files changed" palette, resolved by hand rather than through dynamic
    /// `NSColor`s so a snapshot test gets the same pixels every run.
    struct Colors: Equatable, Sendable {
        let addedLineBackground: Color
        let addedGutterBackground: Color
        /// GitHub's word-diff fills, behind the characters that differ from the counterpart line.
        /// Their own entries rather than the gutter's: the gutter tint is a step
        /// the eye reads at the edge of the row, and inside the code it is too quiet to find a
        /// changed space by.
        let addedEmphasisBackground: Color
        let removedLineBackground: Color
        let removedGutterBackground: Color
        let removedEmphasisBackground: Color
        /// git's own banner, on a neutral fill rather than GitHub's blue one: the window's
        /// emphasis colour is the accent now, and a second blue beside it would compete with the
        /// cursor for what "here" means (ADR-003).
        let hunkHeaderBackground: Color
        let hunkHeaderForeground: Color
        let gutterForeground: Color
        let codeForeground: Color
        let paneBackground: Color
        let sidebarBackground: Color
        /// A keycap chip, a comment chip, and the border of the help card — whose own fill is the
        /// pane's, so the edge is all that separates it from the columns the backdrop has dimmed.
        let keycapBackground: Color
        /// Dims the panes while the shortcuts overlay is up, and swallows the clicks that
        /// would otherwise reach the controls underneath it.
        let overlayBackdrop: Color
        let secondaryForeground: Color
        /// The cursor bar, and everything else the review draws as *live*. The system accent
        /// rather than a hand-resolved blue: this is the window's own emphasis colour, and a
        /// reviewer who set theirs to graphite means it (ADR-003).
        let focus: Color
        /// The selected row with and without focus: lazygit keeps the unfocused pane's
        /// selection visible, dimmed, so the reviewer sees where they will land.
        let selectionBackground: Color
        let inactiveSelectionBackground: Color
        let addedStatus: Color
        let modifiedStatus: Color
        let deletedStatus: Color
        let movedStatus: Color
        /// The checked box and the progress bar. Green reads as done, which is why it is the same
        /// value as `addedStatus` under a second name rather than a shared one: what the colour
        /// means here is "reviewed", and the *shape* of the glyph is what carries the state
        /// (accessibility constraint) — the colour only makes it findable while scanning.
        let viewedIndicator: Color
        /// A file whose review is under way — some hunks marked, not all. Orange reads as
        /// in-progress against the green of done; the *shape* (a hollow checked box against the
        /// filled one) is what carries the state.
        let partialIndicator: Color
        /// A remark of the reviewer's own that nobody else can see yet. The same hue as
        /// `partialIndicator`, and for the same reason: it is not finished.
        let commentDraftMarker: Color
        /// The chips a comment carries, each a quiet fill behind a word rather than a colour the
        /// word itself is in (the glyph carries the state, the tint finds it).
        let draftChipBackground: Color
        let resolvedChipBackground: Color
        let outdatedChipBackground: Color
        /// GitHub's own four pull-request state colours, so a row means here what it means on the
        /// page it came from: a draft is quiet, an open one is live, a merged one is done and a
        /// closed one is not. The *glyph* carries the state; the colour finds it.
        let pullRequestDraft: Color
        let pullRequestOpen: Color
        let pullRequestMerged: Color
        let pullRequestClosed: Color
        /// A chooser row's bar for a local repository, which has no pull-request state to show.
        let local: Color
        /// A label's colour is chosen on github.com; each appearance has a band inside which it
        /// stays readable here.
        let labelBrightness: ClosedRange<Double>
        /// Primer's own syntax colours, so the pane keeps GitHub as its visual reference
        /// (ADR-003) on the very tints GitHub proved them against. Nothing green: a green
        /// token on an added line's green fill is the one combination this palette cannot have.
        let syntaxKeyword: Color
        let syntaxString: Color
        let syntaxComment: Color
        let syntaxNumber: Color
        let syntaxType: Color
        let syntaxCall: Color
        let syntaxPreprocessing: Color

        func status(for change: FileChange) -> Color {
            switch change {
            case .added: addedStatus
            case .modified: modifiedStatus
            case .deleted: deletedStatus
            case .renamed, .copied: movedStatus
            }
        }

        /// The glyph leading a verdict row. Its own entry rather than the diff's status colours:
        /// the row is not a change, and reusing them would tie the two meanings together.
        func verdict(for verdict: ReviewVerdict) -> Color {
            switch verdict {
            case .approve: addedStatus
            case .requestChanges: modifiedStatus
            case .comment: secondaryForeground
            }
        }

        /// Which of the four a pull request is in — the chooser's bar and the card's state row
        /// alike (the state says which state, the theme says what that looks like).
        func state(for state: PullRequestFacts.State) -> Color {
            switch state {
            case .draft: pullRequestDraft
            case .open: pullRequestOpen
            case .merged: pullRequestMerged
            case .closed: pullRequestClosed
            }
        }

        /// A chooser row's leading bar; one the host said nothing about stays clear.
        func bar(for bar: ChooserBar) -> Color {
            switch bar {
            case let .state(state): return self.state(for: state)
            case .local: return local
            case .unknown: return .clear
            }
        }

        /// The card's fact rows, in the two colours the state row already uses: green is the answer
        /// that would let the pull request land, red the one that would not, and quiet is neither.
        func decision(for decision: PullRequestFacts.ReviewDecision) -> Color {
            switch decision {
            case .approved: pullRequestOpen
            case .changesRequested: pullRequestClosed
            case .reviewRequired, .none: secondaryForeground
            }
        }

        /// A chooser row's human review: green lets the pull request land, red holds it, and a
        /// comment is an answer owed.
        func review(for verdict: HumanReview.Verdict?) -> Color {
            switch verdict {
            case .approved: return pullRequestOpen
            case .changesRequested: return pullRequestClosed
            case .commented: return focus
            case nil: return secondaryForeground
            }
        }

        func checks(for checks: PullRequestFacts.Checks) -> Color {
            switch checks {
            case .passing: pullRequestOpen
            case .failing: pullRequestClosed

            // In progress, exactly as a part-marked file is — and the same colour says so.
            case .pending: partialIndicator
            case .none: secondaryForeground
            }
        }

        func mergeState(for state: PullRequestFacts.MergeState) -> Color {
            switch state {
            case .clean: pullRequestOpen
            case .dirty: pullRequestClosed
            case .blocked, .behind, .unstable: partialIndicator
            case .draft, .unknown: secondaryForeground
            }
        }

        /// Whether the merge would conflict, which the host answers with `nil` while it is still
        /// working it out — quiet rather than green, because "not known" is not "no".
        func conflicts(_ hasConflicts: Bool?) -> Color {
            switch hasConflicts {
            case true: pullRequestClosed
            case false: pullRequestOpen
            case nil: secondaryForeground
            }
        }

        /// A label in the colour its repository gave it, pulled into the band this appearance can
        /// read; the quiet foreground where the host's digits were not a colour at all.
        func label(hex: String) -> Color {
            guard let color = HexColor(hex)?.clampingBrightness(into: labelBrightness) else {
                return secondaryForeground
            }
            return Color(red: color.red, green: color.green, blue: color.blue)
        }

        /// The tint under the selected row, kept visible and dimmed in the pane without the
        /// keyboard. Every mapping below is here rather than in a view for the reason in
        /// the state says which state a row is in, the theme says what that looks like.
        func selection(for state: SelectionState) -> Color {
            switch state {
            case .unselected: .clear
            case .active: selectionBackground
            case .inactive: inactiveSelectionBackground
            }
        }

        /// Which fill a comment's chip is drawn on (the state says which chip, the theme says what it looks like);
        /// Claude Code's origin chips sit a notch above the selection tint.
        func chipBackground(for chip: CommentContent.Chip) -> Color {
            switch chip {
            case .draft: draftChipBackground
            case .resolved: resolvedChipBackground
            case .outdated: outdatedChipBackground
            case .proposal, .hint: focus.opacity(0.24)
            case .highPriority, .lowPriority: keycapBackground
            }
        }

        /// A chip's own word, in the colour its fill was chosen for — the draft's is the one that
        /// carries its own convention, and the settled ones and the priorities stay quiet.
        func chipForeground(for chip: CommentContent.Chip) -> Color {
            switch chip {
            case .draft: commentDraftMarker
            case .resolved, .outdated, .highPriority, .lowPriority: secondaryForeground
            case .proposal, .hint: focus
            }
        }

        /// A comment's own words. An unsent draft reads as unfinished, exactly as its chip does.
        func commentBody(for chip: CommentContent.Chip?) -> Color {
            chip == .draft ? secondaryForeground : codeForeground
        }

        /// A commented line's marker: the reviewer's own unpublished remark reads as unfinished.
        func commentMarker(hasDraft: Bool) -> Color {
            hasDraft ? commentDraftMarker : secondaryForeground
        }

        /// A context button that is on, drawn as `focus` like everything else the review shows
        /// as live.
        func contextControl(isActive: Bool) -> Color {
            isActive ? focus : secondaryForeground
        }

        /// A hunk banner keeps its own tint until it is the row under the cursor (ADR-003).
        func hunkHeader(for state: SelectionState) -> Color {
            switch state {
            case .unselected: hunkHeaderBackground
            case .active: selectionBackground
            case .inactive: inactiveSelectionBackground
            }
        }

        /// `.clear` off the selection: every row reserves the bar's width, so text can never shift
        /// sideways as the cursor moves.
        func cursor(for state: SelectionState) -> Color {
            switch state {
            case .unselected: .clear
            case .active: focus
            case .inactive: focus.opacity(0.4)
            }
        }

        func lineBackground(for kind: DiffLine.Kind) -> Color {
            switch kind {
            case .addition: addedLineBackground
            case .removal: removedLineBackground
            case .context, .noNewline: .clear
            }
        }

        func gutterBackground(for kind: DiffLine.Kind) -> Color {
            switch kind {
            case .addition: addedGutterBackground
            case .removal: removedGutterBackground
            case .context, .noNewline: .clear
            }
        }

        func lineForeground(for kind: DiffLine.Kind) -> Color {
            switch kind {
            case .noNewline: secondaryForeground
            case .addition, .removal, .context: codeForeground
            }
        }

        /// The fill behind the parts of a changed line that actually differ — the
        /// line's own tint one step stronger, so the emphasis reads as a refinement of the change
        /// rather than as a state of its own. `nil` where there is no change to refine.
        func emphasisBackground(for kind: DiffLine.Kind) -> Color? {
            switch kind {
            case .addition: addedEmphasisBackground
            case .removal: removedEmphasisBackground
            case .context, .noNewline: nil
            }
        }

        /// Token colours replace `codeForeground` on all three line kinds. The change signal is
        /// carried entirely by the tinted line and gutter backgrounds and by the `+`/`-` marker,
        /// none of which this touches — so nothing here can make status colour-only.
        /// A leading-dot member shares the number's colour because it is a value being named.
        func token(for kind: TokenKind) -> Color {
            switch kind {
            case .keyword: syntaxKeyword
            case .string: syntaxString
            case .comment: syntaxComment
            case .number, .dotAccess: syntaxNumber
            case .type: syntaxType
            case .call: syntaxCall
            case .preprocessing: syntaxPreprocessing
            }
        }

        /// A line's text with its runs coloured and its differing stretches filled, assembled here
        /// because a run is a semantic and a colour is the theme's to pick — the view
        /// places the result and no more. Text no run covers keeps the line's own foreground, so a
        /// file with no runs at all comes out exactly as it did before there was a tokenizer.
        ///
        /// This is where the two range sets over the same characters are resolved: the lexer owns
        /// the **foreground**, the intra-line diff owns the **background**, so neither can overrule
        /// the other and a changed keyword stays red on its fill.
        func attributedCode(
            _ text: String,
            runs: [TokenRun],
            emphasis: [Range<Int>] = [],
            on kind: DiffLine.Kind
        ) -> AttributedString {
            let plain = lineForeground(for: kind)
            let fill = emphasis.isEmpty ? nil : emphasisBackground(for: kind)
            guard !runs.isEmpty || fill != nil else { return Self.piece(of: text, in: plain) }
            var result = AttributedString()
            var pending = ""
            var pendingColor = plain
            var pendingFill: Color?
            var offset = 0
            var nextRun = runs.startIndex
            var nextSpan = emphasis.startIndex
            // Walked character by character rather than sliced by offset: a range that overlaps its
            // neighbour, runs off the end, or lands inside a grapheme then costs a colour and
            // never a character of the reviewer's line.
            for character in text {
                while nextRun < runs.endIndex, runs[nextRun].range.upperBound <= offset {
                    nextRun += 1
                }
                while nextSpan < emphasis.endIndex, emphasis[nextSpan].upperBound <= offset {
                    nextSpan += 1
                }
                let covering = nextRun < runs.endIndex && runs[nextRun].range.lowerBound <= offset
                let color = covering ? token(for: runs[nextRun].kind) : plain
                let differs = nextSpan < emphasis.endIndex && emphasis[nextSpan].lowerBound <= offset
                let background = differs ? fill : nil
                if color != pendingColor || background != pendingFill {
                    result += Self.piece(of: pending, in: pendingColor, over: pendingFill)
                    pending = ""
                    pendingColor = color
                    pendingFill = background
                }
                pending.append(character)
                offset += character.utf16.count
            }
            result += Self.piece(of: pending, in: pendingColor, over: pendingFill)
            return result
        }

        private static func piece(of text: String, in color: Color, over fill: Color? = nil) -> AttributedString {
            var piece = AttributedString(text)
            piece.foregroundColor = color
            piece.backgroundColor = fill
            return piece
        }

        /// Either title band's text — the file list's label and the diff's path — in the pane with
        /// and without the keyboard (ADR-003).
        func title(isFocused: Bool) -> Color {
            isFocused ? codeForeground : secondaryForeground
        }

        /// git's heading beside the `@@` banner, one step back from the banner's own text.
        var hunkHeading: Color {
            hunkHeaderForeground.opacity(0.8)
        }

        fileprivate static let light = Colors(
            addedLineBackground: Color(hex: 0xDAFB_E1),
            addedGutterBackground: Color(hex: 0xCCFF_D8),
            addedEmphasisBackground: Color(hex: 0xACEE_BB),
            removedLineBackground: Color(hex: 0xFFEB_E9),
            removedGutterBackground: Color(hex: 0xFFD7_D5),
            removedEmphasisBackground: Color(hex: 0xFFCE_CB),
            hunkHeaderBackground: Color(hex: 0xEFF2_F5),
            hunkHeaderForeground: Color(hex: 0x5760_6A),
            gutterForeground: Color(hex: 0x8C95_9F),
            codeForeground: Color(hex: 0x1F23_28),
            paneBackground: Color(hex: 0xFFFF_FF),
            sidebarBackground: Color(hex: 0xF6F8_FA),
            keycapBackground: Color(hex: 0xE6EA_EF),
            overlayBackdrop: Color(hex: 0x1F23_28, opacity: 0.35),
            secondaryForeground: Color(hex: 0x5760_6A),
            focus: .accentColor,
            selectionBackground: .accentColor.opacity(0.18),
            inactiveSelectionBackground: .accentColor.opacity(0.08),
            addedStatus: Color(hex: 0x1A7F_37),
            modifiedStatus: Color(hex: 0x9A67_00),
            deletedStatus: Color(hex: 0xCF22_2E),
            movedStatus: Color(hex: 0x8250_DF),
            viewedIndicator: Color(hex: 0x1A7F_37),
            partialIndicator: Color(hex: 0xBC4C_00),
            commentDraftMarker: Color(hex: 0xBC4C_00),
            draftChipBackground: Color(hex: 0xFFF1_E5),
            resolvedChipBackground: Color(hex: 0xDAFB_E1),
            outdatedChipBackground: Color(hex: 0xEAEE_F2),
            pullRequestDraft: Color(hex: 0x6E77_81),
            pullRequestOpen: Color(hex: 0x1A7F_37),
            pullRequestMerged: Color(hex: 0x8250_DF),
            pullRequestClosed: Color(hex: 0xCF22_2E),
            local: Color(hex: 0x8CC8_FF),
            labelBrightness: 0.20...0.62,
            syntaxKeyword: Color(hex: 0xCF22_2E),
            syntaxString: Color(hex: 0x0A30_69),
            syntaxComment: Color(hex: 0x6E77_81),
            syntaxNumber: Color(hex: 0x0550_AE),
            syntaxType: Color(hex: 0x9538_00),
            syntaxCall: Color(hex: 0x8250_DF),
            syntaxPreprocessing: Color(hex: 0x1B7C_83)
        )

        fileprivate static let dark = Colors(
            addedLineBackground: Color(hex: 0x1426_1D),
            addedGutterBackground: Color(hex: 0x1B47_21),
            addedEmphasisBackground: Color(hex: 0x1F44_28),
            removedLineBackground: Color(hex: 0x2618_1C),
            removedGutterBackground: Color(hex: 0x5424_26),
            removedEmphasisBackground: Color(hex: 0x5525_27),
            hunkHeaderBackground: Color(hex: 0x2126_2D),
            hunkHeaderForeground: Color(hex: 0x9198_A1),
            gutterForeground: Color(hex: 0x6E76_81),
            codeForeground: Color(hex: 0xE6ED_F3),
            paneBackground: Color(hex: 0x0D11_17),
            sidebarBackground: Color(hex: 0x1017_1D),
            keycapBackground: Color(hex: 0x2A31_39),
            overlayBackdrop: Color(hex: 0x0104_09, opacity: 0.6),
            secondaryForeground: Color(hex: 0x9198_A1),
            focus: .accentColor,
            selectionBackground: .accentColor.opacity(0.28),
            inactiveSelectionBackground: .accentColor.opacity(0.14),
            addedStatus: Color(hex: 0x3FB9_50),
            modifiedStatus: Color(hex: 0xD299_22),
            deletedStatus: Color(hex: 0xF851_49),
            movedStatus: Color(hex: 0xA371_F7),
            viewedIndicator: Color(hex: 0x3FB9_50),
            partialIndicator: Color(hex: 0xE09B_3E),
            commentDraftMarker: Color(hex: 0xE09B_3E),
            draftChipBackground: Color(hex: 0x3A2A_16),
            resolvedChipBackground: Color(hex: 0x1B47_21),
            outdatedChipBackground: Color(hex: 0x272C_33),
            pullRequestDraft: Color(hex: 0x8B94_9E),
            pullRequestOpen: Color(hex: 0x3FB9_50),
            pullRequestMerged: Color(hex: 0xA371_F7),
            pullRequestClosed: Color(hex: 0xF851_49),
            local: Color(hex: 0x7FB8_E6),
            labelBrightness: 0.55...0.95,
            syntaxKeyword: Color(hex: 0xFF7B_72),
            syntaxString: Color(hex: 0xA5D6_FF),
            syntaxComment: Color(hex: 0x8B94_9E),
            syntaxNumber: Color(hex: 0x79C0_FF),
            syntaxType: Color(hex: 0xFFA6_57),
            syntaxCall: Color(hex: 0xD2A8_FF),
            syntaxPreprocessing: Color(hex: 0x56D4_DD)
        )
    }
}

extension Theme {
    /// Named by role, so sizes and weights cannot drift apart between components.
    struct Fonts: Equatable, Sendable {
        let code: Font
        let codeEmphasized: Font
        let label: Font
        /// The focused pane's title. Same size as `label`, which carries the unfocused one:
        /// a title that changed size would make the band jump as focus moves.
        let paneTitle: Font
        let caption: Font
        /// A keycap glyph. Monospaced so `j` and `↩` occupy the same slot, and the same text
        /// style as `caption` so a cap and the label beside it share a line box.
        let keycap: Font
        /// Monospaced digits so the review-progress fraction cannot change width as it climbs,
        /// which would resize the title band it sits in (*Marks and progress*).
        let progress: Font
        let title: Font
        let message: Font
        let banner: Font
        let bannerEmphasized: Font
        let icon: Font
        let largeIcon: Font

        /// A pane's own label, emphasised in the pane that has the keyboard. By weight at an
        /// unchanged size, so the band cannot resize as focus moves.
        func title(isFocused: Bool) -> Font {
            isFocused ? paneTitle : label
        }

        /// Text styles rather than fixed sizes, so the review surface follows the system's
        /// type settings instead of pinning itself to the default ones. Every role shifts one
        /// step together at Settings ▸ Appearance ▸ Text size, along its own table.
        fileprivate static func standard(_ textSize: ReviewTextSize = .standard) -> Fonts {
            Fonts(
                code: Font.system(textSize.calloutStyle).monospaced(),
                codeEmphasized: Font.system(textSize.calloutStyle).monospaced().weight(.semibold),
                label: Font.system(textSize.calloutStyle),
                paneTitle: Font.system(textSize.calloutStyle).weight(.semibold),
                caption: Font.system(textSize.captionStyle),
                keycap: Font.system(textSize.captionStyle).monospaced(),
                progress: Font.system(textSize.captionStyle).monospacedDigit(),
                title: textSize.titleFont,
                message: Font.system(textSize.messageStyle),
                banner: Font.system(textSize.bannerStyle),
                bannerEmphasized: Font.system(textSize.bannerStyle).weight(.semibold),
                icon: .title,
                largeIcon: .largeTitle
            )
        }
    }
}

fileprivate extension ReviewTextSize {
    /// `code`, `codeEmphasized`, `label`, `paneTitle` — today `.callout`-based.
    var calloutStyle: Font.TextStyle {
        switch self {
        case .small: .subheadline
        case .standard: .callout
        case .large: .body
        case .larger: .title3
        }
    }

    /// `caption`, `keycap`, `progress` — today `.caption`-based. `.caption` has no smaller macOS
    /// style (caption, caption2 and footnote are all 10 pt), so Small shares Default's style.
    var captionStyle: Font.TextStyle {
        switch self {
        case .small, .standard: .caption
        case .large: .subheadline
        case .larger: .callout
        }
    }

    /// `banner`, `bannerEmphasized` — today `.subheadline`-based.
    var bannerStyle: Font.TextStyle {
        switch self {
        case .small: .footnote
        case .standard: .subheadline
        case .large: .callout
        case .larger: .body
        }
    }

    /// `message` — today `.body`-based.
    var messageStyle: Font.TextStyle {
        switch self {
        case .small: .callout
        case .standard: .body
        case .large: .title3
        case .larger: .title2
        }
    }

    /// `title` — today `.headline`, semibold at every step. `.headline` already carries that
    /// weight, so Default keeps the literal rather than doubling the weight up.
    var titleFont: Font {
        switch self {
        case .small: .system(.subheadline).weight(.semibold)
        case .standard: .headline
        case .large: .system(.title3).weight(.semibold)
        case .larger: .system(.title2).weight(.semibold)
        }
    }
}

extension Theme {
    /// Only what two components have to agree on; padding a single view owns stays there.
    struct Metrics: Equatable, Sendable {
        /// Shared by both panes so the gutters line up.
        let lineNumberWidth: CGFloat
        let lineNumberPadding: CGFloat
        let markerWidth: CGFloat
        let sidebarWidth: CGFloat
        let indentPerLevel: CGFloat
        /// Reserved by every row so the cursor cannot shift text.
        let cursorWidth: CGFloat
        /// What separates the cursor bar from whatever stands beside it.
        let cursorGap: CGFloat
        /// Shared by the tree's two row kinds so a folder and the files under it are one ladder.
        /// The floor a sidebar row is laid out to; a row needing two lines grows past it.
        let sidebarRowHeight: CGFloat
        /// A selected row's rounded fill, and the shape its cursor bar is clipped to — the tree
        /// and the submit overlay are the two places that draw a row that way.
        let selectionCornerRadius: CGFloat
        /// How far a viewed hunk's lines and a viewed file's row fade back. Shared because the
        /// two have to agree: a tree row and the diff rows it stands for read as one state.
        let viewedDimming: Double
        /// The square a toolbar glyph occupies. Shared by the state badge and the decision beside it,
        /// so the item's height cannot change with its content.
        let toolbarGlyph: CGFloat

        var gutterWidth: CGFloat { 2 * (lineNumberWidth + lineNumberPadding) }

        /// Opaque until the reviewer has judged it (the view asks rather than deciding).
        func dimming(isViewed: Bool) -> Double {
            isViewed ? viewedDimming : 1
        }

        // swiftlint:disable:next todo
        // TODO: check on screen whether these can all be multiples of 4
        fileprivate static let standard = Metrics(
            lineNumberWidth: 38,
            lineNumberPadding: 6,
            markerWidth: 12,
            sidebarWidth: 260,
            indentPerLevel: 13,
            cursorWidth: 3,
            cursorGap: 3,
            sidebarRowHeight: 22,
            selectionCornerRadius: 6,
            viewedDimming: 0.5,
            toolbarGlyph: 21
        )
    }
}

extension EnvironmentValues {
    /// Written once, at the root of a hierarchy — `AppView` for the app, `PreviewCatalog`
    /// and `ThemedPreview` for what renders without it.
    @Entry var theme = Theme.light
    /// Settings ▸ Appearance ▸ Text size, read only by `ResolvedPaneTheme` — the file
    /// list and the diff pane are the only readers of the theme it resolves.
    @Entry var reviewTextSize = ReviewTextSize.standard
}

private extension Color {
    /// Hex, like the Primer tokens are published, so the two stay diffable. `opacity` is here
    /// rather than at a call site because the backdrop needs alpha and the palettes are the
    /// only place allowed to name a colour at all.
    init(hex: UInt32, opacity: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: opacity
        )
    }
}
