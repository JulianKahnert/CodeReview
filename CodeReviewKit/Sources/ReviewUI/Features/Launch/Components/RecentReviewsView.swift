import AppKit
import Models
import SwiftUI
import TipKit

/// The screen the app opens on: what it is on the left, the reviews it has been pointed at on the
/// right. Shaped after Xcode's chooser, because a reviewer who has one of these
/// windows open already knows how to read the other.
///
/// A view in the app's own hierarchy and **not** a window of its own, for ADR-013's reason:
/// a separate window is outside what the snapshot strategy's `cacheDisplay` captures, so the one
/// screen whose whole job is offering a choice would ship with no reference image.
struct RecentReviewsView: View {
    let recents: [RecentReviewContent]
    var yourTurn: [ChooserGroupRow]
    var waiting: [ChooserGroupRow]
    /// Whether the host is still being asked: the group then holds its place with a spinner.
    var isAskingForYourTurn: Bool
    var isAskingForWaiting: Bool
    /// Whether the chooser has something to say about the credential — resolved in the state, so
    /// this view never reads a token store.
    var showsTokenTip: Bool
    /// Whether an empty **Recent** offers to build the example repository — resolved in the
    /// state, same reason as `showsTokenTip`.
    var showsExampleRepositoryTip: Bool
    /// Whether *Your Turn* and *Waiting* are there at all; **Recent** always is.
    var showsYourTurnGroup: Bool
    var showsWaitingGroup: Bool
    var showsLegend: Bool
    /// What stands in for each group's rows when it has none — resolved in the state.
    var yourTurnPlaceholder: ChooserPlaceholder?
    var waitingPlaceholder: ChooserPlaceholder?
    var recentPlaceholder: ChooserPlaceholder?
    /// The guided tour's step this screen is on, resolved in the state — `nil` on every screen the
    /// tour has walked past.
    var tourStep: TourStep?
    /// Why the review that was asked for could not be opened — a `--pr` that named none, or a row
    /// whose grant no longer resolves.
    var launchFailure: String?
    /// The running app's icon and version. Injected rather than read from `Bundle.main` here,
    /// because under `swift test` that bundle is the test runner's: a reference image would carry
    /// whatever version the harness happens to have. Absent, the identity column falls back to a
    /// glyph — which is what every snapshot of this screen renders.
    var appIcon: NSImage?
    var version: String?
    /// What the owner pop-up offers besides *All*; no pop-up while there is nothing to choose.
    var owners: [String]
    /// The owner the chooser shows, `nil` for *All* — `LaunchFeature.State`'s, shared by every window.
    var selectedOwner: Binding<String?>
    var onSetUpToken: () -> Void
    var onOpenRepository: () -> Void
    var onOpenPullRequest: () -> Void
    var onOpen: (ChooserSelection) -> Void
    /// Whether a row has a pull request on GitHub — a working tree's row has no menu.
    var opensOnGitHub: (ChooserSelection) -> Bool
    var onOpenOnGitHub: (ChooserSelection) -> Void
    var onCreateExampleRepository: () -> Void
    /// Which row is highlighted — `LaunchFeature.State`'s, because `j`/`k` decide which row is
    /// next and that is not a view's decision.
    var selection: Binding<ChooserSelection?>
    /// Whether the chooser answers to a press at all right now — `nil` for a key it does not bind,
    /// or while one of `LaunchOverlays`' cards is up.
    var handles: (KeyInput) -> Bool
    var onKey: (KeyInput) -> Void
    @Environment(\.theme) private var theme
    /// The window behind the list, so opening a row can let go of the keyboard before the review
    /// installs.
    @State private var window: NSWindow?
    /// Claimed as soon as the list is in a window, so a new window and a return from a review —
    /// the list replacing what just held the keyboard — both take it without a click.
    @FocusState private var hasKeyboard: Bool
    /// What let go, kept only until the review it was handed to arrives — a row that refuses to
    /// open leaves the chooser on screen, and it must not be left without a keyboard.
    @State private var handedOver: NSResponder?

