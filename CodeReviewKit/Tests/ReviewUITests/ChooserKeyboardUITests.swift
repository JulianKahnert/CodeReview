import AppKit
import ComposableArchitecture
import DependenciesTestSupport
import Models
import ReviewAdapterDemo
import SwiftUI
import Testing

@testable import ReviewUI

/// The two things no `TestStore` can see: that the chooser takes the keyboard when it replaces a
/// review, and that `hjkl` reach the reducer ahead of `List`'s own type-select — measured in the
/// plan's spike (issue #172).
///
/// Serialized for `ReviewKeyboardUITests`' reason: only one window per process can be key.
@Suite("Chooser keyboard", .serialized, .dependencies { $0.mcpBridge = .previewValue })
@MainActor
struct ChooserKeyboardUITests {
    @Test(
        "A review left with Esc hands the chooser the keyboard, and j/k move its selection",
        .tags(.chooserKeys)
    )
    func leavingAReviewHandsTheChooserTheKeyboard() async throws {
        let first = recorded(URL(filePath: "/demo/first", directoryHint: .isDirectory))
        let second = recorded(URL(filePath: "/demo/second", directoryHint: .isDirectory))
        emptyTheChooser(with: [first, second])
        let store = withDependencies {
            $0.reviewAdapter = .quiet
            $0.reviewRequests.reviewRequests = { [] }
            $0.reviewRequests.ownPullRequests = { [] }
            $0.gitHubTokenStore.read = { nil }
        } operation: {
            Store(initialState: AppFeature.State(review: .loaded(.mixedChanges))) { AppFeature() }
        }
        let window = keyWindow(hosting: AppView(store: store))
        defer { window.dismiss() }

        store.send(.review(.delegate(.leftForChooser)))
        try #require(await settles { store.review == nil })
        // The list mounts a beat after the swap (the plan's "return path" spike); its own
        // `.onAppear` is what claims the keyboard, with no click from this test.
        try #require(await settles { window.firstResponder is NSTableView })
        try #require(store.launch.highlightedChooserRow == .recent(first.id))

        press("j", code: 38, on: window)
        try #require(await settles { store.launch.highlightedChooserRow == .recent(second.id) })

        press("k", code: 40, on: window)
        #expect(await settles { store.launch.highlightedChooserRow == .recent(first.id) })
    }

    @Test(
        "h, j and k reach the reducer rather than the list's own type-select",
        .tags(.chooserKeys)
    )
    func typeSelectDoesNotHijackTheBoundLetters() async throws {
        // Ordered so every motion below lands somewhere other than the row a type-select on the
        // same letter would jump to — otherwise the two would agree by coincidence and the case
        // would prove nothing.
        let lima = recorded(URL(filePath: "/demo/lima", directoryHint: .isDirectory))
        let kilo = recorded(URL(filePath: "/demo/kilo", directoryHint: .isDirectory))
        let juliet = recorded(URL(filePath: "/demo/juliet", directoryHint: .isDirectory))
        let hotel = recorded(URL(filePath: "/demo/hotel", directoryHint: .isDirectory))
        emptyTheChooser(with: [lima, kilo, juliet, hotel])
        let store = withDependencies {
            $0.reviewRequests.reviewRequests = { [] }
            $0.reviewRequests.ownPullRequests = { [] }
            $0.gitHubTokenStore.read = { nil }
        } operation: {
            Store(initialState: LaunchFeature.State()) { LaunchFeature() }
        }
        let window = keyWindow(hosting: LaunchView(store: store))
        defer { window.dismiss() }

        try #require(await settles { window.firstResponder is NSTableView })
        try #require(store.highlightedChooserRow == .recent(lima.id))

        // `next` steps to "kilo"; type-select on "j" would have jumped to "juliet" instead.
        press("j", code: 38, on: window)
        try #require(await settles { store.highlightedChooserRow == .recent(kilo.id) })

        // `previous` steps back to "lima"; type-select on "k" would have stayed on "kilo" itself.
        press("k", code: 40, on: window)
        try #require(await settles { store.highlightedChooserRow == .recent(lima.id) })

        // `ascend` is a no-op; type-select on "h" would have jumped to "hotel".
        press("h", code: 4, on: window)
        #expect(await settles { store.highlightedChooserRow == .recent(lima.id) })
    }

