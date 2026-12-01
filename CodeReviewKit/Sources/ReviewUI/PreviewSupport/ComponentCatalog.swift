#if DEBUG
import SwiftUI

/// The component previews and the component snapshot suite render from here, for the reason
/// `PreviewCatalog` exists one level up: one factory, so a preview and its reference image
/// cannot drift apart. The composition itself stays beside each component — this only names
/// it, the appearance it is rendered in, and the canvas it needs.
public enum ComponentCatalog {
    public static let all: [ComponentCase] = ComponentCase.Component.allCases.flatMap { component in
        PreviewCase.Appearance.allCases.map { ComponentCase(component, $0) }
    }

    @MainActor
    public static func view(for testCase: ComponentCase) -> AnyView {
        AnyView(
            ThemedPreview(testCase.appearance.colorScheme) { _ in
                switch testCase.component {
                case .cursorBar: CursorBarStates()
                case .jumpBar: JumpBarStates()
                case .fileRow: FileRowStates()
                case .hunkHeader: HunkHeaderStates()
                case .hunkBody: HunkBodyStates()
                case .editorCard: EditorCardStates()
                case .hunkEditor: HunkEditorStates()
                case .commentChip: CommentCountStates()
                case .commentThreadCard: CommentThreadCardStates()
                case .submitCard: SubmitCardStates()
                case .commentComposer: CommentComposerStates()
                case .pullRequestBadge: PullRequestBadgeStates()
                case .reviewDecisionBadge: ReviewDecisionBadgeStates()
                case .pullRequestLabels: PullRequestLabelStates()
                case .reviewProgress: ReviewProgressStates()
                case .viewedCheckbox: ViewedCheckboxStates()
                case .hintBar: HintBarContexts()
                case .noticeBanner: NoticeBannerWordings()
                case .tokenPrompt: TokenPromptStates()
                case .openPullRequestPrompt: OpenPullRequestStates()
                case .pullRequestSuggestion: PullRequestSuggestionStates()
                case .repositoryRootPrompt: RepositoryRootPromptStates()
                case .terminalCommand: TerminalCommandStates()
                case .settingsPane: SettingsPaneStates()
                case .tourWelcomeCard: TourWelcomeCardStates()
                case .languageRequestBanner: LanguageRequestBannerStates()
                case .recentReviews: RecentReviewsStates()
                case .reviewRequests: ReviewRequestStates()
                case .reviewRequestsAsking: ReviewRequestsAsking()
                case .emptyGroup: ChooserEmptyGroup()
                case .ownPullRequests: OwnPullRequestStates()
                }
            }
        )
    }
}

public struct ComponentCase: Identifiable, Hashable, Sendable, CustomStringConvertible {
    public enum Component: String, Hashable, Sendable, CaseIterable {
        case cursorBar
        /// The diff column's own band: the change's letter, the folders leading to the file and
        /// its name, in the states a live window can put it in (ADR-003).
        case jumpBar
        case fileRow
        case hunkHeader
        /// One hunk's body as one text: every line kind, a veiled pair, an intra-line pair, a
        /// commented line and a drafted one, the line cursor.
        case hunkBody
        /// The card over the review holding the whole file: a hunk-anchored session, a
        /// file-anchored one, and a refused commit (ADR-010).
        case editorCard
        case hunkEditor
        /// The chip a commented line, a hunk banner, a tree row and the jump bar all carry.
        case commentChip
        /// The comment popover's list, in the states it has — the comment on its way, both shapes of refused one and
        /// Claude Code's notes included. The system's popover chrome is not this app's pixels, so they are pinned here.
        case commentThreadCard
        /// The composer inside it: a comment carrying the hunk's lines, a reply, a refusal, a
        /// comment past two lines — the case a field that stops growing clips — and one about the
        /// whole file, which is the third heading the card has.
        case commentComposer
        /// The verdict card's five states side by side (issue #95, #122). Visible in the catalogued
        /// screens too, but the state this reference exists for — a verdict on its way — is in
        /// none of them: a real submission answers before the next frame renders.
        case submitCard
        /// The toolbar's leading affordance, in all four states — the only place its four tints
        /// are visible side by side (ADR-006).
        case pullRequestBadge
        /// The verdict beside the badge, in all six readings — the spinner and the unread answer
        /// included, neither of which a catalogued screen can reach.
        case reviewDecisionBadge
        /// The card's label chips: three ordinary labels, a truncated name, the two clamp
        /// extremes, a malformed hex and the empty state (issue #102).
        case pullRequestLabels
        case reviewProgress
        case viewedCheckbox
        case hintBar
        case noticeBanner
        /// The one screen of the app that is not the review surface, and the only place a
        /// credential is ever typed (*Set up a GitHub token*).
        case tokenPrompt
        /// The front door to a review that is not on this machine (*Open a pull request*).
        case openPullRequestPrompt
        /// The offer made for a pull request address found on the clipboard: the address alone,
        /// and the two shapes it takes once the host has answered (*Open a pull request*).
        case pullRequestSuggestion
        /// Why a second folder panel is about to open, in both of the shapes that ask for one
        /// (issue #48 §4).
        case repositoryRootPrompt
        /// CodeReview ▸ Copy Terminal Command…'s card, plain and mid-copy-acknowledge (issue #89).
        case terminalCommand
        /// The settings window's six section bodies in one grouped form, without the sidebar
        /// (*Menu bar*).
        case settingsPane
        /// The guided tour's welcome card — the one step with no live anchor to pop over.
        case tourWelcomeCard
        /// The offer to ask for a lexer, over the shortest extension it will meet and a long one.
        case languageRequestBanner
        /// The screen the app opens on: a populated chooser and a first run.
        case recentReviews
        /// *Your Turn*'s review requests and *Recent* as cards, every bar colour and the legend —
        /// outside the `List`, the only way the strategy sees a row of this screen.
        case reviewRequests
        /// *Your Turn* while the host is still being asked: its header over a spinner.
        case reviewRequestsAsking
        /// An answered *Waiting* with nothing in it: its header over the placeholder card.
        case emptyGroup
        /// *Your Turn*, *Waiting* and *Recent* as cards: every reason, review and age wording.
        case ownPullRequests
    }