    init(
        recents: [RecentReviewContent],
        yourTurn: [ChooserGroupRow] = [],
        waiting: [ChooserGroupRow] = [],
        isAskingForYourTurn: Bool = false,
        isAskingForWaiting: Bool = false,
        showsTokenTip: Bool = false,
        showsExampleRepositoryTip: Bool = false,
        showsYourTurnGroup: Bool = false,
        showsWaitingGroup: Bool = false,
        showsLegend: Bool = false,
        yourTurnPlaceholder: ChooserPlaceholder? = nil,
        waitingPlaceholder: ChooserPlaceholder? = nil,
        recentPlaceholder: ChooserPlaceholder? = nil,
        tourStep: TourStep? = nil,
        launchFailure: String? = nil,
        appIcon: NSImage? = nil,
        version: String? = nil,
        owners: [String] = [],
        selectedOwner: Binding<String?> = .constant(nil),
        onSetUpToken: @escaping () -> Void = {},
        onOpenRepository: @escaping () -> Void = {},
        onOpenPullRequest: @escaping () -> Void = {},
        onOpen: @escaping (ChooserSelection) -> Void = { _ in },
        opensOnGitHub: @escaping (ChooserSelection) -> Bool = { _ in false },
        onOpenOnGitHub: @escaping (ChooserSelection) -> Void = { _ in },
        onCreateExampleRepository: @escaping () -> Void = {},
        selection: Binding<ChooserSelection?> = .constant(nil),
        handles: @escaping (KeyInput) -> Bool = { _ in false },
        onKey: @escaping (KeyInput) -> Void = { _ in }
    ) {
        self.recents = recents
        self.yourTurn = yourTurn
        self.waiting = waiting
        self.isAskingForYourTurn = isAskingForYourTurn
        self.isAskingForWaiting = isAskingForWaiting
        self.showsTokenTip = showsTokenTip
        self.showsExampleRepositoryTip = showsExampleRepositoryTip
        self.showsYourTurnGroup = showsYourTurnGroup
        self.showsWaitingGroup = showsWaitingGroup
        self.showsLegend = showsLegend
        self.yourTurnPlaceholder = yourTurnPlaceholder
        self.waitingPlaceholder = waitingPlaceholder
        self.recentPlaceholder = recentPlaceholder
        self.tourStep = tourStep
        self.launchFailure = launchFailure
        self.appIcon = appIcon
        self.version = version
        self.owners = owners
        self.selectedOwner = selectedOwner
        self.onSetUpToken = onSetUpToken
        self.onOpenRepository = onOpenRepository
        self.onOpenPullRequest = onOpenPullRequest
        self.onOpen = onOpen
        self.opensOnGitHub = opensOnGitHub
        self.onOpenOnGitHub = onOpenOnGitHub
        self.onCreateExampleRepository = onCreateExampleRepository
        self.selection = selection
        self.handles = handles
        self.onKey = onKey
    }

    var body: some View {
        HStack(spacing: 0) {
            identity
            Divider()
                // The columns are separated all the way up, including the strip the title bar
                // leaves free — a divider that stopped short of it would read as a gap.
                .ignoresSafeArea(.container, edges: .top)
            list
        }
    }

    // MARK: - What the app is

