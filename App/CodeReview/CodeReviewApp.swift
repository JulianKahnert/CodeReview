import AppKit
import ComposableArchitecture
import Models
import ReviewAdapterGitHub
import ReviewMCP
import ReviewUI
import SwiftUI
import TipKit

@main
struct CodeReviewApp: App {
    init() {
        #if DEBUG
        ScreenshotCase.prepareIfRequested()
        // Unconfigured, TipKit shows no tip, which keeps the tour out of a store screenshot.
        if ScreenshotCase.requested != nil { return }
        #endif
        // try? Tips.resetDatastore()

        // A failure here is a tip that never appears, never a launch that fails.
        try? Tips.configure()
        ClaudeCodeLaunch.restore()
    }

    var body: some Scene {
        // One process holds as many reviews as there are windows, each with its own store: ⌘O acts
        // on the *focused* window's store and is disabled when there is no focused window.
        //
        // ⌘N comes with the scene, so SwiftUI's own New Window sits above the two Open items and
        // opens on the chooser, which `Esc` out of the file list also goes back to.
        WindowGroup(id: ReviewScene.id) {
            ReviewWindow()
        }
        .defaultSize(width: 1280, height: 800)
        .commands {
            CommandGroup(after: .newItem) {
                OpenRepositoryCommand()
                OpenPullRequestCommand()
                Divider()
                ChooseXcodeProjectCommand()
            }
            // ⌘Z is two-tiered — the text view's undo inside a session, the reducer's
            // inverse edit after a commit — and only the menu can dispatch on that (ADR-010).
            CommandGroup(replacing: .undoRedo) {
                UndoRedoCommands()
            }
            // Lands in the View menu, above Enter Full Screen (issue #56).
            CommandGroup(after: .sidebar) {
                RefreshCommand()
            }
            CommandGroup(replacing: .help) {
                KeyboardShortcutsCommand()
            }
            // App menu, where Fork and Tower keep their own launcher items (issue #89). Under
            // About rather than `.appSettings`, which seats it *above* Settings… in that group.
            CommandGroup(after: .appInfo) {
                CopyTerminalCommand()
            }
        }
        // `,` is bound by no keymap row, so the ⌘, this brings takes no key from the review.
        Settings {
            SettingsView()
        }
    }
}

// MARK: - The focused window's store

/// Which review the menu bar is talking about. A menu item outlives every window and belongs to
/// none, so it cannot hold a store — it reads the one the frontmost window published here.
private struct AppStoreKey: FocusedValueKey {
    typealias Value = StoreOf<AppFeature>
}

extension FocusedValues {
    fileprivate var appStore: StoreOf<AppFeature>? {
        get { self[AppStoreKey.self] }
        set { self[AppStoreKey.self] = newValue }
    }
}

extension CodeReviewApp {
    /// One window: its own store, its own review, and the shell's AppKit errands for it.
    private struct ReviewWindow: View {
        /// The window's own store, and the whole of what makes two windows two reviews. `@State`
        /// because its lifetime has to be the window's: a store held by the `App` would be shared by
        /// every window, which is the single-review model this replaces.
        @State private var store = Store(initialState: Self.initialState) { AppFeature() }
        @Environment(\.openWindow) private var openWindow

        private static var initialState: AppFeature.State {
            #if DEBUG
            if let screenshot = ScreenshotCase.requested { return screenshot.initialState }
            #endif
            return AppFeature.State()
        }

        /// Whether this window offers itself to a folder handed over from outside: a window holding a
        /// review is never taken over, so SwiftUI opens a new one for it instead (issue #131).
        private var externalOpens: Set<String> { store.review == nil ? ["*"] : [] }