    @Test("A chooser that appeared in a window behind another takes the keyboard once that window comes forward",
          .tags(.chooserKeys))
    func aChooserBehindAnotherWindowClaimsTheKeyboardWhenKey() async throws {
        let first = recorded(URL(filePath: "/demo/first", directoryHint: .isDirectory))
        let second = recorded(URL(filePath: "/demo/second", directoryHint: .isDirectory))
        emptyTheChooser(with: [first, second])
        let store = withDependencies {
            $0.reviewRequests.reviewRequests = { [] }
            $0.reviewRequests.ownPullRequests = { [] }
            $0.gitHubTokenStore.read = { nil }
        } operation: {
            Store(initialState: LaunchFeature.State()) { LaunchFeature() }
        }
        let window = NSWindow(
            contentRect: CGRect(x: -4_000, y: -4_000, width: 1_000, height: 620),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.contentView = NSHostingView(rootView: LaunchView(store: store))
        // Laid out and on screen, but never key: the app launched behind another one.
        window.orderBack(nil)
        defer { window.dismiss() }
        _ = await settles(within: 40) { false }
        try #require(window.isKeyWindow == false)

        window.makeKeyAndOrderFront(nil)
        #expect(await settles { window.firstResponder is NSTableView })
        press("j", code: 38, on: window)
        #expect(await settles { store.highlightedChooserRow == .recent(second.id) })
    }

    @Test("A window opening on the chooser hands it the keyboard, and ↓ moves its selection with no click",
          .tags(.chooserKeys))
    func aFreshWindowOpensWithTheChooserHoldingTheKeyboard() async throws {
        let first = recorded(URL(filePath: "/demo/first", directoryHint: .isDirectory))
        let second = recorded(URL(filePath: "/demo/second", directoryHint: .isDirectory))
        emptyTheChooser(with: [first, second])
        let store = withDependencies {
            $0.reviewRequests.reviewRequests = { [] }
            $0.reviewRequests.ownPullRequests = { [] }
            $0.gitHubTokenStore.read = { nil }
        } operation: {
            Store(initialState: AppFeature.State()) { AppFeature() }
        }
        // The way a `WindowGroup` builds one: the hosting controller first, so the chooser appears
        // before the window it is in exists — the order a cold launch and ⌘N both take.
        let window = NSWindow(contentViewController: NSHostingController(rootView: AppView(store: store)))
        window.setFrame(CGRect(x: -4_000, y: -4_000, width: 1_000, height: 620), display: false)
        window.makeKeyAndOrderFront(nil)
        defer { window.dismiss() }
        try #require(await settles { store.launch.highlightedChooserRow == .recent(first.id) })

        let down = try #require(UnicodeScalar(NSDownArrowFunctionKey))
        press(String(down), code: 125, on: window)

        #expect(await settles { store.launch.highlightedChooserRow == .recent(second.id) })
        #expect(window.firstResponder is NSTableView, "\(String(describing: window.firstResponder))")
    }

    @Test("l opens the selected review", .tags(.chooserKeys))
    func descendOpensTheSelectedReview() async throws {
        let repository = recorded(URL(filePath: "/demo/repo", directoryHint: .isDirectory))
        emptyTheChooser(with: [repository])
        let store = withDependencies {
            $0.reviewAdapter = .demo(.mixedChanges)
            $0.workingTreeGrants = .scripted()
            $0.reviewRequests.reviewRequests = { [] }
            $0.reviewRequests.ownPullRequests = { [] }
            $0.gitHubTokenStore.read = { nil }
            $0.date = .constant(openedAt)
        } operation: {
            Store(initialState: AppFeature.State()) { AppFeature() }
        }
        let window = keyWindow(hosting: AppView(store: store))
        defer { window.dismiss() }

        try #require(await settles { window.firstResponder is NSTableView })
        try #require(store.launch.highlightedChooserRow == .recent(repository.id))

        press("l", code: 37, on: window)

        #expect(await settles { store.review != nil })
    }

    /// The table's single-click action is driven directly: a synthesized click never completes
    /// the table's own mouse tracking under the test runner. The click itself is AppKit's contract.
    @Test("One click on a row opens its review, and the table draws no highlight of its own", .tags(.chooserKeys))
    func oneClickOpensTheRow() async throws {
        let first = recorded(URL(filePath: "/demo/first", directoryHint: .isDirectory))
        let second = recorded(URL(filePath: "/demo/second", directoryHint: .isDirectory))
        emptyTheChooser(with: [first, second])
        let store = withDependencies {
            $0.reviewAdapter = .demo(.mixedChanges)
            $0.workingTreeGrants = .scripted()
            $0.reviewRequests.reviewRequests = { [] }
            $0.reviewRequests.ownPullRequests = { [] }
            $0.gitHubTokenStore.read = { nil }
            $0.date = .constant(openedAt)
        } operation: {
            Store(initialState: AppFeature.State()) { AppFeature() }
        }
        let window = keyWindow(hosting: AppView(store: store))
        defer { window.dismiss() }
        let list = try #require(await listHoldingTheKeyboard(in: window))

        let click = try #require(list.target as? ChooserTableHook.RowClick, "the row click is not the table's action")
        #expect(list.action == #selector(ChooserTableHook.RowClick.clicked(_:)))
        #expect(list.selectionHighlightStyle == .none)

        // A group's label: no row to open.
        click.open(row: 0, in: list)
        #expect(store.review == nil)

        // The second row, not the highlighted first one — the last row before the legend.
        click.open(row: list.numberOfRows - 2, in: list)
        #expect(await settles { store.review != nil })
        #expect(store.launch.recentReviews.first?.label == second.label)
    }

    @Test("Tab never lands on the owner pop-up", .tags(.chooserKeys))
    func theOwnerPopUpTakesNoFocus() async throws {
        let pullRequest = try #require(URL(string: "https://github.com/octo/review/pull/41"))
        emptyTheChooser(with: [.pullRequest(pullRequest, at: openedAt)])
        let store = withDependencies {
            $0.reviewRequests.reviewRequests = { [] }
            $0.reviewRequests.ownPullRequests = { [] }
            $0.reviewRequests.states = { _ in [:] }
            $0.gitHubTokenStore.read = { nil }
        } operation: {
            Store(initialState: LaunchFeature.State()) { LaunchFeature() }
        }
        let window = keyWindow(hosting: LaunchView(store: store))
        defer { window.dismiss() }
        try #require(await listHoldingTheKeyboard(in: window) != nil)
        try #require(await settles { store.owners == ["octo"] })

        // SwiftUI draws the column's controls itself; what Tab reaches is a key-loop proxy per control.
        let leadingColumn = keyViews(in: window).filter { $0.convert($0.bounds, to: nil).maxX < 240 }
        try #require(leadingColumn.isEmpty == false, "Tab reaches nothing at all — is Keyboard navigation on?")
        #expect(leadingColumn.count == 2, "Tab should reach Open Repository… and Open Pull Request… only")
    }

    // MARK: - Reaching the window

    private func listHoldingTheKeyboard(in window: NSWindow) async -> NSTableView? {
        _ = await settles { window.firstResponder is NSTableView }
        return window.firstResponder as? NSTableView
    }

    /// Every view Tab can stop at.
    private func keyViews(in window: NSWindow) -> [NSView] {
        func collect(_ view: NSView) -> [NSView] {
            (view.canBecomeKeyView ? [view] : []) + view.subviews.flatMap(collect)
        }
        return window.contentView.map(collect) ?? []
    }

    /// Straight to the first responder, which is where a typed character lands.
    private func press(_ characters: String, code: UInt16, on window: NSWindow) {
        guard let event = keyEvent(characters, code: code, on: window) else { return }
        makeKeyIfNeeded(window)
        window.sendEvent(event)
    }

    /// Re-asserted before every send: `.serialized` orders a suite against itself, not against the
    /// other suites that host a window, and SwiftUI's focus engine only moves in the key window.
    private func makeKeyIfNeeded(_ window: NSWindow) {
        if !window.isKeyWindow {
            window.makeKeyAndOrderFront(nil)
        }
    }

    private func keyEvent(_ characters: String, code: UInt16, on window: NSWindow) -> NSEvent? {
        NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            characters: characters,
            charactersIgnoringModifiers: characters,
            isARepeat: false,
            keyCode: code
        )
    }

    /// Turns the run loop as well as sleeping: focus moves in AppKit's display pass, which a
    /// cooperative sleep alone never reaches.
    private func settles(within turns: Int = 200, _ condition: () -> Bool) async -> Bool {
        for _ in 0..<turns where !condition() {
            turnRunLoop()
            try? await Task.sleep(for: .milliseconds(5))
        }
        return condition()
    }

    /// Deliberately not `async`: turning the run loop is unavailable from an async context.
    private func turnRunLoop() {
        CFRunLoopRunInMode(.defaultMode, 0.005, true)
    }

    /// Offscreen so a run flashes no window, but key: SwiftUI's focus engine only moves in a key
    /// window.
    private func keyWindow(hosting view: some View) -> NSWindow {
        let window = NSWindow(
            contentRect: CGRect(x: -4_000, y: -4_000, width: 1_000, height: 620),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.contentView = NSHostingView(rootView: view)
        window.makeKeyAndOrderFront(nil)
        return window
    }
}