    private var identity: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                icon
                    .padding(.bottom, 12)
                Text("CodeReview")
                    .font(theme.fonts.title)
                    .foregroundStyle(theme.colors.codeForeground)
                if let version {
                    Text("Version \(version)")
                        .font(theme.fonts.caption)
                        .foregroundStyle(theme.colors.secondaryForeground)
                }
                if !owners.isEmpty {
                    ChooserOwnerFilter(owners: owners, selection: selectedOwner)
                        .padding(.top, 16)
                }
            }
            Spacer(minLength: 24)
            VStack(alignment: .leading, spacing: 6) {
                // The menu's own wording, unchanged: the same act should not have two names because
                // it is reachable two ways. Both end in an ellipsis for ADR-011's reason.
                Button("Open Repository…", action: onOpenRepository)
                    .popoverTip(openRepositoryTip(for: tourStep), arrowEdge: .trailing)
                    // Outside the tip, so the popover inherits it: its close button takes the
                    // focus ring otherwise, and it is the one control here nothing needs to reach.
                    .focusEffectDisabled()
                Button("Open Pull Request…", action: onOpenPullRequest)
            }
        }
        .padding(24)
        .frame(width: 240, alignment: .leading)
    }

    private func openRepositoryTip(for step: TourStep?) -> OpenRepositoryTip? {
        switch step {
        case .openRepository:
            return OpenRepositoryTip()

        case .welcome, .fileMode, .hunkMode, .lineMode, .pullRequestInfo, nil:
            return nil
        }
    }

    @ViewBuilder private var icon: some View {
        if let appIcon {
            Image(nsImage: appIcon)
                .resizable()
                .frame(width: 96, height: 96)
        } else {
            Image(systemName: "arrow.trianglehead.branch")
                .font(theme.fonts.largeIcon)
                .foregroundStyle(theme.colors.secondaryForeground)
                .frame(width: 96, height: 96, alignment: .leading)
        }
    }

    // MARK: - What it has been pointed at

    private var list: some View {
        VStack(alignment: .leading, spacing: 0) {
            rows
            if let launchFailure {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(theme.colors.deletedStatus)
                    Text(launchFailure)
                        .foregroundStyle(theme.colors.codeForeground)
                    Spacer(minLength: 0)
                }
                .font(theme.fonts.banner)
                .padding(16)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// Every group in one `List`, walked with `↑`/`↓` by the list itself.
    private var rows: some View {
        ScrollViewReader { proxy in
            list(scrollingTo: proxy)
        }
    }

    private func list(scrollingTo proxy: ScrollViewProxy) -> some View {
        List(selection: selection) {
            if showsYourTurnGroup {
                // One label row across every state, and it has to stay one: written per branch it
                // is a *new* row when the rows land, and the list re-anchors below it (issue #108).
                label("Your Turn", isFirst: true)
                if showsTokenTip {
                    // Not in a `ForEach`, so it needs none of the `ZStack` the rows below carry.
                    TipView(GitHubTokenTip()) { action in
                        if action.id == GitHubTokenTip.openSettingsActionID { onSetUpToken() }
                    }
                    .listRowSeparator(.hidden)
                    // Or `↑`/`↓` stop at a row that cannot be opened, and `ChooserSelection` has no
                    // case for it either.
                    .selectionDisabled()
                }
                groupRows(yourTurn)
                if isAskingForYourTurn {
                    askingRow
                }
                placeholder(yourTurnPlaceholder, empty: "Nothing needs you right now")
            }
            if showsWaitingGroup {
                label("Waiting", isFirst: !showsYourTurnGroup)
                groupRows(waiting)
                if isAskingForWaiting {
                    askingRow
                }
                placeholder(waitingPlaceholder, empty: "Nothing is waiting on someone else")
            }
            label("Recent", isFirst: !showsYourTurnGroup && !showsWaitingGroup)
            placeholder(recentPlaceholder, empty: "No reviews opened yet")
            if showsExampleRepositoryTip {
                TipView(ExampleRepositoryTip()) { action in
                    if action.id == ExampleRepositoryTip.createActionID { onCreateExampleRepository() }
                }
                .listRowSeparator(.hidden)
                .selectionDisabled()
            }
            ForEach(recents) { row in
                ZStack {
                    card(row.row, at: ChooserCardPosition(of: row.id, in: recents.map(\.id)), selection: row.selection)
                }
                .cardRow()
                .tag(row.selection)
                .id(row.selection)
            }
            if showsLegend {
                ChooserLegend()
                    .cardRow()
                    .selectionDisabled()
            }
        }
        // Inset rather than a sidebar's rows: this column is the window's content, not a source
        // list beside it — the shape Xcode's own welcome window has.
        .listStyle(.inset)
        .scrollContentBackground(.hidden)
        .background(theme.colors.sidebarBackground)
        // Mail's transition: the rows keep scrolling up into the title bar's strip and blur out
        // there, rather than being clipped at its edge.
        .scrollEdgeEffectStyle(.soft, for: .top)
        .background(WindowReader(window: $window))
        .onChange(of: launchFailure) { _, refusal in
            if refusal != nil { takeTheKeyboardBack() }
        }
        .onChange(of: selection.wrappedValue) { _, row in
            guard let row else { return }
            proxy.scrollTo(row)
        }
        .focused($hasKeyboard)
        // Once the list is in its window, not on appear: at a cold launch and on ⌘N the list
        // appears before its window exists, a claim made then is dropped, and the window hands
        // the keyboard to the first control in its key loop instead.
        .onChange(of: window) { _, window in
            if window != nil { hasKeyboard = true }
        }
        .onKeyPress(keys: LaunchFeature.boundKeys, phases: [.down, .repeat]) { press in
            guard let key = KeyInput(press), handles(key) else { return .ignored }
            onKey(key)
            return .handled
        }
        .contextMenu(forSelectionType: ChooserSelection.self) { rows in
            if let row = rows.first, rows.count == 1, opensOnGitHub(row) {
                Button("Open on GitHub") { onOpenOnGitHub(row) }
                    // Shown, not bound: `o` reaches the reducer through `LaunchFeature.keymap`.
                    .keyboardShortcut("o", modifiers: [])
            }
        } primaryAction: { rows in
            // `↩` only: a double-click's first click already opened the row through `ChooserTableHook`.
            guard NSApp.currentEvent?.type != .leftMouseDown, NSApp.currentEvent?.type != .leftMouseUp,
                  let row = rows.first
            else { return }
            open(row)
        }
    }

    private func groupRows(_ rows: [ChooserGroupRow]) -> some View {
        ForEach(rows) { row in
            // A custom row placed straight into `ForEach` crashes SwiftUI's macOS list coordinator
            // under Xcode previews: https://developer.apple.com/forums/thread/803429
            ZStack {
                card(row.row, at: ChooserCardPosition(of: row.id, in: rows.map(\.id)), selection: row.selection)
            }
            .cardRow()
            .tag(row.selection)
            .id(row.selection)
        }
    }

    /// A group's label as a plain row rather than a `Section` header, which on macOS neither
    /// stays with the group it names nor lines up with the titles beside it.
    private func label(_ title: String, isFirst: Bool) -> some View {
        ChooserGroupHeader(title: title, isFirst: isFirst)
            .cardRow()
            .selectionDisabled()
    }

    /// The row draws its own highlight on its slice of the card, and one click opens it.
    private func card(_ content: ChooserRowContent, at position: ChooserCardPosition, selection id: ChooserSelection) -> some View {
        ChooserRow(content: content)
            .chooserCardSegment(content.bar, at: position, isSelected: selection.wrappedValue == id)
            .background(ChooserTableHook { open(id) })
    }

    private func open(_ row: ChooserSelection) {
        handOverKeyboard()
        onOpen(row)
    }

    /// A group's card with no rows in it: one line, which `↑`/`↓` and `j`/`k` pass over.
    @ViewBuilder
    private func placeholder(_ placeholder: ChooserPlaceholder?, empty: String) -> some View {
        switch placeholder {
        case .empty:
            ChooserPlaceholderCard(text: empty)
                .cardRow()
                .selectionDisabled()

        case let .nothingFrom(owner):
            ChooserPlaceholderCard(text: "Nothing from \(owner)")
                .cardRow()
                .selectionDisabled()

        case nil:
            EmptyView()
        }
    }

    /// The group's place while the host is being asked: the spinner stands in the glyph column, so
    /// the header above it does not move when the rows replace it.
    private var askingRow: some View {
        HStack(spacing: 10) {
            ProgressView()
                .controlSize(.small)
                .frame(width: 20)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 6)
        .accessibilityLabel("Looking for pull requests")
        .listRowSeparator(.hidden)
        .selectionDisabled()
    }

    /// The list holds the window's first responder, and it is torn down the moment a review
    /// installs — which leaves the review nothing to claim. Letting go here, before the action is
    /// sent, is the only instant that works.
    private func handOverKeyboard() {
        handedOver = window?.firstResponder
        window?.makeFirstResponder(nil)
    }

    /// Nothing arrived to take it: the row refused, and the chooser is still the screen in front
    /// of the reviewer.
    private func takeTheKeyboardBack() {
        guard let handedOver else { return }
        self.handedOver = nil
        // A beat later than the refusal: the list is rebuilding without the row that was refused,
        // and a responder set in the middle of that does not survive it.
        Task { @MainActor in window?.makeFirstResponder(handedOver) }
    }
}

private extension View {
    /// A card row in the list: its own divider, and no inset at all, so the bars of adjacent rows
    /// meet and the card covers the list's own highlight.
    func cardRow() -> some View {
        listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets())
    }
}