        var body: some View {
            AppView(store: store)
                .frame(minWidth: 720, minHeight: 420)
                // Without this every window reads "CodeReview" in the Window menu, and two reviews
                // side by side would be indistinguishable. Resolved in the state, not here.
                .navigationTitle(store.windowTitle)
                // `owner/repo #123`, which the title carried before a pull request's own title did.
                .navigationSubtitle(store.windowSubtitle)
                // What the menu bar reads. Scene-scoped rather than view-scoped: the value belongs
                // to the window, not to whichever control inside it happens to hold focus.
                .focusedSceneValue(\.appStore, store)
                // `--pr` is one event and this view is built once per window, so only the first
                // window claims it (issue #89).
                .task {
                    #if DEBUG
                    if let screenshot = ScreenshotCase.requested {
                        await screenshot.activate(store)
                        Self.sizeWindowForScreenshot()
                        return
                    }
                    #endif
                    Launch.claim(into: store)
                }
                .onOpenURL { store.send(.launch(.externalOpenReceived($0))) }
                // Both sets have to stay the same one: `allowing:` alone leaves a window holding a
                // review eligible. Not the `Scene` overload — it suppresses the cold launch's window.
                .handlesExternalEvents(preferring: externalOpens, allowing: externalOpens)
                // Claude Code's `review_open` found no window on the chooser: the reducer asks, and
                // opening the window is this shell's, the way a panel is.
                .onChange(of: store.newWindowRequests) { _, _ in openWindow(id: ReviewScene.id) }
                // Both panels the reducer can ask for, run here and nowhere else: the *decision* to
                // ask is the reducer's, running the panel is this shell's (ADR-011).
                .onChange(of: store.launch.repositoryPanelRequests) { _, _ in
                    Task { @MainActor [store] in
                        if let repository = Self.chooseRepository() {
                            store.send(.launch(.repositoryOpened(repository)))
                        }
                    }
                }
                // A review appearing takes this from nothing to zero, which is nobody asking.
                .onChange(of: store.review?.xcodeProjectPanelRequests) { previous, current in
                    guard let previous, let current, current > previous else { return }
                    Task { @MainActor [store] in
                        if let project = Self.chooseXcodeProject(near: store.review?.xcodeProject) {
                            store.send(.review(.xcodeProjectChosen(project)))
                        }
                    }
                }
                // The confirmed ask and the card that explains it are two fields, so this can only
                // ever see the confirmed one (issue #48 §4).
                .onChange(of: store.launch.rootPanel) { _, prompt in
                    guard let prompt else { return }
                    // After the update that asked for it rather than inside it: `runModal` starts
                    // a nested run loop, and starting one from a state change re-enters layout.
                    Task { @MainActor [store] in
                        if let root = Self.chooseRepositoryRoot(for: prompt) {
                            store.send(.launch(.repositoryRootGranted(root)))
                        } else {
                            store.send(.launch(.repositoryRootDeclined))
                        }
                    }
                }
        }

        #if DEBUG
        /// Pins the window to 2304×1440 pixels — smaller than the 2880×1800 frame, so its text reads
        /// larger there — and lifts it above every other window: the capture takes that rectangle.
        @MainActor
        private static func sizeWindowForScreenshot() {
            let window = NSApp.windows.first { $0.identifier?.rawValue.hasPrefix(ReviewScene.id) == true }
            guard let window else { return }
            let scale = window.backingScaleFactor
            // The frame, not the content: the capture takes the title bar and toolbar too.
            window.setFrame(NSRect(origin: window.frame.origin, size: NSSize(width: 2304 / scale, height: 1440 / scale)), display: true)
            window.center()
            // A sidebar width dragged on this Mac is restored over any SwiftUI ideal, so set the divider itself.
            Self.splitView(in: window.contentView)?.setPosition(265, ofDividerAt: 0)
            // The store set is light, whatever the capturing Mac is set to.
            NSApp.appearance = NSAppearance(named: .aqua)
            window.level = .popUpMenu
            window.makeKeyAndOrderFront(nil)
            NSApp.activate()
        }

        private static func splitView(in view: NSView?) -> NSSplitView? {
            guard let view else { return nil }
            if let split = view as? NSSplitView { return split }
            return view.subviews.lazy.compactMap { splitView(in: $0) }.first
        }
        #endif

        @MainActor
        private static func chooseRepository() -> URL? {
            let panel = NSOpenPanel()
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.allowsMultipleSelection = false
            panel.prompt = "Review"
            panel.message = "Choose the repository to review."
            guard panel.runModal() == .OK else { return nil }
            return panel.url
        }

