import ComposableArchitecture
import Foundation
import Models

/// Everything around *getting* a review on screen: the chooser, both open doors (⌘O / ⇧⌘O), the
/// root-grant flow (issue #48 §4) and the token prompt. Resolves each of those to a grant already
/// held, then delegates — `AppFeature` is the only thing that installs a review.
@Reducer
public struct LaunchFeature {
    @ObservableState
    public struct State: Equatable {
        /// The credential prompt, up only while a pull request is waiting for a token to be
        /// pasted (ADR-012).
        public var tokenPrompt: TokenPromptFeature.State?
        /// The ⇧⌘O dialog, up only while a pull request address is being typed. The way into a
        /// review that is not on this machine, and the only one: a picker would have to ask the
        /// host which pull requests exist before the reviewer has said which repository they mean.
        var openPrompt: OpenPullRequestPrompt?
        /// Why the review the app was asked for could not be opened — `--pr` naming no pull
        /// request, or a chooser row whose grant no longer resolves. Both are explicit asks, so
        /// both land on the chooser with a reason rather than vanishing. Nothing lands here
        /// silently: that was the automatic resume, and there no longer is one.
        public var launchFailure: String?
        /// The card that says a second folder is coming, up only until it is confirmed or declined
        /// (issue #48 §4). A panel that simply appeared read as a second dialog out of nowhere, so
        /// the ask is explained first and the panel follows the confirmation.
        var rootPrompt: RepositoryRootPrompt?
        /// The same ask, once it has been confirmed: the panel the shell is to run. Separate from
        /// the card rather than a flag on it, so an ask nobody has agreed to has no way of reaching
        /// the shell at all.
        public var rootPanel: RepositoryRootPrompt?
        /// CodeReview ▸ Copy Terminal Command…'s card, up until it is dismissed (*Open reviews from
        /// the terminal*). A marker rather than a flag on the action itself, matching `rootPrompt`,
        /// so `hasCardUp` reads every card the same way.
        public var terminalPrompt: TerminalCommandPrompt?
        /// The offer made for an address found on the clipboard, up until it is answered. A marker
        /// rather than a flag, matching `rootPrompt`, so `hasCardUp` reads every card the same way.
        var suggestion: PullRequestSuggestion?
        /// How many times ⌘O — the menu item, or the chooser's button, which are one act — has asked
        /// for the open panel. A count and not a flag, so two asks running together are two changes
        /// the shell can see; deciding to ask is the reducer's and running the panel is the shell's,
        /// exactly as ADR-011 divides them.
        public var repositoryPanelRequests = 0
        /// Every review the chooser offers, newest first — what the app opens on now that it no
        /// longer resumes one by itself. Shared across every window, so a repository
        /// opened in one is at the head of the list the next window shows.
        ///
        /// A file rather than `appStorage`, because this is a collection: `UserDefaults` would take
        /// it only as encoded `Data` and the reducer would be juggling JSON to read a row.
        @Shared(.recentReviews) public var recentReviews: [RecentReview] = []
        /// Whether the full store has been swept this process — set on the first sweep, wherever it
        /// happens, and never again: a repository swept once cannot go stale a second time within
        /// the same launch. Shared process-wide rather than per window, so a second
        /// window's chooser does not pay for what the first already asked.
        @Shared(.inMemory("hasSweptFullStore")) var hasSweptFullStore = false
        /// Never written down: the host's answer goes stale as soon as somebody else reviews one.
        /// Empty is every refusal there is, and empty means no group.
        var reviewRequests: HostSearch<DatedReviewRequest> = .asking
        /// The reviewer's own open pull requests, replaced by every answer: empty is every refusal,
        /// and empty means neither *Your Turn* nor *Waiting*.
        var ownPullRequests: HostSearch<DatedOwnPullRequest> = .asking
        /// What each pull-request row can say about itself, for the ones the host answered about —
        /// the colour and the title both, from the one read that earns them. Held here and nowhere
        /// else: it is what a row *looks* like, not what it is, so it earns no place in the file
        /// the chooser is written down in.
        var pullRequestFacts: [URL: PullRequestFacts] = [:]
        /// The GitHub owner of each working-tree row whose `origin` names one; a row missing here
        /// has no owner, and only *All* lists it.
        var workingTreeOwners: [GrantID: String] = [:]
        /// Whose pull requests and repositories the chooser shows — `nil` is *All*. One choice for
        /// every window, and remembered across launches.
        @Shared(.appStorage(LaunchFeature.selectedOwnerKey)) public var selectedOwner: String?
        /// Whether the chooser's token tip is up — probed directly from the token store on
        /// `chooserAppeared` rather than inferred from `reviewRequests`' own success or failure,
        /// which cannot tell "no token" apart from every other reason a search comes back empty.
        public var showsTokenTip = false
        /// Whether TipKit still has the token tip to show — `false` once it is closed or has
        /// already been shown its configured number of times.
        var tokenTipIsAvailable = true
        /// Whether TipKit still has the example tip to show. Same shape as `tokenTipIsAvailable`,
        /// kept separate because the two tips retire independently.
        var exampleRepositoryTipIsAvailable = true
        /// Guards `createExampleRepositoryTapped` against a second click landing while the first
        /// is still building the repository.
        var isCreatingExampleRepository = false
        /// What every window of this process is reviewing, so an offer is never made for a pull
        /// request one of them already has open.
        @Shared(.reviewsOnScreen) var reviewsOnScreen = ReviewsOnScreen()
        /// Which clipboard the app has already looked at, shared for the same reason.
        @Shared(.clipboardWatch) var clipboardWatch = ClipboardWatch()
        /// Settings ▸ General ▸ Watch the clipboard for pull requests. On by default: an offer
        /// nobody can find is an offer that was never made.
        @Shared(.appStorage(SettingsFeature.watchesClipboardKey)) var watchesClipboard = true
        /// The settings window's sidebar section, written here for the same reason
        /// `watchesClipboard` is: `LaunchFeature` has no settings store of its own, only this one
        /// key, read back by `SettingsFeature.State` under the same `UserDefaults` name.
        @Shared(.appStorage(SettingsFeature.selectedSectionKey)) var selectedSectionID = SettingsSection.general.rawValue