#if DEBUG
#Preview("Recent reviews") {
    ThemedPreview { _ in
        RecentReviewsView(recents: RecentReviewContent.demo, showsLegend: true, version: "1.0")
            .frame(width: 720, height: 420)
    }
}

#Preview("Recent reviews · dark") {
    ThemedPreview(.dark) { _ in RecentReviewsStates() }
}

#Preview("Chooser groups") {
    ThemedPreview { _ in ReviewRequestStates() }
}

#Preview("Chooser groups · dark") {
    ThemedPreview(.dark) { _ in ReviewRequestStates() }
}

#Preview("Your Turn · asking") {
    ThemedPreview { _ in ReviewRequestsAsking() }
}

#Preview("Empty Waiting") {
    ThemedPreview { _ in ChooserEmptyGroup() }
}

/// A populated chooser and a first run, rendered by the preview above and by the snapshot suite
/// (see `ComponentCatalog`). Neither has a token, so neither has *Your Turn* — which is
/// what holds the screen this app shipped with against the one it renders now.
struct RecentReviewsStates: View {
    var body: some View {
        VStack(spacing: 0) {
            RecentReviewsView(
                recents: RecentReviewContent.demo,
                showsLegend: true,
                version: "1.0",
                owners: ["juka", "JulianKahnert"]
            )
            Divider()
            RecentReviewsView(
                recents: [],
                recentPlaceholder: .empty,
                launchFailure: "That repository could not be opened. It may have been moved or deleted."
            )
        }
    }
}