        @MainActor
        private static func chooseRepositoryRoot(for prompt: LaunchFeature.RepositoryRootPrompt) -> URL? {
            let panel = NSOpenPanel()
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.allowsMultipleSelection = false
            panel.directoryURL = prompt.prefill
            panel.prompt = "Review"
            panel.message = message(for: prompt.needed)
            guard panel.runModal() == .OK else { return nil }
            return panel.url
        }

        @MainActor
        private static func chooseXcodeProject(near current: URL?) -> URL? {
            let panel = NSOpenPanel()
            panel.canChooseDirectories = true
            panel.canChooseFiles = true
            panel.allowsMultipleSelection = false
            // Beside the current target, not inside it: what is being looked for is a sibling of
            // the repository rather than something under it.
            panel.directoryURL = current?.deletingLastPathComponent()
            panel.prompt = "Use"
            panel.message = "Choose the Xcode project or workspace to open this repository's files in. "
                + "Choose the repository itself to open it on its own again."
            guard panel.runModal() == .OK else { return nil }
            return panel.url
        }

        /// Both wordings provisional — open questions, like the token prompt's before them. The
        /// reducer says which folder is missing and why; naming it is the view layer's. The card
        /// that precedes this panel says why another folder is coming; this says what to pick.
        private static func message(for needed: LaunchFeature.RepositoryRootPrompt.Needed) -> String {
            switch needed {
            case .theRootAbove:
                "A review reads the whole repository, not only the folder inside it. "
                    + "Choose the repository's top-level folder."

            case .theMainRepository:
                "A worktree or a submodule keeps its git data in the repository it came from. "
                    + "Choose that repository so the review can read these changes."
            }
        }
    }

    /// What a launch asked for, handed to the first window that appears.
    ///
    /// `--pr` names one review, and a `WindowGroup` builds a root per window: without the claim, a
    /// second window would open the same pull request again rather than the chooser.
    @MainActor
    private enum Launch {
        private static var isClaimed = false

        /// `--pr` claimed once: past the first window, and on the first window too when `--pr` was
        /// never passed, this does nothing (issue #89).
        static func claim(into store: StoreOf<AppFeature>) {
            guard !isClaimed else { return }
            isClaimed = true
            // `--pr <url>` opens that pull request instead of the chooser (*Launch arguments*). The
            // parsing lives in CodeReviewKit, where it is tested: this shell only decides which
            // action a launch is.
            if let pullRequest = PullRequestLaunch.url(fromArguments: CommandLine.arguments) {
                store.send(.launch(.pullRequestOpened(pullRequest)))
            } else if CommandLine.arguments.contains("--pr") {
                resolvePullRequest(into: store)
            }
            // Neither form: the launch claims nothing. The chooser is what the app opens on by
            // itself now.
        }

        /// The number and bare forms are git questions (`origin`, the current branch) and a host
        /// lookup — answered below the seam, asked from the composition root the same way the CLI's
        /// main asks them. The store hears the answer, never the question.
        private static func resolvePullRequest(into store: StoreOf<AppFeature>) {
            // `--directory` is how a launcher says where it stood: `open` gives the app it launches
            // a working directory of `/`, which has no `origin` to resolve against.
            let directory = PullRequestLaunch.directory(fromArguments: CommandLine.arguments)
                ?? URL(filePath: FileManager.default.currentDirectoryPath, directoryHint: .isDirectory)
            Task { @MainActor in
                do {
                    if let url = try await PullRequestResolver.webURL(
                        fromArguments: CommandLine.arguments,
                        in: directory
                    ) {
                        store.send(.launch(.pullRequestOpened(url)))
                    }
                } catch {
                    store.send(.launch(.pullRequestLaunchFailed(error.localizedDescription)))
                }
            }
        }
    }

    private struct OpenRepositoryCommand: View {
        @FocusedValue(\.appStore) private var store

        var body: some View {
            // The panel is the shell's to run and the reducer's to ask for, so the menu item only
            // asks — the same path the chooser's own button takes (ADR-011).
            Button("Open Repository…") { store?.send(.launch(.openRepositoryTapped)) }
                .keyboardShortcut("o")
                // No focused window means no review this could open into. ⌘N first, then ⌘O.
                .disabled(store == nil)
        }
    }