        /// What `TipGroup(.ordered)` says is next, reported by the view the way a key press is.
        /// Whether its anchor is on screen is `openRepositoryTourStep`'s to resolve.
        public var tourStep: TourStep?

        /// The row the reviewer moved to, `nil` until they do — `highlightedChooserRow` is what is on.
        /// State rather than the view's own, because `j`/`k` decide which row is next.
        public var chooserSelection: ChooserSelection?

        public init() {}

    private static func gitHubOwners(
        of grants: [GrantID],
        asking owner: @Sendable (GrantID) async -> String?
    ) async -> [GrantID: String] {
        var owners: [GrantID: String] = [:]
        for grant in grants {
            owners[grant] = await owner(grant)
        }
        return owners
    }

        /// The guided tour's first step, live only where its anchor is: the chooser's own button,
        /// with none of `LaunchOverlays`' cards over it.
        public var openRepositoryTourStep: TourStep? {
            guard tourStep == .openRepository, !hasCardUp else { return nil }
            return .openRepository
        }

        /// Whether one of `LaunchOverlays`' five cards is up — the chain's own condition, so the
        /// two cannot get out of step.
        public var hasCardUp: Bool {
            openPrompt != nil || tokenPrompt != nil || rootPrompt != nil || terminalPrompt != nil
                || suggestion != nil
        }

        /// The chooser's rows as it renders them, newest `displayLimit` only — the store keeps
        /// `storageLimit` for the sweep to reach further back than the list shows.
        public var recentContents: [RecentReviewContent] {
            // Never a placeholder: unlike the clipboard offer, a recent row has already been on
            // screen with its `repo#n`, so a row the host has not answered about yet reads by that.
            visibleRecents
                .filter { isShown(owner(of: $0)) }
                .map { $0.content(facts: $0.pullRequestURL.flatMap { pullRequestFacts[$0] }) }
        }

        /// Whether the host is still being asked for *Your Turn*'s rows: the group then holds its
        /// place with a spinner, so the rows that land do not push the list about.
        public var isAskingForYourTurn: Bool { reviewRequests == .asking || ownPullRequests == .asking }
        /// *Waiting*'s spinner, for *Your Turn*'s reason.
        public var isAskingForWaiting: Bool { ownPullRequests == .asking }

        /// The reviewer's own pull requests whose next move is theirs, then the review requests
        /// they have not answered, newest first — one group holds everything they owe.
        public var yourTurn: [ChooserGroupRow] {
            let own = shownOwnPullRequests.filter(\.isYourTurn)
                .enumerated()
                .sorted { ($0.element.yourTurnOrder + [$0.offset]).lexicographicallyPrecedes($1.element.yourTurnOrder + [$1.offset]) }
                .map(\.element.content.groupRow)
            return own + reviewRequestRows
        }

        /// The reviewer's own pull requests whose next move is someone else's, in the host's order.
        public var waiting: [ChooserGroupRow] {
            shownOwnPullRequests.filter { !$0.isYourTurn }.map(\.content.groupRow)
        }

        /// Same filter as every other row; an empty answer is no rows, not a group of its own.
        private var reviewRequestRows: [ChooserGroupRow] {
            reviewRequests.rows.filter { isShown($0.owner) }
                .map(\.content)
        }

        private var shownOwnPullRequests: [DatedOwnPullRequest] { ownPullRequests.rows.filter { isShown($0.owner) } }

        /// Where a row's pull request lives on GitHub; `nil` for a working tree.
        func gitHubPage(of selection: ChooserSelection) -> URL? {
            switch selection {
            case let .request(url), let .ownPullRequest(url):
                return url

            case let .recent(id):
                return recentReviews.first { $0.id == id }?.pullRequestURL
            }
        }

        /// Whether a row offers *Open on GitHub* — every row but a working tree's.
        public func opensOnGitHub(_ selection: ChooserSelection) -> Bool { gitHubPage(of: selection) != nil }

        /// What the owner pop-up offers besides *All*: every owner in the chooser's data, and the
        /// chosen one even before that data has arrived, so the pop-up never shows a blank.
        public var owners: [String] {
            var owners = Set(visibleRecents.compactMap(owner(of:)))
            owners.formUnion(ownPullRequests.rows.compactMap(\.owner))
            owners.formUnion(reviewRequests.rows.compactMap(\.owner))
            if let selectedOwner { owners.insert(selectedOwner) }
            return owners.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        }

        private var visibleRecents: ArraySlice<RecentReview> { recentReviews.prefix([RecentReview].displayLimit) }

        private func owner(of row: RecentReview) -> String? {
            switch row.ref {
            case let .workingTree(grant):
                return workingTreeOwners[grant]

            case let .pullRequest(locator):
                return locator.owner
            }
        }

        private func isShown(_ owner: String?) -> Bool { selectedOwner == nil || owner == selectedOwner }

        /// Every row a selection can land on, in the order the list prints them — the labels, the
        /// tip and the spinner are not among them, exactly as `selectionDisabled()` says.
        public var chooserSelections: [ChooserSelection] {
            yourTurn.map(\.selection) + waiting.map(\.selection) + recentContents.map(\.selection)
        }