/// The chooser's groups as they read with a token behind them: each header over its card, every bar
/// colour, and the legend under them.
///
/// The cards are rendered **without** the `List` that holds them in the app, and that is the only way
/// to see them at all: the snapshot strategy draws through `cacheDisplay`, which renders no table
/// content — the whole-screen case above has never carried a row either.
struct ReviewRequestStates: View {
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ChooserGroupHeader(title: "Your Turn", isFirst: true)
            card(DatedReviewRequest.demo.map { ($0.row.label, $0.row) })
            ChooserGroupHeader(title: "Recent")
            card(RecentReviewContent.demoWithEveryBar.map { ($0.id, $0.row) }, selected: RecentReviewContent.demo.first?.id)
            ChooserLegend()
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(theme.colors.sidebarBackground)
        // A row dates itself in the reviewer's own locale, which in a reference image would be
        // whichever locale recorded it — pinned here for the reason the scale and the colour
        // profile are pinned in `ScaledImageSnapshotting`.
        .environment(\.locale, Locale(identifier: "en_US"))
    }

    private func card(_ rows: [(id: String, row: ChooserRowContent)], selected: String? = nil) -> some View {
        VStack(spacing: 0) {
            ForEach(rows, id: \.id) { id, row in
                ChooserRow(content: row)
                    .chooserCardSegment(row.bar, at: ChooserCardPosition(of: id, in: rows.map(\.id)), isSelected: id == selected)
            }
        }
    }
}

/// *Your Turn* while the host is being asked, over the recent list it will push down. Its own
/// view rather than a state of `ReviewRequestStates`, whose reference image is already pinned.
struct ReviewRequestsAsking: View {
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ChooserGroupHeader(title: "Your Turn", isFirst: true)
            HStack(spacing: 10) {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 20)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 6)
            ChooserGroupHeader(title: "Recent")
            VStack(spacing: 0) {
                ForEach(RecentReviewContent.demo) { row in
                    ChooserRow(content: row.row)
                        .chooserCardSegment(row.row.bar, at: ChooserCardPosition(of: row.id, in: RecentReviewContent.demo.map(\.id)))
                }
            }
            ChooserLegend()
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(theme.colors.sidebarBackground)
        // Pinned for `ReviewRequestStates`' reason: a row dates itself in the reviewer's locale.
        .environment(\.locale, Locale(identifier: "en_US"))
    }
}

/// An answered *Waiting* with nothing in it, between two groups with rows: its header stays, and
/// its card holds the one placeholder line. Drawn without the `List`, for `ReviewRequestStates`'
/// reason.
struct ChooserEmptyGroup: View {
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ChooserGroupHeader(title: "Your Turn", isFirst: true)
            card(DatedReviewRequest.demo.prefix(2).map { ($0.row.label, $0.row) })
            ChooserGroupHeader(title: "Waiting")
            ChooserPlaceholderCard(text: "Nothing is waiting on someone else")
            ChooserGroupHeader(title: "Recent")
            card(RecentReviewContent.demo.map { ($0.id, $0.row) })
            ChooserLegend()
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(theme.colors.sidebarBackground)
        // Pinned for `ReviewRequestStates`' reason: a row dates itself in the reviewer's locale.
        .environment(\.locale, Locale(identifier: "en_US"))
    }

    private func card(_ rows: [(id: String, row: ChooserRowContent)]) -> some View {
        VStack(spacing: 0) {
            ForEach(rows, id: \.id) { id, row in
                ChooserRow(content: row)
                    .chooserCardSegment(row.bar, at: ChooserCardPosition(of: id, in: rows.map(\.id)))
            }
        }
    }
}