    /// Asks the surface in front of the reviewer for its state again: the host for a pull
    /// request, the tree for a working tree, and the chooser's rows and *Your Turn* on
    /// the chooser — one item because a Refresh dead on two of three screens is worse than a
    /// bare verb (issue #56).
    private struct RefreshCommand: View {
        @FocusedValue(\.appStore) private var store

        var body: some View {
            Button("Refresh") { store?.send(.refreshRequested) }
                .keyboardShortcut("r")
                // No focused window means nothing to refresh, exactly as with ⌘O.
                .disabled(store == nil)
        }
    }

    /// The other way in, for a review that is not on this machine (*Open a pull request*). ⇧⌘O
    /// beside ⌘O, because it is the same act on the other kind of thing — and a menu shortcut rather
    /// than a keymap row, because ⌘-combinations belong to the menu bar (ADR-008, ADR-008).
    private struct OpenPullRequestCommand: View {
        @FocusedValue(\.appStore) private var store

        var body: some View {
            Button("Open Pull Request…") { store?.send(.launch(.openPullRequestTapped)) }
                .keyboardShortcut("o", modifiers: [.command, .shift])
                .disabled(store == nil)
        }
    }

    /// The way to point `o` at the project that has this repository open, for a repository Xcode
    /// will not open a second time. Without a key equivalent, like Keyboard Shortcuts.
    private struct ChooseXcodeProjectCommand: View {
        @FocusedValue(\.appStore) private var store

        var body: some View {
            Button("Choose Xcode Project…") { store?.send(.review(.xcodeProjectRequested)) }
                .disabled(store?.canChooseXcodeProject != true)
        }
    }

    /// The `fork .`-shaped launcher, back as a card that hands over one line to paste rather than
    /// anything the app installs (*Open reviews from the terminal*, ADR-011). Ellipsis because the
    /// card opens first, and deliberately without a key equivalent — the same choice Keyboard
    /// Shortcuts and Choose Xcode Project… make, so it stays invisible to the `?` reference on
    /// purpose (ADR-008).
    private struct CopyTerminalCommand: View {
        @FocusedValue(\.appStore) private var store

        var body: some View {
            Button("Copy Terminal Command…") { store?.send(.launch(.terminalCommandRequested)) }
                // `LaunchOverlays` shows one card at a time, and this one is last in that chain —
                // disabled while another is already up so the ask is never silently queued behind
                // it, the way KeyboardShortcutsCommand disables itself while editing is open.
                .disabled(store == nil || store?.launch.hasCardUp == true)
        }
    }

    private struct UndoRedoCommands: View {
        @FocusedValue(\.appStore) private var store

        /// Whichever text surface of its own the review has handed the keyboard to: the insert
        /// session, the comment composer, or the verdict card's box. Each owns an
        /// `UndoManager`, and ⌘Z belongs to it while it is open.
        private var isTyping: Bool { store?.review?.hasHandedOverKeyboard == true }

        var body: some View {
            Button("Undo") {
                if isTyping {
                    // The text view holds first responder, so the responder-chain `undo:`
                    // lands in its own undo manager — the in-session tier.
                    NSApp.sendAction(Selector(("undo:")), to: nil, from: nil)
                } else {
                    store?.send(.review(.undoRequested))
                }
            }
            .keyboardShortcut("z", modifiers: .command)
            .disabled(!isTyping && store?.review?.canUndoLastEdit != true)

            Button("Redo") {
                NSApp.sendAction(Selector(("redo:")), to: nil, from: nil)
            }
            .keyboardShortcut("z", modifiers: [.command, .shift])
            // No redo after a commit (ADR-010); redo only means anything to a text surface.
            .disabled(!isTyping)
        }
    }

    /// The pointer path to the same overlay the `?` key toggles — deliberately without a key
    /// equivalent: a menu shortcut fires ahead of the responder chain and would take `?` away
    /// from the review, which insert mode needs to receive literally (ADR-008, ADR-010).
    private struct KeyboardShortcutsCommand: View {
        @FocusedValue(\.appStore) private var store

        var body: some View {
            Button("Keyboard Shortcuts") { store?.send(.review(.helpToggled)) }
                // Without a review there is no keymap to show, and a session has silenced every
                // key the listing would name (ADR-008).
                .disabled(store?.review == nil || store?.review?.isEditing == true)
        }
    }
}