        /// The highlighted row: the one the reviewer moved to while it is listed, else the top row —
        /// so a group landing above an untouched chooser takes the highlight with it.
        public var highlightedChooserRow: ChooserSelection? {
            guard let chooserSelection, chooserSelections.contains(chooserSelection) else { return chooserSelections.first }
            return chooserSelection
        }

        /// Whether the token tip is warranted *and* TipKit still has it to show.
        public var tokenTipIsUp: Bool { showsTokenTip && tokenTipIsAvailable }
        /// Whether the example tip is warranted: **Recent** is empty and TipKit still has it to
        /// show. Gone the moment a recent row exists, whether or not the tip was ever closed.
        public var exampleRepositoryTipIsUp: Bool { recentReviews.isEmpty && exampleRepositoryTipIsAvailable }
        /// Whether *Your Turn* is there at all: the token tip, the spinner while the host is asked,
        /// or an answer. A refusal is no answer, so no group — not an empty one.
        public var showsYourTurnGroup: Bool {
            tokenTipIsUp || isAskingForYourTurn || reviewRequests.isAnswered || ownPullRequests.isAnswered
        }
        /// *Waiting*, by *Your Turn*'s rule.
        public var showsWaitingGroup: Bool { isAskingForWaiting || ownPullRequests.isAnswered }
        /// Only where a row carries a bar for the legend to explain.
        public var showsLegend: Bool { !yourTurn.isEmpty || !waiting.isEmpty || !recentContents.isEmpty }

        /// What stands in for *Your Turn*'s rows once the host answered with none.
        public var yourTurnPlaceholder: ChooserPlaceholder? {
            guard showsYourTurnGroup, !isAskingForYourTurn, !tokenTipIsUp, yourTurn.isEmpty else { return nil }
            return emptyGroupPlaceholder
        }
        public var waitingPlaceholder: ChooserPlaceholder? {
            guard showsWaitingGroup, !isAskingForWaiting, waiting.isEmpty else { return nil }
            return emptyGroupPlaceholder
        }
        /// *Recent* is always there; with no row and no example tip, this line is all it holds.
        public var recentPlaceholder: ChooserPlaceholder? {
            guard recentContents.isEmpty, !exampleRepositoryTipIsUp else { return nil }
            return emptyGroupPlaceholder
        }
        private var emptyGroupPlaceholder: ChooserPlaceholder { selectedOwner.map(ChooserPlaceholder.nothingFrom) ?? .empty }

        /// Steps the selection through `chooserSelections`, stopping at either end: a chooser that
        /// wrapped round would move the eye further than the key promised.
        mutating func moveChooserSelection(by step: Int) {
            let rows = chooserSelections
            guard !rows.isEmpty else { return }
            guard let current = highlightedChooserRow, let index = rows.firstIndex(of: current) else {
                chooserSelection = step > 0 ? rows.first : rows.last
                return
            }
            let next = index + step
            guard rows.indices.contains(next) else { return }
            chooserSelection = rows[next]
        }
    }

    /// Which of the chooser's two tips reported a status change (*Offer an example repository*).
    public enum ChooserTip: Sendable {
        case token
        case exampleRepository
    }

    /// One search behind a chooser group. `.asking` until the first answer and never again: a
    /// re-ask replaces the rows rather than blanking the group while it is out.
    enum HostSearch<Row: Equatable>: Equatable {
        case asking
        case answered([Row])
        /// No token, no network, a spent rate limit or a refusal: no answer, so no group.
        case refused

        var isAnswered: Bool {
            guard case .answered = self else { return false }
            return true
        }

        var rows: [Row] {
            guard case let .answered(rows) = self else { return [] }
            return rows
        }
    }

    /// The one folder the reviewer chose, and the one the review still needs. The panel grants a
    /// subtree, so a folder chosen *inside* a repository leaves the toplevel outside the grant, and
    /// a linked worktree leaves the repository its git data lives in. Asked once, and never again
    /// for that repository (issue #48 §4).
    public struct RepositoryRootPrompt: Equatable {
        /// What the reviewer picked, so the ask can be about something they recognise — and, for a
        /// worktree, what the review opens once the second grant arrives.
        public let chosen: URL
        /// Which folder is missing and what it is: the panel's wording and what opens both turn on
        /// it, and neither is the reducer's to decide alone.
        public let needed: Needed

        /// The two shapes `WorkingTreeGrants.grant`'s walk can ask for — a local mirror of
        /// `GrantOutcome`'s two "still needed" cases, since the outcome's `.granted` and `.refused`
        /// have no place in an ask that is still open.
        public enum Needed: Equatable {
            case theRootAbove(URL)
            case theMainRepository(URL)

            var folder: URL {
                switch self {
                case let .theRootAbove(folder), let .theMainRepository(folder): folder
                }
            }
        }

        /// Where the second panel opens: the folder that was derived, or the choice itself when
        /// none could be. A walk that answers nothing is not proof there is nothing — asking is the
        /// honest degradation, guessing is not.
        public var prefill: URL { needed.folder }
    }

    /// CodeReview ▸ Copy Terminal Command…'s card. The line it copies never varies, so the only
    /// thing carried is whether the row has just acknowledged a click.
    public struct TerminalCommandPrompt: Equatable {
        public var didCopyCommand = false

        public init() {}

    private static func gitHubOwners(
        of grants: [GrantID],
        asking owner: @Sendable (GrantID) async -> String?
    ) async -> [GrantID: String] {
        var owners: [GrantID: String] = [:]
        for grant in grants {
            owners[grant] = await owner(grant)
        }
        return owners
    }
    }

    /// A pull request found on the clipboard, and what the host has said about it so far. An offer
    /// that waited for the title is one a tokenless app could never make, so the address stands alone.
    public struct PullRequestSuggestion: Equatable {
        let locator: PullRequestLocator
        var facts: PullRequestFacts?
        /// True until the host has answered either way — the card's title placeholder reads it.
        var isAwaitingFacts = true