extension DatedReviewRequest {
    /// Built through ``PullRequestLocator`` rather than from URL literals, so a fixture cannot
    /// address a pull request the app would refuse to open. Ages in calendar days, which is what
    /// the row prints, so the reference cannot drift with the clock.
    static let demo: [ChooserGroupRow] = [
        demo("JulianKahnert", "CodeReview", 51, "Open pull requests in the chooser", by: "mia", days: 0),
        // A draft among them, because the search answers both and only these two colours can
        // appear for a review request (issue #80).
        demo(
            "JulianKahnert",
            "CodeReview",
            47,
            "Remember the window frame",
            by: "tom",
            days: 1,
            isDraft: true,
            review: HumanReview(.commented, by: "lena"),
            unresolvedThreads: 1
        ),
        // Nobody the host could name: the detail line says so without a name.
        demo("JulianKahnert", "pdf-archiver", 812, "Retire the legacy sync path", by: nil, days: 6)
    ].compactMap(\.self)

    private static func demo(
        _ owner: String,
        _ repository: String,
        _ number: Int,
        _ title: String,
        by requester: String?,
        days: Int,
        isDraft: Bool = false,
        review: HumanReview? = nil,
        unresolvedThreads: Int = 0
    ) -> ChooserGroupRow? {
        PullRequestLocator(owner: owner, repository: repository, number: number).map {
            let request = ReviewRequest(
                url: $0.webURL,
                title: title,
                updated: .distantPast,
                isDraft: isDraft,
                requester: requester,
                review: review,
                unresolvedThreads: unresolvedThreads
            )
            return Self(request: request, ageInDays: days).content
        }
    }
}

extension RecentReviewContent {
    /// Offsets, not dates: the row words them relatively. Whole days back are calendar days,
    /// since 24-hour multiples read a day short across a clock change.
    static let demo: [Self] = [
        tree("CodeReview", minutesAgo: 90),
        Self(id: "https://github.com/JulianKahnert/CodeReview/pull/49", row: ChooserRowContent(
            label: "CodeReview#49",
            title: "Remember the last twenty reviews",
            detail: .pullRequest(.merged, base: "develop"),
            bar: .state(.merged),
            date: Date(timeIntervalSinceNow: -5 * 60 * 60)
        )),
        Self(id: "/Users/demo/GIT/pdf-archiver", row: ChooserRowContent(
            label: "pdf-archiver",
            detail: .folder("~/GIT"),
            bar: .local,
            date: daysAgo(3)
        ))
    ]

    /// Every bar the chooser can draw: a closed pull request, and one the host never answered about.
    static let demoWithEveryBar: [Self] = demo + [
        Self(id: "https://github.com/JulianKahnert/pdf-archiver/pull/15", row: ChooserRowContent(
            label: "pdf-archiver#15",
            title: "Experiment: tag documents",
            detail: .pullRequest(.closed, base: "main"),
            bar: .state(.closed),
            date: daysAgo(4)
        )),
        Self(id: "https://github.com/juka/review/pull/7", row: ChooserRowContent(
            label: "review#7",
            detail: .repository("juka/review"),
            bar: .unknown,
            date: daysAgo(6)
        ))
    ]

    /// The same time of day, `days` calendar days back.
    private static func daysAgo(_ days: Int) -> Date {
        Calendar.current.date(byAdding: .day, value: -days, to: .now) ?? .now
    }

    private static func tree(_ name: String, minutesAgo minutes: Double) -> Self {
        Self(id: "/Users/demo/GIT/\(name)", row: ChooserRowContent(
            label: name,
            detail: .folder("~/GIT"),
            bar: .local,
            date: Date(timeIntervalSinceNow: -minutes * 60)
        ))
    }
}
#endif