    public let component: Component
    public let appearance: PreviewCase.Appearance

    public init(_ component: Component, _ appearance: PreviewCase.Appearance = .light) {
        self.component = component
        self.appearance = appearance
    }

    /// Doubles as the reference image's file name.
    public var id: String { "\(component.rawValue)-\(appearance.rawValue)" }

    public var description: String { "\(component.rawValue) · \(appearance.rawValue)" }

    /// Each component states the canvas it needs; the demo view inside sizes itself to match.
    public var size: CGSize {
        switch component {
        case .cursorBar: CGSize(width: 240, height: 90)
        case .jumpBar: CGSize(width: 620, height: 180)
        case .fileRow: CGSize(width: 260, height: 160)

        // Eight rows now that a `heading: nil` row proves the blank banner is gone (#169), each
        // the same height as the seven that were here before.
        case .hunkHeader: CGSize(width: 620, height: 174)
        case .hunkBody: CGSize(width: 620, height: 260)

        // The card's own size plus the refused-commit banner beside the last of the three
        // states, stacked (ADR-010).
        case .editorCard: CGSize(width: 620, height: 1060)

        // Four states now that a whole-file session has one of its own (ADR-010).
        case .hunkEditor: CGSize(width: 620, height: 640)

        case .commentChip: CGSize(width: 200, height: 140)

        // The popover's own width, so a card that outgrows it clips here rather than going unnoticed
        // until a live window shows it.
        case .commentThreadCard: CGSize(width: 420, height: 1880)
        case .commentComposer: CGSize(width: 420, height: 1360)

        // The card's own 360 pt plus its padding, six states stacked — each carrying the box
        // under the verdicts, which is five lines tall in every one of them (issue #122).
        case .submitCard: CGSize(width: 460, height: 2180)
        case .pullRequestBadge: CGSize(width: 240, height: 90)

        // Six readings wide rather than the badge's four.
        case .reviewDecisionBadge: CGSize(width: 340, height: 90)
        case .pullRequestLabels: CGSize(width: 360, height: 340)
        case .reviewProgress: CGSize(width: 240, height: 110)
        case .viewedCheckbox: CGSize(width: 200, height: 90)

        // Four forms now, since the command row added a state of its own (ADR-012).
        case .tokenPrompt: CGSize(width: 480, height: 1000)
        case .openPullRequestPrompt: CGSize(width: 480, height: 600)

        // Four cards stacked: the placeholder first frame, the address alone, and the two
        // shapes a host's answer gives it.
        case .pullRequestSuggestion: CGSize(width: 480, height: 900)
        case .repositoryRootPrompt: CGSize(width: 480, height: 400)
        case .terminalCommand: CGSize(width: 660, height: 460)

        // Every settings section's body stacked in one grouped form; a grouped `Form` scrolls, so
        // this is tall enough that the reference image shows Locations complete rather than cut off.
        case .settingsPane: CGSize(width: 520, height: 2260)

        // The card's own 420 pt plus the backdrop around it.
        case .tourWelcomeCard: CGSize(width: 600, height: 420)

        // Two bands stacked at the width the diff column gives them in a window at its minimum.
        case .languageRequestBanner: CGSize(width: 720, height: 120)

        // Two chooser screens stacked, each at the window's own minimum: this is a whole screen
        // rather than a card, so a reference at card size would prove nothing about its layout.
        case .recentReviews: CGSize(width: 720, height: 840)

        // Cards rather than a screen, at the width the list gives them in a window at its minimum.
        case .reviewRequests: CGSize(width: 480, height: 520)

        // The same width, and only the spinner where the first card was.
        case .reviewRequestsAsking: CGSize(width: 480, height: 330)

        // The request cards' width, with the placeholder card between two groups of rows.
        case .emptyGroup: CGSize(width: 480, height: 470)

        // Wider than the request cards, so a row's whole detail line fits beside its review and age.
        case .ownPullRequests: CGSize(width: 760, height: 760)

        // The review's own width, so a row that outgrows the band clips here rather than going unnoticed, and as tall as
        // every `HintContext` row stacks to: a canvas one row short costs a row at each end rather than only the last.
        case .hintBar: CGSize(width: PreviewCase.size.width, height: 500)

        // The banner spans the panes for the width's reason: a sentence that does not fit
        // truncates visibly here.
        case .noticeBanner: CGSize(width: PreviewCase.size.width, height: 120)
        }
    }
}
#endif