        var content: PullRequestSuggestionContent {
            PullRequestSuggestionContent(
                address: locator.label,
                title: facts?.title,
                state: facts?.state,
                isAwaitingTitle: isAwaitingFacts
            )
        }
    }

    /// One typed pull request address, in either of the two forms a reviewer has to hand.
    public struct OpenPullRequestPrompt: Equatable {
        var input = ""

        /// What the field addresses, or `nil`. Derived here rather than in the view for
        /// one level up: whether a string is a pull request is a fact about
        /// the state, and a fact about the state is unit-testable without rendering anything.
        var parsedPullRequest: URL? {
            let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            if let url = URL(string: text), let locator = PullRequestLocator(url: url) {
                return locator.webURL
            }
            return PullRequestLocator(shorthand: text)?.webURL
        }

        var canConfirm: Bool { parsedPullRequest != nil }

        /// True once something has been typed that addresses nothing — the hint stays away while
        /// the field is still empty, because "you have typed nothing yet" is not a complaint.
        var isUnaddressed: Bool {
            parsedPullRequest == nil && !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    public enum Action {
        /// Sent by the chooser appearing rather than at launch: every window opens on it, and only
        /// the first is told about the launch.
        case chooserAppeared
        /// The chooser came in front of the reviewer: first launch, or a review left with `Esc`.
        /// Distinct from `chooserAppeared`, which also fires on ⌘R and on a window coming forward —
        /// re-anchoring the selection there would move it under the reviewer's hands.
        case chooserEntered
        case chooserKeyPressed(KeyInput)
        /// What the list writes back when it moves the selection itself — a click.
        case chooserSelectionChanged(ChooserSelection?)
        /// The owner pop-up: an owner, or `nil` for *All*.
        case ownerSelected(String?)
        /// The GitHub owner of each working-tree row that has one.
        case workingTreeOwnersResponse([GrantID: String])
        /// The once-per-process full-store sweep, for the session that never shows a chooser at all
        /// (issue #89) — `AppFeature.windowBecameKey` sends this alongside its own handling, so the
        /// once-per-process gate stays in the one reducer that owns it.
        case fullSweepRequested
        /// The review requests, or `nil` for every refusal there is.
        case reviewRequestsResponse([ReviewRequest]?)
        case ownPullRequestsResponse([OwnPullRequest]?)
        /// A row's context menu: its pull request's own page.
        case gitHubPageRequested(ChooserSelection)
        /// What the chooser's own pull-request rows can say about themselves, for the ones the
        /// host answered about. A row it did not answer for keeps the neutral look it has always
        /// had.
        case pullRequestStatesResponse([URL: PullRequestFacts])
        /// The sweep's answer: the rows it examined and found stale, found while the chooser was
        /// appearing or the process caught up once. Nobody asked for these, so unlike
        /// `forget(_:in:because:)` there is no reason to report — the row is simply not offered
        /// again.
        case staleRowsFound([RecentReview])
        /// The row says which section it belongs to; this decides what opening it means.
        case chooserRowOpened(ChooserSelection)
        /// A row of the chooser was opened. Its own action rather than `repositoryOpened`, because
        /// what a row carries is a *grant* and not a folder the panel just handed over: resuming
        /// from it neither asks for the toplevel again — that was settled when the row was made —
        /// nor takes a second grant for one it already has.
        case recentReviewOpened(RecentReview.ID)
        case repositoryOpened(URL)
        /// A folder handed over as a Launch Services document open — `open -b … <path>`, Finder's
        /// *Open With*, or a Dock drag (issue #131). `repositoryOpened` is where it lands.
        case folderOpened(URL)
        /// Whatever Launch Services hands the app — a folder, or a pull request's address from
        /// `open <url>` and the terminal alias. `pullRequestOpened` or `folderOpened` is where it lands.
        case externalOpenReceived(URL)
        /// `workingTreeGrants.grant`'s answer, for whichever ask asked — the first, or the second
        /// once a root prompt's panel came back. `chosen` is the folder that was just granted,
        /// carried through because the outcome alone does not say what to record it under.
        case repositoryGrantResponse(GrantOutcome, chosen: URL)
        /// ⌘O, from the menu or from the chooser's button. Asks the shell for the panel; nothing is
        /// opened until it comes back with a folder.
        case openRepositoryTapped
        /// The card was confirmed, so the panel it announced may run (issue #48 §4).
        case repositoryRootConfirmed
        /// The second panel came back with a folder (issue #48 §4). Its own action rather than
        /// `repositoryOpened` again, because this one is never asked about a second time: a
        /// folder that still is not enough fails the load with the reason, where another
        /// ask would be a loop.
        case repositoryRootGranted(URL)
        /// The ask was refused — at the card or at the panel behind it, which are one refusal.
        /// Nothing moves: the review it would have opened had no grant to open on.
        case repositoryRootDeclined
        /// The other way in: a pull request, from `--pr`, ⇧⌘O, a chooser row or an address from outside. Its own action
        /// rather than `repositoryOpened`: it needs a token where that needs a grant, and records the review all the same.
        case pullRequestOpened(URL)
        /// The shell resolved `--pr`'s number or bare form and the answer was a refusal —
        /// no `origin`, no open pull request for the branch, no token for the lookup.
        case pullRequestLaunchFailed(String)
        /// The ⇧⌘O dialog.
        case openPullRequestTapped
        case openInputChanged(String)
        case openConfirmed
        case openDismissed
        /// A pull request that is open refused this app's credential, so the door asks again — the
        /// gap ADR-012 recorded as a gap.
        case tokenRefused(pullRequest: URL)
        /// Reported by the view when `TipGroup.currentTip` moves on — the group's cursor is the
        /// view's to observe and the step's meaning is the reducer's.
        case tourStepChanged(TourStep?)
        /// The chooser's token tip's *Set Up a Token…*, sent before `openSettings()` so the window
        /// lands on the section that holds the token.
        case setUpTokenTapped
        /// TipKit's own answer for one of the chooser's tips, reported by the view the way
        /// `tourStepChanged` reports `TipGroup`'s cursor.
        case chooserTipStatusChanged(ChooserTip, isAvailable: Bool)
        /// **Create Example Repository**, the example tip's one action.
        case createExampleRepositoryTapped
        /// `exampleRepository.create()` threw — disk full, a missing bundle resource.
        case exampleRepositoryFailed
        case tokenPrompt(TokenPromptFeature.Action)
        /// CodeReview ▸ Copy Terminal Command… (*Open reviews from the terminal*).
        case terminalCommandRequested
        /// The alias line was clicked, so it goes onto the pasteboard.
        case terminalCommandCopied
        case terminalCommandConfirmationFaded
        case terminalCommandDismissed
        /// The app came forward, so the clipboard is worth one look (*Open a pull request*).
        case clipboardLookRequested
        /// What was on it, or nothing this app can offer to open.
        case clipboardRead(URL?)
        /// What the host says about the offered pull request, or `nil` for every refusal there is.
        case suggestionFactsResponse(PullRequestFacts?)
        case suggestionConfirmed
        case suggestionDismissed
        case delegate(Delegate)

        @CasePathable
        public enum Delegate {
            case openWorkingTree(grant: GrantID, displayPath: String)
            case openPullRequest(URL)
        }
    }

    /// What a chooser row is dated by — so a test can assert the order the list ends up in rather
    /// than the order it happened to be written in.
    @Dependency(\.date) var date
    @Dependency(\.calendar) var calendar
    @Dependency(\.webBrowser) var webBrowser
    @Dependency(\.continuousClock) var clock
    @Dependency(\.gitHubTokenStore) var gitHubTokenStore
    @Dependency(\.pasteboard) var pasteboard
    @Dependency(\.workingTreeGrants) var workingTreeGrants
    @Dependency(\.reviewRequests) var reviewRequests
    @Dependency(\.exampleRepository) var exampleRepository

    /// How long the terminal card's copy confirmation stays up — the token prompt's own duration
    /// (ADR-012), so every copy in this app reads as the same mechanism.
    private static let copyConfirmation: Duration = .seconds(1.5)

    private enum CancelID { case chooser, fullSweep, terminalCommandConfirmation, clipboard }

    /// The `UserDefaults` key the chosen owner is remembered under.
    static let selectedOwnerKey = "chooserSelectedOwner"

    public init() {}

    private static func gitHubOwners(
        of grants: [GrantID],
        asking owner: @Sendable (GrantID) async -> String?
    ) async -> [GrantID: String] {
        var owners: [GrantID: String] = [:]
        for grant in grants {
            owners[grant] = await owner(grant)
        }
        return owners
    }

    public var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case .chooserAppeared:
                // Probed directly rather than derived from the search below: nothing about a
                // search's own success or failure can tell "no token" apart from every other
                // reason it comes back with nothing (#146's `reviewRequests()` no longer distinguishes
                // them), but the store itself can be asked right now.
                let hasToken = (try? gitHubTokenStore.read()).flatMap(\.self)?.isEmpty == false
                state.showsTokenTip = !hasToken
                return .run { [rows = state.recentReviews, workingTreeGrants, reviewRequests] send in
                    let visible = rows.prefix([RecentReview].displayLimit)
                    let stale = await workingTreeGrants.sweep(visible.compactMap(\.workingTreeGrant))
                    if !stale.isEmpty {
                        await send(.staleRowsFound(visible.filter { $0.workingTreeGrant.map(stale.contains) == true }))
                    }
                    // Its own action, sent ahead of the network calls below rather than after them
                    // — a second `chooserAppeared` racing this one only ever cancels its own
                    // `CancelID.chooser`, so the once-per-process sweep this starts must not sit
                    // behind `reviewRequests` to survive that (issue #118 re-check).
                    await send(.fullSweepRequested)
                    // Beside the searches rather than ahead of them: a slow volume must not hold
                    // *Your Turn* and *Waiting* back.
                    async let owners = Self.gitHubOwners(
                        of: visible.compactMap(\.workingTreeGrant).filter { !stale.contains($0) },
                        asking: workingTreeGrants.gitHubOwner
                    )
                    async let asked = reviewRequests.reviewRequests()
                    async let own = reviewRequests.ownPullRequests()
                    let requests = await asked
                    await send(.reviewRequestsResponse(requests))
                    await send(.ownPullRequestsResponse(await own))
                    let found = await owners
                    if !found.isEmpty {
                        await send(.workingTreeOwnersResponse(found))
                    }
                    // After the rows are on screen and the dead ones are gone: this only colours
                    // what is already listed, so it must never be what a reviewer waits for.
                    // Only *Recent* is asked: the searches already answered for every other row.
                    var seen: Set<URL> = []
                    let pullRequests = rows.compactMap(\.pullRequestURL).filter { seen.insert($0).inserted }
                    if !pullRequests.isEmpty {
                        await send(.pullRequestStatesResponse(await reviewRequests.states(pullRequests)))
                    }
                }
                .cancellable(id: CancelID.chooser, cancelInFlight: true)

            case .chooserEntered:
                state.chooserSelection = nil
                return .send(.chooserAppeared)

            case let .chooserSelectionChanged(selection):
                // The list writing back the row it was handed is not the reviewer moving.
                guard let selection, selection != state.highlightedChooserRow else { return .none }
                state.chooserSelection = selection
                return .none

            case let .ownerSelected(owner):
                state.$selectedOwner.withLock { $0 = owner }
                return .none

            case let .workingTreeOwnersResponse(owners):
                state.workingTreeOwners.merge(owners) { _, latest in latest }
                return .none

            case let .chooserKeyPressed(key):
                guard let dispatch = state.dispatch(for: key) else { return .none }
                switch dispatch {
                case .motion(.next):
                    state.moveChooserSelection(by: 1)
                    return .none

                case .motion(.previous):
                    state.moveChooserSelection(by: -1)
                    return .none

                case .motion(.descend):
                    guard let selection = state.highlightedChooserRow else { return .none }
                    return .send(.chooserRowOpened(selection))

                case .openOnGitHub:
                    guard let selection = state.highlightedChooserRow else { return .none }
                    return .send(.gitHubPageRequested(selection))

                // The chooser is the outermost ring, so there is nothing to ascend to. Bound rather than
                // left out, or the list reads `h` as type-select and jumps to a row starting with "h".
                case .motion(.ascend):
                    return .none
                }

            case .fullSweepRequested:
                guard needsFullSweep(in: &state) else { return .none }
                return .run { [rows = state.recentReviews, workingTreeGrants] send in
                    let stale = await workingTreeGrants.sweep(await workingTreeGrants.allStoredGrants())
                    guard !stale.isEmpty else { return }
                    await send(.staleRowsFound(rows.filter { $0.workingTreeGrant.map(stale.contains) == true }))
                }
                .cancellable(id: CancelID.fullSweep)

            case let .staleRowsFound(examined):
                // Drops a row only where it still equals what the sweep actually probed: a row
                // re-recorded with a fresh grant while a slow probe was out must survive — the
                // grant is the same stable id either way, so bare membership cannot tell the two
                // apart.
                state.$recentReviews.withLock { rows in
                    rows.removeAll { examined.contains($0) }
                }
                return .none

            case let .reviewRequestsResponse(requests):
                state.reviewRequests = requests.map { requests in
                    .answered(requests.map {
                        DatedReviewRequest(request: $0, ageInDays: calendar.calendarDays(from: $0.updated, to: date.now))
                    })
                } ?? .refused
                return .none

            case let .ownPullRequestsResponse(pullRequests):
                state.ownPullRequests = pullRequests.map { pullRequests in
                    .answered(pullRequests.map {
                        DatedOwnPullRequest(pullRequest: $0, ageInDays: calendar.calendarDays(from: $0.updated, to: date.now))
                    })
                } ?? .refused
                return .none

            case let .gitHubPageRequested(selection):
                guard let page = state.gitHubPage(of: selection) else { return .none }
                return .run { [webBrowser] _ in webBrowser.open(page) }

            case let .pullRequestStatesResponse(facts):
                // Merged rather than replaced: a second sweep that could not reach the host must
                // not take the colours the first one earned off the rows.
                state.pullRequestFacts.merge(facts) { _, latest in latest }
                return .none

            case let .chooserRowOpened(row):
                switch row {
                case let .recent(id):
                    return .send(.recentReviewOpened(id))

                case let .request(url), let .ownPullRequest(url):
                    // The door ⇧⌘O and `--pr` use, so one place decides the token question.
                    return .send(.pullRequestOpened(url))
                }

            case let .recentReviewOpened(id):
                guard let entry = state.recentReviews.first(where: { $0.id == id }) else { return .none }
                switch entry.ref {
                case let .workingTree(grant):
                    return openRecentWorkingTree(grant, label: entry.label, id: id, in: &state)

                case let .pullRequest(locator):
                    // Through the door ⇧⌘O uses, so one place decides whether there is a token to
                    // open a pull request with — a row is an address, and an address proves nothing.
                    return .send(.pullRequestOpened(locator.webURL))
                }

            case let .repositoryOpened(url):
                // A reset rather than a proof of origin: ⌘O and `folderOpened` reach here too,
                // with the flag already `false`.
                state.isCreatingExampleRepository = false
                // Asked before anything opens, because a review on a grant that does not reach the
                // toplevel would be denied every path in its own diff (issue #48 §4).
                return .run { [workingTreeGrants] send in
                    await send(.repositoryGrantResponse(await workingTreeGrants.grant(url, nil), chosen: url))
                }

            case let .externalOpenReceived(url):
                if !url.isFileURL, PullRequestLocator(url: url) != nil {
                    return .send(.pullRequestOpened(url))
                }
                return .send(.folderOpened(url))

            case let .folderOpened(url):
                // `open -b <bundle id> <path>` names the app outright, so Launch Services does not
                // filter by `CFBundleDocumentTypes` — a file arrives here exactly as a folder does
                // (issue #89).
                guard url.hasDirectoryPath else { return .none }
                return .send(.repositoryOpened(url))

            case let .repositoryGrantResponse(outcome, chosen):
                switch outcome {
                case let .granted(grant):
                    // The row is labelled by what the grant addresses, which is not always the
                    // folder handed over: a subdirectory resumes the repository's grant, and the
                    // review opens *there*.
                    return install(
                        displayPath: workingTreeGrants.label(grant) ?? chosen.canonicalPath,
                        grant: grant,
                        in: &state
                    )

                case let .needsRootAbove(at: folder):
                    state.rootPrompt = RepositoryRootPrompt(chosen: chosen, needed: .theRootAbove(folder))
                    return .none

                case let .needsMainRepository(at: folder):
                    state.rootPrompt = RepositoryRootPrompt(chosen: chosen, needed: .theMainRepository(folder))
                    return .none

                case .refused:
                    state.launchFailure = "That folder could not be granted."
                    return .none
                }

            case .openRepositoryTapped:
                state.repositoryPanelRequests += 1
                return .none

            case .repositoryRootConfirmed:
                guard let prompt = state.rootPrompt else { return .none }
                state.rootPrompt = nil
                state.rootPanel = prompt
                return .none

            case let .repositoryRootGranted(url):
                // The panel's answer, and only the panel's: an unconfirmed ask never reached the
                // shell, so there is nothing here to grant.
                guard let prompt = state.rootPanel else { return .none }
                state.rootPanel = nil
                switch prompt.needed {
                case .theRootAbove:
                    // The review opens *there*: every path in its diff is relative to the toplevel,
                    // so re-asking the store about the newly granted root is what confirms nothing
                    // more is needed and takes the grant.
                    return .run { [workingTreeGrants] send in
                        await send(.repositoryGrantResponse(await workingTreeGrants.grant(url, nil), chosen: url))
                    }

                case .theMainRepository:
                    // A worktree's files are its own: what was granted here reaches the git data
                    // behind them, and the review still opens where the reviewer pointed it — the
                    // walk already ran, so this call carries both folders and skips it.
                    return .run { [workingTreeGrants, chosen = prompt.chosen] send in
                        await send(.repositoryGrantResponse(await workingTreeGrants.grant(chosen, url), chosen: chosen))
                    }
                }

            case .repositoryRootDeclined:
                state.rootPrompt = nil
                state.rootPanel = nil
                return .none

            case let .pullRequestOpened(url):
                // Read only to find out whether there *is* one — everything that uses a token
                // lives below the seam. A review opened without one could only fail with the
                // error this prompt exists to answer (ADR-012). The double optional is
                // `try?` over a call that already answers with one; unreadable or empty reads as absent.
                let storedToken = (try? gitHubTokenStore.read()).flatMap(\.self)
                guard storedToken?.isEmpty == false else {
                    state.tokenPrompt = TokenPromptFeature.State(pullRequest: url)
                    return .send(.tokenPrompt(.appeared))
                }
                state.tokenPrompt = nil
                state.launchFailure = nil
                // Remembered though never resumed: a pull request is a review the
                // reviewer came back to, so it belongs in the chooser beside the working trees.
                // No grant rides along — the review is on the host. An address that no longer
                // parses is one the row that recorded it is not added for, matching a working
                // tree's own "no bookmark, no row" rule.
                if let locator = PullRequestLocator(url: url) {
                    state.$recentReviews.withLock { $0 = $0.recording(.pullRequest(locator, at: date.now)) }
                }
                return .send(.delegate(.openPullRequest(url)))

            case let .pullRequestLaunchFailed(message):
                state.launchFailure = message
                return .none

            case .openPullRequestTapped:
                // Already up: ⇧⌘O again brings the dialog forward, it does not start it over.
                // Re-seating the prompt would silently discard a half-typed address.
                guard state.openPrompt == nil else { return .none }
                state.openPrompt = OpenPullRequestPrompt()
                return .none

            case let .openInputChanged(input):
                state.openPrompt?.input = input
                return .none

            case .openConfirmed:
                // Unparseable is not a failure to report: the confirm button is disabled and the
                // hint is already up, so there is nothing this could add.
                guard let url = state.openPrompt?.parsedPullRequest else { return .none }
                state.openPrompt = nil
                // The one door again: the token check, the prompt if there is none, the review if
                // there is. Opening over an open review replaces it, exactly as ⌘O does.
                return .send(.pullRequestOpened(url))

            case .openDismissed:
                state.openPrompt = nil
                return .none

            case let .tokenRefused(url):
                return raiseTokenPrompt(for: url, in: &state)

            case let .tourStepChanged(step):
                state.tourStep = step
                return .none

            case .setUpTokenTapped:
                state.$selectedSectionID.withLock { $0 = SettingsSection.accounts.rawValue }
                return .none

            case let .chooserTipStatusChanged(tip, isAvailable):
                switch tip {
                case .token: state.tokenTipIsAvailable = isAvailable
                case .exampleRepository: state.exampleRepositoryTipIsAvailable = isAvailable
                }
                return .none

            case .createExampleRepositoryTapped:
                guard !state.isCreatingExampleRepository else { return .none }
                state.isCreatingExampleRepository = true
                state.launchFailure = nil
                return .run { [exampleRepository] send in
                    do {
                        await send(.repositoryOpened(try await exampleRepository.create()))
                    } catch {
                        await send(.exampleRepositoryFailed)
                    }
                }

            case .exampleRepositoryFailed:
                state.isCreatingExampleRepository = false
                state.launchFailure = "The example repository could not be created."
                return .none

            case let .tokenPrompt(.delegate(.saved(url))):
                state.tokenPrompt = nil
                state.showsTokenTip = false
                guard let url else { return .none }
                // Back through the door it came in at, so there is one path that opens a pull
                // request and one place that decides whether a token is there to open it with.
                return .send(.pullRequestOpened(url))

            case .tokenPrompt(.delegate(.dismissed)):
                state.tokenPrompt = nil
                return .none

            case .tokenPrompt:
                return .none

            case .terminalCommandRequested:
                // Already up: the same re-entry rule ⌘O and ⇧⌘O follow.
                guard state.terminalPrompt == nil else { return .none }
                state.terminalPrompt = TerminalCommandPrompt()
                return .none

            case .terminalCommandCopied:
                pasteboard.write(TerminalCommand.alias)
                state.terminalPrompt?.didCopyCommand = true
                return .run { [clock] send in
                    try await clock.sleep(for: Self.copyConfirmation)
                    await send(.terminalCommandConfirmationFaded)
                }
                .cancellable(id: CancelID.terminalCommandConfirmation, cancelInFlight: true)

            case .terminalCommandConfirmationFaded:
                state.terminalPrompt?.didCopyCommand = false
                return .none

            case .terminalCommandDismissed:
                state.terminalPrompt = nil
                return .none

            case .clipboardLookRequested:
                guard state.watchesClipboard, !state.hasCardUp else { return .none }
                let count = pasteboard.changeCount()
                guard count != state.clipboardWatch.lastLookedAt else { return .none }
                // Claimed before the read, never inside it: `webURL` suspends, and two windows
                // both reaching this guard first would each raise a card.
                state.$clipboardWatch.withLock { $0.lastLookedAt = count }
                return .run { [pasteboard] send in
                    await send(.clipboardRead(pasteboard.webURL()))
                }
                .cancellable(id: CancelID.clipboard, cancelInFlight: true)

            case let .clipboardRead(url):
                // Against the locator's canonical address, never the copied string: `…/pull/123`
                // and `…/pull/123/files` are one review, and only the locator says so.
                guard let url, let locator = PullRequestLocator(url: url),
                      !state.reviewsOnScreen.holds(.pullRequest(locator)), !state.hasCardUp
                else { return .none }
                state.suggestion = PullRequestSuggestion(locator: locator)
                return .run { [reviewRequests, url = locator.webURL] send in
                    await send(.suggestionFactsResponse(reviewRequests.facts(url)))
                }
                .cancellable(id: CancelID.clipboard, cancelInFlight: true)

            case let .suggestionFactsResponse(facts):
                // A `nil` answer leaves the address-only card standing — only the title's
                // placeholder goes, because nothing is coming to fill it.
                state.suggestion?.facts = facts
                state.suggestion?.isAwaitingFacts = false
                return .none

            case .suggestionConfirmed:
                guard let locator = state.suggestion?.locator else { return .none }
                state.suggestion = nil
                // The one door again, so the token check and the chooser recording happen where
                // they already happen.
                return .send(.pullRequestOpened(locator.webURL))

            case .suggestionDismissed:
                // The claim stays written, which is what stops the same address being offered
                // again on the next activation.
                state.suggestion = nil
                return .none

            case .delegate:
                return .none
            }
        }
        .ifLet(\.tokenPrompt, action: \.tokenPrompt) {
            TokenPromptFeature()
        }
    }

    /// Puts the credential prompt up, carrying the review that is waiting for it or nothing at all.
    ///
    /// A prompt already up is left exactly as it is: a pull request re-reads every 15 s, so a raise
    /// that reseated it would wipe a half-typed token under the reviewer's hands. `pullRequestOpened`
    /// seats it without the guard on purpose — every way there is an explicit ask, and the newest ask
    /// wins, exactly as ⌘O replaces the review that is open.
    private func raiseTokenPrompt(for pullRequest: URL?, in state: inout State) -> Effect<Action> {
        guard state.tokenPrompt == nil else { return .none }
        state.tokenPrompt = TokenPromptFeature.State(pullRequest: pullRequest)
        return .send(.tokenPrompt(.appeared))
    }

    /// Whether this activation is the one that runs the once-per-process full-store sweep —
    /// flipped synchronously before answering, so two triggers racing (a chooser appearing and a
    /// keyless window activating) can only start it once.
    private func needsFullSweep(in state: inout State) -> Bool {
        guard !state.hasSweptFullStore else { return false }
        state.$hasSweptFullStore.withLock { $0 = true }
        return true
    }

    /// One place opens a working tree, whether the grant came straight from `workingTreeGrants` or
    /// was resumed from a row of the chooser.
    private func install(displayPath: String, grant: GrantID, in state: inout State) -> Effect<Action> {
        state.launchFailure = nil
        state.$recentReviews.withLock {
            $0 = $0.recording(.workingTree(grant: grant, label: displayPath, at: date.now))
        }
        return .send(.delegate(.openWorkingTree(grant: grant, displayPath: displayPath)))
    }

    /// A chooser row's grant, taken again — and the row dropped where it no longer resolves.
    /// `WorkingTreeGrants.hold` re-takes both halves of the entity (the folder and, if there is
    /// one, the worktree's main repository) as one call, so nothing here resolves a grant to a
    /// path or juggles a second bookmark of its own (ADR-004).
    private func openRecentWorkingTree(
        _ grant: GrantID,
        label: String,
        id: RecentReview.ID,
        in state: inout State
    ) -> Effect<Action> {
        guard workingTreeGrants.hold(grant) else {
            return forget(id, in: &state, because: "That repository could not be opened. It may have been moved or deleted.")
        }
        return install(displayPath: label, grant: grant, in: &state)
    }

    /// Drops a row that cannot be opened and says why. The reviewer asked for this one, so unlike
    /// the resume this replaces, the refusal is reported rather than swallowed.
    private func forget(_ id: RecentReview.ID, in state: inout State, because reason: String) -> Effect<Action> {
        state.$recentReviews.withLock { $0 = $0.forgetting(id) }
        state.launchFailure = reason
        return .none
    }
}

extension RecentReview {
    /// The grant a working-tree row addresses, and `nil` for a pull request — what the sweep
    /// probes and what a stale answer is checked against.
    fileprivate var workingTreeGrant: GrantID? {
        guard case let .workingTree(grant) = ref else { return nil }
        return grant
    }
}

extension SharedKey where Self == FileStorageKey<[RecentReview]> {
    /// Where the chooser's list lives: one file in the app's own container, which the sandbox lets
    /// it write without any grant at all — unlike the repositories the rows point at.
    static var recentReviews: Self {
        fileStorage(.applicationSupportDirectory.appending(path: "CodeReview/recents.json"))
    }
}
