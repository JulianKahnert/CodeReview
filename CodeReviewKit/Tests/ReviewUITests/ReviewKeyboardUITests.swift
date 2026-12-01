import AppKit
import ComposableArchitecture
import DependenciesTestSupport
import Models
import ReviewAdapterDemo
import SwiftUI
import Testing

@testable import ReviewUI

/// Drives the real view with real key events: `ReviewView`'s keycap table is the one link no
/// `TestStore` can see, and a typo in it would leave every test green. Half a page is only
/// assertable here at all — it moves no state, just the pane.
///
/// Serialized, and every case takes its window down again: SwiftUI's focus engine only moves in
/// a key window, only one window per process can be key, and these cases suspend constantly. Two
/// of them running at once would take that status off each other.
@Suite("Review keyboard", .serialized)
@MainActor
struct ReviewKeyboardUITests {
    /// Several cases build their state directly rather than through `.loaded(_:)`, so the switch
    /// is written off here instead — `MarkAdvanceTests` is the suite that tests it, and a mark
    /// spending an unexpected step of motion would misread as a bug in the case under test.
    init() {
        resetMovesOnAfterMarking()
    }

    @Test("Every bound key reaches the reducer as the motion it stands for")
    func boundKeysDriveTheReview() async throws {
        let store = Store(initialState: .loaded(.mixedChanges)) { ReviewFeature() }
        let window = keyWindow(reviewing: store)
        defer { window.dismiss() }

        // First in tree order and two hunks, so every motion has somewhere to go.
        #expect(store.selectedFileID == "docs/user-stories.md")

        try await claimFocus(of: window, store: store)
        try #require(store.focus == .diff)

        press(.escape, on: window)
        #expect(store.focus == .fileList)

        press(.character("j"), on: window)
        #expect(store.selectedFileID == "README.md")

        press(.character("k"), on: window)
        #expect(store.selectedFileID == "docs/user-stories.md")

        press(.return, on: window)
        #expect(store.focus == .diff)

        press(.character("j"), on: window)
        #expect(store.diff.highlightedHunkID == 1)

        press(.character("k"), on: window)
        #expect(store.diff.highlightedHunkID == 0)

        press(.character("h"), on: window)
        #expect(store.focus == .fileList)
    }

    @Test("Every bound key still reaches the reducer in a window that carries a toolbar")
    func boundKeysSurviveTheToolbar() async throws {
        let store = Store(initialState: .loaded(.mixedChanges)) { ReviewFeature() }
        // The one thing the spike could not measure: a real `NSToolbar` sits in the responder
        // chain ahead of the content, and the app's window has one (ADR-003).
        let window = keyWindow(reviewing: store, toolbar: true)
        defer { window.dismiss() }

        try await claimFocus(of: window, store: store)
        try #require(store.focus == .diff)

        press(.escape, on: window)
        #expect(store.focus == .fileList)

        press(.character("j"), on: window)
        #expect(store.selectedFileID == "README.md")

        // Back to the file with two hunks, so the motion below has somewhere to go.
        press(.character("k"), on: window)
        press(.return, on: window)
        #expect(store.focus == .diff)

        press(.character("j"), on: window)
        #expect(store.diff.highlightedHunkID == 1)

        press(.character("h"), on: window)
        #expect(store.focus == .fileList)
    }

    @Test("A collapsed sidebar column snaps back, and the keys keep arriving")
    func theSidebarColumnComesBack() async throws {
        let store = Store(initialState: .loaded(.mixedChanges)) { ReviewFeature() }
        let window = keyWindow(reviewing: store, toolbar: true)
        defer { window.dismiss() }

        try await claimFocus(of: window, store: store)
        let split = try #require(splitView(in: window))
        let sidebar = try #require(split.arrangedSubviews.first)
        try #require(isSidebarStanding(in: window))

        // The worst case any collapse path can produce — the divider dragged to zero ends here
        // too — asserted through AppKit rather than through the binding a test cannot reach.
        split.setPosition(0, ofDividerAt: 0)
        _ = await settles { isSidebarStanding(in: window) }
        #expect(split.isSubviewCollapsed(sidebar) == false)

        press(.escape, on: window)
        #expect(store.focus == .fileList)
        press(.character("j"), on: window)
        #expect(store.selectedFileID == "README.md")
    }

    @Test("Neither reported sidebar-toggle shortcut collapses the column or costs the keyboard")
    func theSidebarShortcutsDoNothing() async throws {
        let store = Store(initialState: .loaded(.mixedChanges)) { ReviewFeature() }
        let window = keyWindow(reviewing: store, toolbar: true)
        defer { window.dismiss() }

        try await claimFocus(of: window, store: store)
        try #require(isSidebarStanding(in: window))

        // Through `NSApp`, because a key equivalent is answered before the window's own
        // first responder ever sees it.
        for shortcut in [Key.commandControl("s"), .commandOption("s")] {
            pressThroughApplication(shortcut, on: window)
            try await Task.sleep(for: .milliseconds(100))
            #expect(isSidebarStanding(in: window))
        }

        press(.escape, on: window)
        #expect(store.focus == .fileList)
    }

    @Test("j and k step the sub-hunks of a derived split like hunks")
    func motionWalksADerivedSplit() async throws {
        var state = ReviewFeature.State(review: .demoRepository)
        var file = DemoRepository.splitChanges.changedFiles[0]
        file.setViewed(true, ofRun: 0, inHunk: 0)
        state.apply(ChangeSet(files: [file]))
        state.setFocus(.diff)
        let store = Store(initialState: state) { ReviewFeature() }
        let window = keyWindow(reviewing: store)
        defer { window.dismiss() }
        try await awaitKeyboard(in: window)

        // The seam splits the hunk with no key pressed (ADR-009).
        try #require(store.diff.highlightedLocation == DiffFeature.HunkLocation(hunk: 0, run: 0))

        press(.character("j"), on: window)
        #expect(store.diff.highlightedLocation == DiffFeature.HunkLocation(hunk: 0, run: 1))

        press(.character("k"), on: window)
        #expect(store.diff.highlightedLocation == DiffFeature.HunkLocation(hunk: 0, run: 0))
    }

    @Test("l descends into the hunk's lines, j walks them, and esc ascends")
    func lineLayerKeysDriveTheReview() async throws {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: DemoRepository.splitChanges.changedFiles))
        state.setFocus(.diff)
        let store = Store(initialState: state) { ReviewFeature() }
        let window = keyWindow(reviewing: store)
        defer { window.dismiss() }
        try await awaitKeyboard(in: window)

        // The real key path, because the keymap rows are the one link no TestStore sees.
        press(.character("l"), on: window)
        try #require(store.focus == .lines)
        let first = store.diff.lineMode?.cursor

        press(.character("j"), on: window)
        #expect(store.diff.lineMode?.cursor != first)

        // `Space` is the one key AppKit hands to a focused control under Full Keyboard
        // Access (ADR-008), so that it reaches the layer at all is worth a real press.
        #expect(store.state.handles(KeyInput(.space)))

        press(.escape, on: window)
        #expect(store.focus == .diff)
        #expect(store.diff.lineMode == nil)
    }

    @Test("Stepping to a hunk below the fold scrolls it into view", .tags(.hunkMotion))
    func hunkMotionScrollsTheDiff() async throws {
        // Sixteen hunks outgrow the pane, so the last ones need the view to follow — a hunk's body
        // is one text now, with no padding per line, so a dozen of them no longer fill it.
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [changed("Tall.swift", hunks: 16)]))
        state.setFocus(.diff)
        let store = Store(initialState: state) { ReviewFeature() }
        let window = keyWindow(reviewing: store)
        defer { window.dismiss() }
        try await awaitKeyboard(in: window)

        let diff = try #require(scrollViews(in: window).max { $0.frame.width < $1.frame.width })
        let top = diff.contentView.bounds.origin.y
        #expect(diff.documentView.map { $0.bounds.height > diff.bounds.height } == true)

        for _ in 0..<15 {
            press(.character("j"), on: window)
        }
        try await Task.sleep(for: .milliseconds(200))

        #expect(store.diff.highlightedHunkID == 15)
        #expect(diff.contentView.bounds.origin.y > top)
    }

    // Context size moved from `}`/`{` to `DiffContextControls`'s buttons — a
    // keyboard shortcut needing Shift and, on some layouts, Option is not a reliable
    // binding, and a button needs no `NSEvent` gymnastics to verify: `ReviewFeatureTests`
    // covers the reducer's stepping behaviour directly.

    // MARK: - Scrolling a tall hunk

    @Test("Ctrl-j and Ctrl-k scroll the diff by half a page, leaving the highlight alone", .tags(.halfPageScroll))
    func halfPageScrollKeepsTheHighlight() async throws {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [tall("Tall.swift", lines: 200)]))
        state.setFocus(.diff)
        let store = Store(initialState: state) { ReviewFeature() }
        let window = keyWindow(reviewing: store)
        defer { window.dismiss() }

        let diff = try #require(await laidOutDiff(in: window))
        let top = diff.contentView.bounds.origin.y
        let page = diff.contentView.bounds.height
        try #require(diff.documentView.map { $0.bounds.height > 2 * page } == true)

        press(.control("j"), on: window)
        try #require(await settles { diff.contentView.bounds.origin.y > top })

        let scrolled = diff.contentView.bounds.origin.y - top
        #expect(scrolled > page * 0.4 && scrolled < page * 0.6)
        // The reviewer's place in the review is the hunk, and the half page is not a motion.
        #expect(store.diff.highlightedHunkID == 0)

        press(.control("k"), on: window)
        try #require(await settles { abs(diff.contentView.bounds.origin.y - top) < 1 })

        // Nothing above the first line, so the top simply stops.
        press(.control("k"), on: window)
        try await Task.sleep(for: .milliseconds(200))
        #expect(abs(diff.contentView.bounds.origin.y - top) < 1)
        #expect(store.diff.highlightedHunkID == 0)
    }

    @Test("The Control arrows are the same half page, and the bare arrow is still a hunk step")
    func theControlArrowsScrollAndTheBareArrowDoesNot() async throws {
        // Many hunks rather than one tall one: the half page needs somewhere to go *and* the
        // bare arrow needs a next hunk to step to.
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [changed("Tall.swift", hunks: 40)]))
        state.setFocus(.diff)
        let store = Store(initialState: state) { ReviewFeature() }
        let window = keyWindow(reviewing: store)
        defer { window.dismiss() }

        let diff = try #require(await laidOutDiff(in: window))
        let top = diff.contentView.bounds.origin.y
        try #require(diff.documentView.map { $0.bounds.height > 2 * diff.contentView.bounds.height } == true)

        // Control is what separates the two: the same arrow means a hunk without it and half a
        // page with it, which is the whole reason a modifier is part of the key (ADR-008).
        press(.controlArrow(.down), on: window)
        try #require(await settles { diff.contentView.bounds.origin.y > top })
        #expect(store.diff.highlightedHunkID == 0)

        press(.controlArrow(.up), on: window)
        try #require(await settles { abs(diff.contentView.bounds.origin.y - top) < 1 })
        #expect(store.diff.highlightedHunkID == 0)

        // Note for anyone re-running this by hand: `⌃↑`/`⌃↓` are Mission Control and App Exposé
        // in the macOS defaults, so a *live* window may never see them (ADR-008). A synthetic
        // event reaches the view directly, which is why this is assertable here and not by hand.
        press(.character("j"), on: window)
        #expect(store.diff.highlightedHunkID == 1)
    }

    @Test("A hunk that fits the pane cannot be scrolled off it")
    func aShortHunkDoesNotScroll() async throws {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [changed("Short.swift", hunks: 1)]))
        state.setFocus(.diff)
        let store = Store(initialState: state) { ReviewFeature() }
        let window = keyWindow(reviewing: store)
        defer { window.dismiss() }

        let diff = try #require(await laidOutDiff(in: window))
        let top = diff.contentView.bounds.origin.y
        try #require(diff.documentView.map { $0.bounds.height <= diff.contentView.bounds.height } == true)

        press(.control("j"), on: window)
        try await Task.sleep(for: .milliseconds(200))

        #expect(diff.contentView.bounds.origin.y == top)
        #expect(store.diff.highlightedHunkID == 0)
    }

    @Test("A new file starts at its top, however far the last one was scrolled", .tags(.fileMotion))
    func selectingAFileResetsTheScroll() async throws {
        var state = ReviewFeature.State(review: .demoRepository)
        // One hunk each, so `j` crosses out of the tall file rather than moving inside it.
        state.apply(ChangeSet(files: [tall("atall.swift", lines: 200), changed("zbrief.txt", hunks: 1)]))
        state.setFocus(.diff)
        let store = Store(initialState: state) { ReviewFeature() }
        try #require(store.selectedFileID == "atall.swift")
        let window = keyWindow(reviewing: store)
        defer { window.dismiss() }

        let diff = try #require(await laidOutDiff(in: window))
        press(.control("j"), on: window)
        try #require(await settles { diff.contentView.bounds.origin.y > 0 })

        press(.character("j"), on: window)
        try #require(await settles { store.selectedFileID == "zbrief.txt" })

        // The pane keeps one scroll view across files, so what puts the new file at its top is
        // the reveal, not a fresh view starting at zero. Hunk ids restart per file — this is the
        // `h0` → `h0` crossing, the one a row-id change alone would not notice.
        #expect(await settles { diff.contentView.bounds.origin.y == 0 })
        #expect(store.diff.highlightedHunkID == 0)
    }

    @Test("Moving to a hunk brings its first lines on screen, however tall the one before it was", .tags(.hunkReveal))
    func movingToAHunkRevealsItsTop() async throws {
        // Six hunks of identical height, each far taller than the pane: without a reveal the
        // pane stays at the top while the highlight walks off below the fold. Equal heights are
        // what make the expected offset arithmetic rather than a measurement.
        let hunks = 6
        let rows = 40
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [
            ChangedFile(
                path: "a.swift",
                change: .modified,
                diff: .text((0..<hunks).map { index in
                    let start = index * rows + 1
                    return hunk(id: index, covering: start...(start + rows - 1), changing: [start])
                })
            )
        ]))
        state.setFocus(.diff)
        let store = Store(initialState: state) { ReviewFeature() }
        let window = keyWindow(reviewing: store)
        defer { window.dismiss() }

        let diff = try #require(await laidOutDiff(in: window))
        let document = try #require(diff.documentView)
        let hunkHeight = document.bounds.height / CGFloat(hunks)
        // The premise: a hunk does not fit, so "already visible" cannot pass for "revealed".
        try #require(hunkHeight > diff.contentView.bounds.height)
        try #require(diff.contentView.bounds.origin.y == 0)

        // Only the first two: the last hunks cannot reach the top edge because the scroll view
        // clamps at the end of the content, and a clamped offset proves nothing about anchoring.
        for target in 1...2 {
            press(.character("j"), on: window)
            try #require(await settles { store.diff.highlightedHunkID == target })

            let expected = hunkHeight * CGFloat(target)
            // Anchored to the hunk's *top*, which is what puts its opening lines under the
            // reviewer's eyes. Merely "scrolled into view" would land anywhere in the pane —
            // including with the hunk's first lines already above the upper edge. The tolerance
            // is one row: anything looser passes a landing that visibly cuts the hunk's head off.
            let row = hunkHeight / CGFloat(rows + 1)
            #expect(
                await settles { abs(diff.contentView.bounds.origin.y - expected) < row },
                """
                hunk \(target) should sit at the pane's top edge (≈\(expected)), \
                offset was \(diff.contentView.bounds.origin.y); one row is \(row)
                """
            )
        }
    }

    @Test("Every hunk of a long file lands at the top, not just the first few", .tags(.hunkReveal))
    func everyHunkLandsAtTheTop() async throws {
        // Many small hunks in a long file — the real shape of a review, and far more rows than a
        // LazyVStack materialises at once, which is where an id-addressed scroll can go wrong.
        let hunks = 30
        let rows = 8
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [
            ChangedFile(
                path: "a.swift",
                change: .modified,
                diff: .text((0..<hunks).map { index in
                    let start = index * rows + 1
                    return hunk(id: index, covering: start...(start + rows - 1), changing: [start + 1])
                })
            )
        ]))
        state.setFocus(.diff)
        let store = Store(initialState: state) { ReviewFeature() }
        let window = keyWindow(reviewing: store)
        defer { window.dismiss() }

        let diff = try #require(await laidOutDiff(in: window))
        let document = try #require(diff.documentView)
        let hunkHeight = document.bounds.height / CGFloat(hunks)
        let maximum = document.bounds.height - diff.contentView.bounds.height
        var wrong: [String] = []

        for target in 1..<hunks {
            press(.character("j"), on: window)
            guard await settles({ store.diff.highlightedHunkID == target }) else {
                wrong.append("hunk \(target): highlight never arrived")
                continue
            }
            // Clamped once the tail of the file is on screen: the scroll view cannot go past its
            // content, so the top edge is only reachable while there is content left below.
            let expected = min(hunkHeight * CGFloat(target), maximum)
            _ = await settles { abs(diff.contentView.bounds.origin.y - expected) < hunkHeight / 2 }
            let actual = diff.contentView.bounds.origin.y
            if abs(actual - expected) >= hunkHeight / 2 {
                wrong.append("hunk \(target): expected ≈\(Int(expected)), was \(Int(actual))")
            }
        }

        #expect(wrong.isEmpty, "\(wrong.count) of \(hunks - 1) hunks did not land at the top: \(wrong.prefix(6))")
    }

    /// A synthesized trackpad/mouse-wheel scroll — how a reviewer actually moves through a hunk
    /// that outgrows the pane. `⌃j`/`⌃k` is a keyboard convenience over `DiffScroll`'s own
    /// `scrollTo(y:)`, a different path this does not stand in for (see the two tests below).
    private func scrollWheel(_ lines: Int32, on scrollView: NSScrollView, ticks: Int = 40) {
        for _ in 0..<ticks {
            if let cgEvent = CGEvent(
                scrollWheelEvent2Source: nil,
                units: .line,
                wheelCount: 1,
                wheel1: lines,
                wheel2: 0,
                wheel3: 0
            ), let event = NSEvent(cgEvent: cgEvent) {
                scrollView.scrollWheel(with: event)
            }
            turnRunLoop()
        }
    }

    /// Proves the whole view→store leg for real: nothing here sets `topVisibleRowID` by hand, so a
    /// break in the wiring — `PaneLayout.rowID(atContentY:)` fed from `.onScrollGeometryChange` —
    /// would answer with the hunk's first change (line 0) instead of one seeded from where the
    /// pane actually is (issue #85).
    ///
    /// Scrolled by a real wheel event, not `⌃j`: the wheel is how a reviewer moves through a hunk
    /// that outgrows the pane, and it is the only path that proves the report without the pane's
    /// own write having placed it.
    @Test("l seeds the cursor from what is really on screen, and the pane does not move", .tags(.lineCursorScroll))
    func lSeedsFromTheRealScrollPositionAndHoldsThePane() async throws {
        // One hunk, every line changed, far taller than the pane — so scrolling into it always
        // crosses several change lines rather than landing back on the first one by chance.
        let rows = 200
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [
            ChangedFile(
                path: "a.swift",
                change: .modified,
                diff: .text([hunk(id: 0, covering: 1...rows, changing: Set(1...rows))])
            )
        ]))
        state.setFocus(.diff)
        let store = Store(initialState: state) { ReviewFeature() }
        let window = keyWindow(reviewing: store)
        defer { window.dismiss() }

        let diff = try #require(await laidOutDiff(in: window))
        let document = try #require(diff.documentView)
        let page = diff.contentView.bounds.height
        try #require(document.bounds.height > 3 * page)

        scrollWheel(-3, on: diff)
        try #require(await settles { diff.contentView.bounds.origin.y > page })
        try #require(await settles { store.diff.topVisibleRowID != nil })
        let before = diff.contentView.bounds.origin.y
        // Every line is a change, so the row at the pane's own scroll fraction names roughly
        // where the seed should land.
        let approxLineAtTop = Int((before / document.bounds.height) * CGFloat(2 * rows))

        press(.character("l"), on: window)
        try #require(await settles { store.diff.lineMode != nil })

        let cursor = try #require(store.diff.lineMode?.cursor)
        #expect(cursor != 0, "the view→store report never reached the reducer, or never crossed the visibility threshold")
        #expect(
            abs(cursor - approxLineAtTop) < 40,
            "expected a cursor near line \(approxLineAtTop) (the pane's own scroll fraction), got \(cursor)"
        )
        // The line cursor's own reveal is the nearest edge, so a row already on screen must not move the pane.
        #expect(abs(diff.contentView.bounds.origin.y - before) < 1)
    }

    /// The complaint this exists for: in line-mode the pane used to re-anchor on the cursor's row
    /// with every `j`, so the diff slid up under a cursor that never left the top line. An editor
    /// moves the cursor down the page it is showing and scrolls only at the edge (ADR-003).
    @Test("The line cursor walks the visible page, and only the bottom edge scrolls it", .tags(.lineCursorScroll))
    func theLineCursorWalksBeforeThePaneMoves() async throws {
        // One hunk, every line changed, far taller than the pane — so the cursor has many stops
        // inside the first page and many more below it.
        let rows = 200
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [
            ChangedFile(
                path: "a.swift",
                change: .modified,
                diff: .text([hunk(id: 0, covering: 1...rows, changing: Set(1...rows))])
            )
        ]))
        state.setFocus(.diff)
        let store = Store(initialState: state) { ReviewFeature() }
        let window = keyWindow(reviewing: store)
        defer { window.dismiss() }

        let diff = try #require(await laidOutDiff(in: window))
        let document = try #require(diff.documentView)
        let page = diff.contentView.bounds.height
        try #require(document.bounds.height > 3 * page, "the hunk has to outlast the pane")

        press(.character("l"), on: window)
        try #require(await settles { store.focus == .lines })
        _ = await settles { diff.contentView.bounds.origin.y == 0 }
        try #require(diff.contentView.bounds.origin.y == 0, "the layer opens at the top of the hunk")

        // A handful of steps down: every one of them is inside the page already on screen, so the
        // pane has nothing to do. This is the assertion the old behaviour failed on every press.
        for _ in 0..<5 {
            press(.character("j"), on: window)
        }
        _ = await settles { store.diff.lineMode?.cursor == 9 }
        #expect(
            diff.contentView.bounds.origin.y == 0,
            "five cursor steps inside the page moved the pane to \(Int(diff.contentView.bounds.origin.y))"
        )

        // Far enough that the cursor has to be below the fold: now the pane must follow, or the
        // cursor would be off screen.
        for _ in 0..<120 {
            press(.character("j"), on: window)
        }
        _ = await settles { diff.contentView.bounds.origin.y > 0 }
        #expect(
            diff.contentView.bounds.origin.y > 0,
            "the cursor reached the bottom edge and the pane did not follow it"
        )
        // And it followed only as far as it had to: an anchor-to-top reveal would have put the
        // cursor's row on the first line, which is a whole page further down than this.
        #expect(store.focus == .lines)
    }

    @Test("A hunk step after a half page still lands on the hunk's top", .tags(.hunkReveal, .halfPageScroll))
    func aHunkStepAfterAHalfPageStillReveals() async throws {
        let hunks = 8
        let rows = 40
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [
            ChangedFile(
                path: "a.swift",
                change: .modified,
                diff: .text((0..<hunks).map { index in
                    let start = index * rows + 1
                    return hunk(id: index, covering: start...(start + rows - 1), changing: [start + 1])
                })
            )
        ]))
        state.setFocus(.diff)
        let store = Store(initialState: state) { ReviewFeature() }
        let window = keyWindow(reviewing: store)
        defer { window.dismiss() }

        let diff = try #require(await laidOutDiff(in: window))
        let document = try #require(diff.documentView)
        let hunkHeight = document.bounds.height / CGFloat(hunks)

        // Scrolled the way a trackpad scrolls — through AppKit, not through the pane's own
        // binding. That is the case a half page cannot stand in for: the scroll view now holds a
        // position nobody in SwiftUI asked for, and the highlight has not moved with it.
        diff.contentView.scroll(to: NSPoint(x: 0, y: hunkHeight * 3))
        diff.reflectScrolledClipView(diff.contentView)
        try #require(await settles { diff.contentView.bounds.origin.y > hunkHeight * 2 })
        try #require(store.diff.highlightedHunkID == 0)

        press(.character("j"), on: window)
        try #require(await settles { store.diff.highlightedHunkID == 1 })

        let expected = hunkHeight
        _ = await settles { abs(diff.contentView.bounds.origin.y - expected) < hunkHeight / 4 }
        #expect(
            abs(diff.contentView.bounds.origin.y - expected) < hunkHeight / 4,
            "after a half page, hunk 1 should still sit at the top (≈\(Int(expected))), was \(Int(diff.contentView.bounds.origin.y))"
        )
    }

    @Test("Folding a hunk leaves its banner as the pane's top line", .tags(.hunkReveal, .manualFold))
    func foldingLeavesTheBannerOnTop() async throws {
        let hunks = 6
        let rows = 40
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [
            ChangedFile(
                path: "a.swift",
                change: .modified,
                diff: .text((0..<hunks).map { index in
                    let start = index * rows + 1
                    return hunk(id: index, covering: start...(start + rows - 1), changing: [start + 1])
                })
            )
        ]))
        state.setFocus(.diff)
        let store = Store(initialState: state) { ReviewFeature() }
        let window = keyWindow(reviewing: store)
        defer { window.dismiss() }

        let diff = try #require(await laidOutDiff(in: window))

        // One hunk, as the pane itself measures it: the step to the second hunk parks the first one
        // exactly above the top edge. `documentView.bounds.height / hunks` is no substitute — that
        // height is a lazy stack's estimate and it is revised as rows come on screen.
        press(.character("j"), on: window)
        try #require(await settles { store.diff.highlightedHunkID == 1 })
        try #require(await settles { diff.contentView.bounds.origin.y > 0 })
        let hunkHeight = diff.contentView.bounds.origin.y

        // A hunk in the middle, so there is content below it to scroll under — the last one could
        // never reach the top edge whatever the fold did, and would prove nothing.
        let target = 2
        press(.character("j"), on: window)
        try #require(await settles { store.diff.highlightedHunkID == target })
        try #require(await settles { abs(diff.contentView.bounds.origin.y - hunkHeight * CGFloat(target)) < 4 })

        // Scrolled away by hand, so the fold is not being asked to keep a banner that is already
        // in place: the pane is somewhere else entirely when the lines come out from under it.
        diff.contentView.scroll(to: NSPoint(x: 0, y: hunkHeight * CGFloat(target) + 300))
        diff.reflectScrolledClipView(diff.contentView)
        try #require(await settles { diff.contentView.bounds.origin.y > hunkHeight * CGFloat(target) + 200 })

        // `Enter` folds without touching the mark, so this is the fold alone.
        press(.return, on: window)
        try #require(await settles { store.diff.collapsedHunkIDs.contains(target) })

        // The banner is the line that stays, and it has to be the pane's first row. Its offset is
        // unchanged by the fold: everything above it kept its height, only its own lines went.
        let expected = hunkHeight * CGFloat(target)
        _ = await settles { abs(diff.contentView.bounds.origin.y - expected) < hunkHeight / 8 }
        let offset = diff.contentView.bounds.origin.y
        #expect(
            abs(offset - expected) < hunkHeight / 8,
            "after folding, the banner should be the top line (≈\(Int(expected))), offset was \(Int(offset))"
        )
    }

    @Test("Marking a hunk folds it and leaves its banner on top, like folding does", .tags(.hunkReveal, .hunkMark))
    func markingFoldsAndKeepsTheBannerOnTop() async throws {
        let hunks = 6
        let rows = 40
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [
            ChangedFile(
                path: "a.swift",
                change: .modified,
                diff: .text((0..<hunks).map { index in
                    let start = index * rows + 1
                    return hunk(id: index, covering: start...(start + rows - 1), changing: [start + 1])
                })
            )
        ]))
        state.setFocus(.diff)
        // `Space` is a write, so the seam has to answer it (ADR-009).
        let store = marking(state)
        let window = keyWindow(reviewing: store)
        defer { window.dismiss() }

        let diff = try #require(await laidOutDiff(in: window))
        let document = try #require(diff.documentView)
        let hunkHeight = document.bounds.height / CGFloat(hunks)

        let target = 2
        for _ in 1...target {
            press(.character("j"), on: window)
        }
        try #require(await settles { store.diff.highlightedHunkID == target })

        // Marking is the fold a reviewer actually performs, over and over — and it is the one
        // that moves the pane under them, because the highlight stays exactly where it was.
        press(.character(" "), on: window)
        try #require(await settles { store.diff.collapsedHunkIDs.contains(target) })

        let expected = hunkHeight * CGFloat(target)
        _ = await settles { abs(diff.contentView.bounds.origin.y - expected) < hunkHeight / 8 }
        #expect(
            abs(diff.contentView.bounds.origin.y - expected) < hunkHeight / 8,
            "after marking, the banner should be the top line (≈\(Int(expected))), offset was \(Int(diff.contentView.bounds.origin.y))"
        )
    }

    @Test("Half a page, three times, walks three half pages down one long hunk", .tags(.halfPageScroll))
    func repeatedHalfPagesKeepMoving() async throws {
        var state = ReviewFeature.State(review: .demoRepository)
        // One hunk, far taller than several pages, so every step has somewhere to go and no
        // hunk boundary can be doing the work.
        state.apply(ChangeSet(files: [tall("Tall.swift", lines: 400)]))
        state.setFocus(.diff)
        let store = Store(initialState: state) { ReviewFeature() }
        let window = keyWindow(reviewing: store)
        defer { window.dismiss() }

        let diff = try #require(await laidOutDiff(in: window))
        let page = diff.contentView.bounds.height
        let document = try #require(diff.documentView)
        try #require(document.bounds.height > 4 * page, "the hunk has to outlast four half pages")

        // Pressed in a row, the way a reviewer actually holds a key down — *not* waiting for each
        // scroll to land first. Every press has to count from where the last one is going, not
        // from the offset the pane has caught up to reporting.
        let start = diff.contentView.bounds.origin.y
        for _ in 1...3 {
            press(.control("j"), on: window)
        }
        let expected = start + page * 1.5
        _ = await settles { abs(diff.contentView.bounds.origin.y - expected) < page * 0.3 }
        let landed = diff.contentView.bounds.origin.y

        #expect(
            abs(landed - expected) < page * 0.3,
            "three half pages should be \(Int(expected)), landed at \(Int(landed)) — a page is \(Int(page))"
        )
        #expect(store.diff.highlightedHunkID == 0, "the half page is not a motion; the highlight stays")
    }

    /// The same five presses, arriving the two ways a keyboard sends them, and both have to end on
    /// the banner. **Together**, in one update, the reveal and the half pages compete for the
    /// pane's one scroll position and the presses used to be dropped. **One at a time**, the lazy
    /// stack re-measures rows between them, which nudges the pane off the row the reveal put at
    /// the top — a couple of rows on a real file, and the marked hunk is gone off the top edge.
    @Test(
        "Marking deep inside a big hunk brings its banner to the top, not the next hunk's middle",
        .tags(.hunkReveal, .hunkMark),
        arguments: [false, true]
    )
    func markingDeepInsideAHunkRevealsItsBanner(pressByPress: Bool) async throws {
        // Two hunks already viewed and therefore folded, then a very big one to work inside, then
        // another big one below it — the shape a review is in halfway down a long file.
        let big = 250
        var state = ReviewFeature.State(review: .demoRepository)
        var file = ChangedFile(
            path: "a.swift",
            change: .modified,
            diff: .text([
                hunk(id: 0, covering: 1...6, changing: [2]),
                hunk(id: 1, covering: 20...25, changing: [21]),
                hunk(id: 2, covering: 100...(99 + big), changing: [101]),
                hunk(id: 3, covering: 300...(299 + big), changing: [301])
            ])
        )
        file.setViewed(true, ofHunk: 0)
        file.setViewed(true, ofHunk: 1)
        state.apply(ChangeSet(files: [file]))
        state.setFocus(.diff)
        let store = marking(state)
        let window = keyWindow(reviewing: store)
        defer { window.dismiss() }

        let diff = try #require(await laidOutDiff(in: window))
        let page = diff.contentView.bounds.height

        // The step to the second hunk parks exactly one folded banner above the top edge, which is
        // the pane's unit for everything below: the landing has to be counted in rows, not in
        // fractions of a page, or two rows of overshoot pass for a hit.
        press(.character("j"), on: window)
        try #require(await settles { store.diff.highlightedHunkID == 1 })
        try #require(await settles { diff.contentView.bounds.origin.y > 0 })
        let banner = diff.contentView.bounds.origin.y

        // Onto the big hunk, then three half pages deep into it — the pane is now a long way from
        // that hunk's banner, which is exactly the distance the fold has to undo.
        press(.character("j"), on: window)
        try #require(await settles { store.diff.highlightedHunkID == 2 })
        if pressByPress {
            try #require(await settles { abs(diff.contentView.bounds.origin.y - 2 * banner) < 1 })
        }
        for _ in 1...3 {
            let before = diff.contentView.bounds.origin.y
            press(.control("j"), on: window)
            if pressByPress {
                _ = await settles { diff.contentView.bounds.origin.y > before + 1 }
            }
        }
        _ = await settles { diff.contentView.bounds.origin.y > page }
        // The first symptom, and the one the visible fault is downstream of: the presses have to
        // move the pane, and a step in the same update is not allowed to swallow them.
        #expect(
            diff.contentView.bounds.origin.y > page,
            "three half pages moved the pane to \(Int(diff.contentView.bounds.origin.y)) of a \(Int(page)) page, aiming at \(store.diff.scrollTarget ?? "nothing")"
        )

        press(.character(" "), on: window)
        try #require(await settles { store.diff.collapsedHunkIDs.contains(2) })
        // Back up out of the half pages first: still a page down means the fold never brought the
        // pane home at all, and there would be nothing worth measuring the landing against.
        try #require(await settles { diff.contentView.bounds.origin.y < page })
        let landed = diff.contentView.bounds.origin.y

        // Where hunk 2's banner *is* — asked of the pane, in the layout the fold left behind, by
        // stepping off the hunk and back onto it. `2 * banner` cannot answer it: hunk 0's banner
        // never comes on screen, so its height is a lazy stack's estimate, and folding 250 rows out
        // from under the pane revises that estimate.
        press(.character("k"), on: window)
        try #require(await settles { store.diff.highlightedHunkID == 1 })
        try #require(await settles { diff.contentView.bounds.origin.y < landed })
        let steppedAway = diff.contentView.bounds.origin.y
        press(.character("j"), on: window)
        try #require(await settles { store.diff.highlightedHunkID == 2 })
        try #require(await settles { diff.contentView.bounds.origin.y > steppedAway })
        let bannerTop = diff.contentView.bounds.origin.y

        // Two folded banners stand above it, so the marked hunk's own banner is the pane's first
        // line — exactly, not thereabouts. One row lower is the next hunk's banner on top; two is
        // its first line of content, with the hunk just marked gone off the top edge.
        #expect(
            abs(landed - bannerTop) < 1,
            """
            after marking, hunk 2's banner should be the pane's first line (\(Int(bannerTop))), \
            offset was \(Int(landed)) — one banner is \(Int(bannerTop - steppedAway))
            """
        )
    }

    // MARK: - Insert mode (ADR-010)
    // No ⌘Z case here: `window.sendEvent` bypasses the menu bar's key-equivalent path,
    // so Edit ▸ Undo's two-tier dispatch is a named manual check on a real run.

    @Test("Typing in insert mode lands in the editor, never in the review")
    func insertModeCapturesTyping() async throws {
        let store = withDependencies {
            $0.reviewAdapter = .demo(.mixedChanges)
        } operation: {
            Store(initialState: .loaded(.mixedChanges)) { ReviewFeature() }
        }
        let window = keyWindow(reviewing: store)
        defer { window.dismiss() }

        try await claimFocus(of: window, store: store)
        try #require(store.focus == .diff)
        let highlighted = store.diff.highlightedHunkID

        press(.character("i"), on: window)
        try #require(await settles { store.focus == .insert })
        let original = try #require(store.diff.editor.session?.buffer)
        // The editor claims first responder a layout pass after it appears; typing
        // before that would land on the surface the review keys live on.
        try #require(await settles { window.firstResponder is NSTextView })

        for _ in 0..<3 {
            press(.character("j"), on: window)
        }
        // The editor reports what was typed on the next update pass rather than from inside the
        // keystroke, so the buffer is read once the round trip has landed.
        try #require(await settles { store.diff.editor.session?.buffer.contains("jjj") == true })

        let buffer = try #require(store.diff.editor.session?.buffer)
        #expect(buffer.count == original.count + 3)
        #expect(buffer.contains("jjj"))
        #expect(store.diff.highlightedHunkID == highlighted)
        #expect(store.focus == .insert)
    }

    /// The step-6 pitfall named in the plan: `HunkEditor` is a focused `TextEditor` with
    /// `.scrollDisabled(true)` inside the pane's own `ScrollView`, and AppKit's own
    /// scroll-to-caret behaviour on first responder is not this app's to configure — only a real
    /// window proves it does not fight the nearest-edge reveal (ADR-003, issue #85).
    @Test("i opens with the caret already on screen, seeded from where the pane really is", .tags(.lineAnchoredEdit))
    func iOpensOnScreenFromTheRealScrollPosition() async throws {
        // Far taller than the pane, so the whole hunk becoming one editor view is the case the
        // pitfall is about — a short hunk's editor is trivially already on screen either way.
        let rows = 200
        let file = ChangedFile(
            path: "a.swift",
            change: .modified,
            diff: .text([hunk(id: 0, covering: 1...rows, changing: Set(1...rows))])
        )
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [file]))
        state.setFocus(.diff)
        let store = withDependencies {
            $0.reviewAdapter = .reading([file])
        } operation: {
            Store(initialState: state) { ReviewFeature() }
        }
        let window = keyWindow(reviewing: store)
        defer { window.dismiss() }

        let diff = try #require(await laidOutDiff(in: window))
        let page = diff.contentView.bounds.height
        try #require(diff.documentView.map { $0.bounds.height > 3 * page } == true)

        scrollWheel(-3, on: diff)
        try #require(await settles { diff.contentView.bounds.origin.y > page })
        try #require(await settles { store.diff.topVisibleRowID != nil })
        let before = diff.contentView.bounds.origin.y

        press(.character("i"), on: window)
        try #require(await settles { store.focus == .insert })
        // The editor claims the keyboard once its `NSTextView` is laid out, which only happens
        // once the lazy stack has realised its row — i.e. once it is actually on screen. Under
        // the runner's window contention the claim can be recorded and never installed — the
        // same shape the review's own keyboard reclaim takes, here on the editor — and no wait ends it. A
        // reviewer's answer is leaving and re-entering the session; so is this test's.
        var entries = 0
        while !(window.firstResponder is NSTextView), entries < 5 {
            entries += 1
            for _ in 0..<100 where !(window.firstResponder is NSTextView) {
                if !window.isKeyWindow {
                    window.makeKeyAndOrderFront(nil)
                }
                turnRunLoop()
                try await Task.sleep(for: .milliseconds(15))
            }
            if window.firstResponder is NSTextView { break }
            store.send(.keyPressed(KeyInput(.escape)))
            _ = await settles { store.focus != .insert }
            press(.character("i"), on: window)
            _ = await settles { store.focus == .insert }
        }
        try #require(window.firstResponder is NSTextView)

        let cursorLine = try #require(store.diff.editor.session?.cursorLine)
        #expect(cursorLine > 5, "expected the caret seeded well past the hunk's first line, got \(cursorLine)")
        // Known issue, found by this test: `diffReveal` asks correctly for `.nearestEdge`, but
        // SwiftUI re-aims on its own once the tall, previously-unmeasured editor row is measured.
        withKnownIssue("A tall hunk's editor still jumps the pane to its own top edge (issue #85)") {
            #expect(abs(diff.contentView.bounds.origin.y - before) < 1)
        }
    }

    @Test("Esc unwinds one layer at a time: insert, then the diff, then the file list", .tags(.paneFocus))
    func escapeUnwindsAllThreeLayers() async throws {
        let store = withDependencies {
            $0.reviewAdapter = .demo(.mixedChanges)
        } operation: {
            Store(initialState: .loaded(.mixedChanges)) { ReviewFeature() }
        }
        let window = keyWindow(reviewing: store)
        defer { window.dismiss() }

        try await claimFocus(of: window, store: store)
        try #require(store.focus == .diff)

        press(.character("i"), on: window)
        try #require(await settles { store.focus == .insert })
        try #require(await settles { window.firstResponder is NSTextView })

        // The `cancelOperation:` trap: an untouched NSTextView spends Esc on its completion
        // popup instead of handing it to the reducer. Nothing was typed, so the discard the press now
        // stands for and the commit it used to are the same empty answer (ADR-010).
        press(.escape, on: window)
        try #require(await settles { store.focus == .diff })
        #expect(store.diff.editor.session == nil)

        // The second Esc proves the handback: it only reaches the review surface if
        // the keyboard came home when the editor was torn down.
        try #require(await settles {
            press(.escape, on: window)
            return store.focus == .fileList
        })
    }

    @Test("⌘⏎ writes the buffer from inside the editor", .tags(.editSession))
    func theSaveKeyCommitsFromInsideTheEditor() async throws {
        let edits = LockIsolated<[FileEdit]>([])
        let store = editing(edits)
        let window = keyWindow(reviewing: store)
        defer { window.dismiss() }

        let editor = try await typing("edited", in: window, store: store)
        #expect(editor.string.hasPrefix("edited"))

        // A modified key never reaches `cancelOperation(_:)`, so the commit has to come out through
        // the key-equivalent pass — the one `NSApplication` runs before `keyDown:` (ADR-010).
        pressKeyEquivalent(.command("\r"), on: window)
        #expect(await settles { edits.value.count == 1 })
        #expect(edits.value.first?.replacement.first?.hasPrefix("edited") == true)
        #expect(store.diff.editor.session == nil)
        #expect(store.focus == .diff)
    }

    @Test("Esc throws the typed buffer away, and the file is never written", .tags(.editSession))
    func escapeDiscardsFromInsideTheEditor() async throws {
        let edits = LockIsolated<[FileEdit]>([])
        let store = editing(edits)
        let window = keyWindow(reviewing: store)
        defer { window.dismiss() }

        _ = try await typing("thrown away", in: window, store: store)

        press(.escape, on: window)
        #expect(await settles { store.diff.editor.session == nil })
        // Long enough for a write to have left, if the press had started one.
        try await Task.sleep(for: .milliseconds(200))
        #expect(edits.value.isEmpty)
        #expect(store.focus == .diff)
    }

    /// A live review whose seam takes an edit and records it.
    private func editing(_ edits: LockIsolated<[FileEdit]>) -> StoreOf<ReviewFeature> {
        withDependencies {
            $0.reviewAdapter = .editing(
                rereads: LockIsolated([]),
                edits: edits,
                reading: DemoRepository.mixedChanges.changedFiles(at: .default)
            )
        } operation: {
            Store(initialState: .loaded(.mixedChanges)) { ReviewFeature() }
        }
    }

    /// An insert session with `text` typed into it through the text view itself, which is where a
    /// reviewer's characters land: the session's own buffer is what the two exits then act on.
    private func typing(
        _ text: String,
        in window: NSWindow,
        store: StoreOf<ReviewFeature>
    ) async throws -> NSTextView {
        try await claimFocus(of: window, store: store)
        try #require(store.focus == .diff)

        press(.character("i"), on: window)
        try #require(await settles { store.focus == .insert })
        try #require(await settles { window.firstResponder is NSTextView })
        let editor = try #require(window.firstResponder as? NSTextView)
        editor.insertText(text, replacementRange: NSRange(location: 0, length: 0))
        try #require(await settles { store.diff.editor.session?.buffer.hasPrefix(text) == true })
        return editor
    }

    @Test("An arrow key moves the caret in insert; only Esc leaves the session")
    func arrowsDoNotLeaveInsert() async throws {
        let store = withDependencies {
            $0.reviewAdapter = .demo(.mixedChanges)
        } operation: {
            Store(initialState: .loaded(.mixedChanges)) { ReviewFeature() }
        }
        let window = keyWindow(reviewing: store)
        defer { window.dismiss() }

        try await claimFocus(of: window, store: store)
        press(.character("i"), on: window)
        try #require(await settles { store.focus == .insert })
        try #require(await settles { window.firstResponder is NSTextView })

        // `←`/`h` used to commit and exit through the `ascend` binding; in insert they must reach
        // the text view instead, so the session survives and only `Esc` ends it (ADR-010).
        press(.leftArrow, on: window)
        press(.character("h"), on: window)
        #expect(store.focus == .insert)
        #expect(store.diff.editor.session != nil)
    }

    @Test("t opens the session with the marker line, through the real event path", .tags(.reviewTodo))
    func tOpensATodoSession() async throws {
        let store = withDependencies {
            $0.reviewAdapter = .demo(.mixedChanges)
        } operation: {
            Store(initialState: .loaded(.mixedChanges)) { ReviewFeature() }
        }
        let window = keyWindow(reviewing: store)
        defer { window.dismiss() }

        try await claimFocus(of: window, store: store)
        try #require(store.focus == .diff)

        press(.character("t"), on: window)
        #expect(await settles { store.focus == .insert })
        let session = try #require(store.diff.editor.session)
        #expect(session.markerLineIndex != nil)
        #expect(session.buffer.contains(EditSession.todoMarker))
    }

    // MARK: - Recording judgment

    @Test("Space marks the highlighted hunk in the diff and the whole file in the file list")
    func spaceMarksInBothPanes() async throws {
        let store = marking(.loaded(.mixedChanges))
        let window = keyWindow(reviewing: store)
        defer { window.dismiss() }

        // Two hunks, so marking one leaves the file unfinished.
        try #require(store.selectedFileID == "docs/user-stories.md")
        try await claimFocus(of: window, store: store)
        try #require(store.focus == .diff)

        // The one binding that genuinely needs a real event: Space is the key AppKit hands to a
        // focused control under Full Keyboard Access, so a `TestStore` proves nothing here.
        press(.character(" "), on: window)
        #expect(await settles { store.diff.viewedHunkIDs == [0] })
        #expect(store.diff.highlightedHunkID == 0)

        press(.escape, on: window)
        try #require(store.focus == .fileList)

        press(.character(" "), on: window)
        #expect(await settles { store.fileTree.viewedFileIDs == ["docs/user-stories.md"] })
        #expect(store.diff.viewedHunkIDs == [0, 1])
    }

    @Test("l opens a file that collapsed itself, and leaves it marked")
    func descendExpandsACollapsedFile() async throws {
        let store = Store(initialState: .loaded(.mixedChanges, marks: .firstFileViewed)) { ReviewFeature() }
        let window = keyWindow(reviewing: store)
        defer { window.dismiss() }

        try #require(store.diff.isSelectedFileCollapsed)
        try await claimFocus(of: window, store: store)
        try #require(store.focus == .diff)

        // `l` claimed focus; one more layer inwards is the collapsed file's content.
        press(.character("l"), on: window)
        #expect(store.diff.isSelectedFileCollapsed == false)
        #expect(store.fileTree.viewedFileIDs == ["docs/user-stories.md"])
    }

    @Test("Enter on the diff folds the highlighted hunk without marking it")
    func returnFoldsAnUnmarkedHunk() async throws {
        let store = Store(initialState: .loaded(.mixedChanges)) { ReviewFeature() }
        let window = keyWindow(reviewing: store)
        defer { window.dismiss() }

        try await claimFocus(of: window, store: store)
        try #require(store.focus == .diff)
        let hunk = try #require(store.diff.highlightedHunkID)
        try #require(store.diff.collapsedHunkIDs.contains(hunk) == false)
        try #require(store.diff.viewedHunkIDs.isEmpty)

        press(.return, on: window)
        #expect(store.diff.collapsedHunkIDs.contains(hunk))
        // Folding is not marking: the hunk stays unviewed.
        #expect(store.diff.viewedHunkIDs.isEmpty)

        press(.return, on: window)
        #expect(store.diff.collapsedHunkIDs.contains(hunk) == false)
    }

    @Test("Enter un-folds a marked hunk without clearing its mark")
    func returnUnfoldsAMarkedHunk() async throws {
        let store = marking(.loaded(.mixedChanges))
        let window = keyWindow(reviewing: store)
        defer { window.dismiss() }

        try await claimFocus(of: window, store: store)
        try #require(store.focus == .diff)
        let hunk = try #require(store.diff.highlightedHunkID)

        // A marked hunk folds to its banner; `Enter` shows its lines again.
        press(.character(" "), on: window)
        try #require(await settles { store.diff.viewedHunkIDs.contains(hunk) })
        try #require(store.diff.collapsedHunkIDs.contains(hunk))

        press(.return, on: window)
        #expect(store.diff.collapsedHunkIDs.contains(hunk) == false)
        #expect(store.diff.viewedHunkIDs.contains(hunk))
    }

    @Test("Space still folds after Enter un-folded the marked hunk")
    func spaceReassertsTheFoldAfterEnter() async throws {
        let store = marking(.loaded(.mixedChanges))
        let window = keyWindow(reviewing: store)
        defer { window.dismiss() }

        try await claimFocus(of: window, store: store)
        try #require(store.focus == .diff)
        let hunk = try #require(store.diff.highlightedHunkID)

        // Mark it (folds), then peek at it with `Enter` (un-folds, mark kept).
        press(.character(" "), on: window)
        try #require(await settles { store.diff.viewedHunkIDs.contains(hunk) })
        press(.return, on: window)
        try #require(store.diff.collapsedHunkIDs.contains(hunk) == false)

        // Un-mark, then mark again: the manual override is gone, so the mark folds it.
        press(.character(" "), on: window)
        try #require(await settles { !store.diff.viewedHunkIDs.contains(hunk) })
        #expect(store.diff.collapsedHunkIDs.contains(hunk) == false)
        press(.character(" "), on: window)
        #expect(await settles { store.diff.viewedHunkIDs.contains(hunk) })
        #expect(store.diff.collapsedHunkIDs.contains(hunk))
    }

    // MARK: - Taking the keyboard back

    @Test("A review that appeared in a window that was not key still takes the keyboard",
          .tags(.keyboardReclaim))
    func theKeyboardIsClaimedWhenTheWindowBecomesKeyLater() async throws {
        let store = Store(initialState: .loaded(.mixedChanges)) { ReviewFeature() }
        // Ordered front but *not* key: a window opened while the app is in the background, and a
        // second review opened behind the one in front. The claim in
        // `onAppear` happens here, with no key window to claim in.
        let window = NSWindow(
            contentRect: CGRect(x: -4_000, y: -4_000, width: 1_000, height: 620),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.contentView = NSHostingView(rootView: ReviewView(store: store))
        window.orderFront(nil)
        defer { window.dismiss() }
        try await Task.sleep(for: .milliseconds(400))

        window.makeKeyAndOrderFront(nil)
        try await awaitKeyboard(in: window)

        press(.character("j"), on: window)
        #expect(
            store.selectedFileID == "README.md",
            "the review answered no key — first responder is \(String(describing: window.firstResponder))"
        )
    }

    @Test("A review whose keyboard was taken inside its own window takes it straight back",
          .tags(.keyboardReclaim))
    func theKeyboardComesBackWithoutAWindowChange() async throws {
        let store = Store(initialState: .loaded(.mixedChanges)) { ReviewFeature() }
        let window = keyWindow(reviewing: store)
        defer { window.dismiss() }
        try await claimFocus(of: window, store: store)

        press(.character("j"), on: window)
        try #require(store.diff.highlightedHunkID == 1, "the review has the keyboard to begin with")

        // What a click on a button in the window does — a hint-bar chip, a context control, a
        // panel that came and went: first responder moves and the window stays key, so nothing
        // about the window changes to prompt SwiftUI to put it back.
        window.makeFirstResponder(nil)
        try await Task.sleep(for: .milliseconds(300))

        press(.character("k"), on: window)
        #expect(
            store.diff.highlightedHunkID == 0,
            "the review answered no key — first responder is \(String(describing: window.firstResponder))"
        )
    }

    @Test("A review that lost its window's key status takes the keyboard back without a click",
          .tags(.keyboardReclaim))
    func theKeyboardComesBackWithTheWindow() async throws {
        let store = Store(initialState: .loaded(.mixedChanges)) { ReviewFeature() }
        let window = keyWindow(reviewing: store)
        defer { window.dismiss() }
        try await claimFocus(of: window, store: store)

        press(.character("j"), on: window)
        try #require(store.diff.highlightedHunkID == 1, "the review has the keyboard to begin with")

        // What a panel, a sheet or the editor leaves behind: something else held the keyboard,
        // and the review's own `@FocusState` still says it has it — so writing that flag again
        // is a no-op and nothing re-claims.
        window.makeFirstResponder(nil)
        try await Task.sleep(for: .milliseconds(100))

        // What a panel, a second review's window or ⌘` does: key status goes
        // somewhere else and comes back, with nobody clicking into the pane in between.
        let other = NSWindow(
            contentRect: CGRect(x: -4_000, y: -4_000, width: 200, height: 200),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        other.makeKeyAndOrderFront(nil)
        try await Task.sleep(for: .milliseconds(200))
        window.makeKeyAndOrderFront(nil)
        other.dismiss()
        try await Task.sleep(for: .milliseconds(300))

        press(.character("k"), on: window)
        #expect(
            store.diff.highlightedHunkID == 0,
            "after the window became key again the review answered no key — first responder is \(String(describing: window.firstResponder))"
        )
    }

    @Test("A review opened from a chooser row takes the keyboard, with no click into the pane",
          .tags(.keyboardReclaim), .dependencies)
    func theKeyboardFollowsARowOpenedFromTheChooser() async throws {
        let repository = URL(filePath: "/demo/chosen", directoryHint: .isDirectory)
        emptyTheChooser(with: [recorded(repository)])
        let store = withDependencies {
            $0.workingTreeGrants = .scripted()
            $0.reviewAdapter = .demo(.mixedChanges)
            $0.reviewRequests.reviewRequests = { [] }
            $0.reviewRequests.ownPullRequests = { [] }
            $0.gitHubTokenStore = .noToken
            $0.date = .constant(openedAt)
            $0.mcpBridge = .previewValue
        } operation: {
            Store(initialState: AppFeature.State()) { AppFeature() }
        }
        let window = keyWindow(hosting: AppView(store: store))
        defer { window.dismiss() }

        var table: NSTableView?
        _ = await settles {
            table = tableViews(in: window).first
            return table != nil
        }
        let list = try #require(table, "the chooser's list never appeared")
        window.makeFirstResponder(list)
        try #require(
            await settles { window.firstResponder is NSTableView },
            "FR=\(String(describing: window.firstResponder))"
        )

        // `↓` selects the row and `↩` opens it through the `List`'s own `onSubmit` — the path a
        // reviewer takes, and the only one that runs the view's open closure.
        press(.arrow(.down), on: window)
        _ = await settles { list.selectedRow >= 0 }
        press(.return, on: window)
        try #require(
            await settles { store.review?.files.isEmpty == false },
            "the row never opened a review — selected row \(list.selectedRow) of \(list.numberOfRows)"
        )
        // The review's two panes are on screen, and the claim its `onAppear` makes has had the
        // same beat to land that the guards above give it.
        try #require(await settles { scrollViews(in: window).count >= 2 }, "the review pane never rendered")

        press(.character("j"), on: window)
        #expect(
            store.review?.selectedFileID == "README.md",
            "the review answered no key — first responder is \(String(describing: window.firstResponder))"
        )
    }

    @Test("A row that refuses to open leaves the chooser's list holding the keyboard",
          .tags(.keyboardReclaim), .dependencies)
    func theChooserKeepsTheKeyboardWhenARowRefuses() async throws {
        // Two rows, so the refusal leaves a list on screen rather than the empty state. Both sit on
        // a volume that is not mounted — offered by the chooser's sweep but impossible to open.
        let unplugged = URL(filePath: "/Volumes/NoSuchVolumeForTests/one", directoryHint: .isDirectory)
        let alsoUnplugged = URL(filePath: "/Volumes/NoSuchVolumeForTests/two", directoryHint: .isDirectory)
        emptyTheChooser(with: [recorded(unplugged), recorded(alsoUnplugged)])
        let store = withDependencies {
            // The row is offered — the chooser keeps a row whose volume is not mounted — and
            // refuses once it is picked, the one path where the chooser stays on screen.
            $0.workingTreeGrants = .scripted(resolves: false)
            $0.reviewAdapter = .demo(.mixedChanges)
            $0.reviewRequests.reviewRequests = { [] }
            $0.reviewRequests.ownPullRequests = { [] }
            $0.gitHubTokenStore = .noToken
            $0.date = .constant(openedAt)
            $0.mcpBridge = .previewValue
        } operation: {
            Store(initialState: AppFeature.State()) { AppFeature() }
        }
        let window = keyWindow(hosting: AppView(store: store))
        defer { window.dismiss() }

        var table: NSTableView?
        _ = await settles {
            table = tableViews(in: window).first
            return table != nil
        }
        let list = try #require(table, "the chooser's list never appeared")
        window.makeFirstResponder(list)
        try #require(await settles { window.firstResponder is NSTableView })

        press(.arrow(.down), on: window)
        _ = await settles { list.selectedRow >= 0 }
        press(.return, on: window)
        try #require(
            await settles { store.launch.launchFailure != nil },
            "the row was expected to refuse"
        )
        #expect(store.review == nil, "no review installed, so nothing else can hold the keyboard")

        // Letting go is for handing over to a review. When none arrives, the list keeps the
        // keyboard rather than leaving the reviewer to click back into it.
        #expect(
            await settles { window.firstResponder is NSTableView },
            "the chooser was left with no keyboard — first responder is \(String(describing: window.firstResponder))"
        )
    }

    // MARK: - The shortcuts layer (ADR-008)

    @Test("? puts the shortcuts up, and the review underneath goes inert", .tags(.helpOverlay))
    func theOverlayTakesEveryKeyOutOfTheReview() async throws {
        // A diff taller than its pane, so the half page has somewhere to go: the claim that
        // it does *not* move would be vacuous on content that already fits.
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [tall("Tall.swift", lines: 200)]))
        state.setFocus(.diff)
        let store = Store(initialState: state) { ReviewFeature() }
        let window = keyWindow(reviewing: store)
        defer { window.dismiss() }

        let diff = try #require(await laidOutDiff(in: window))
        let top = diff.contentView.bounds.origin.y
        try #require(diff.documentView.map { $0.bounds.height > 2 * diff.contentView.bounds.height } == true)

        press(.shifted("?"), on: window)
        #expect(store.isHelpVisible)

        // The whole review, key by key: the guard lives in `dispatch(for:)`, so a key that
        // bypasses the reducer is covered by the same line as one that does not.
        for key in [Key.character("j"), .character("k"), .character(" "), .character("i"), .character("t"), .return] {
            press(key, on: window)
        }
        #expect(store.diff.highlightedHunkID == 0)
        #expect(store.diff.viewedHunkIDs.isEmpty)
        #expect(store.focus == .diff)
        #expect(store.diff.editor.session == nil)

        // The finding a motion-only guard missed: `⌃j` moves no reducer state, so the diff
        // scrolled behind the backdrop while the bar claimed `esc` was the one live key.
        press(.control("j"), on: window)
        try await Task.sleep(for: .milliseconds(200))
        #expect(abs(diff.contentView.bounds.origin.y - top) < 1)

        press(.escape, on: window)
        #expect(store.isHelpVisible == false)
        // `Esc` spent the press on the overlay, so the pane it returns to is the one it left.
        #expect(store.focus == .diff)
    }

    @Test("Holding a navigation key steps again; holding one that crosses a layer does not")
    func onlyLayerCrossingKeysRefuseTheRepeat() async throws {
        let store = Store(initialState: .loaded(.mixedChanges)) { ReviewFeature() }
        let window = keyWindow(reviewing: store)
        defer { window.dismiss() }

        try await claimFocus(of: window, store: store)
        try #require(store.focus == .diff)
        try #require(store.diff.highlightedHunkID == 0)

        // A held `j` keeps walking hunks — `onKeyPress(keys:phases:)` delivers the repeat, and
        // the table's answer for a repeat is what decides whether it acts (ADR-008).
        press(.character("j"), on: window, isARepeat: true)
        #expect(store.diff.highlightedHunkID == 1)

        // A held `?` would flicker the overlay open and shut; a held `esc` would take it off
        // and unwind the pane behind it in the same press.
        press(.shifted("?"), on: window)
        try #require(store.isHelpVisible)
        press(.shifted("?"), on: window, isARepeat: true)
        #expect(store.isHelpVisible)

        press(.escape, on: window, isARepeat: true)
        #expect(store.isHelpVisible)
        press(.escape, on: window)
        #expect(store.isHelpVisible == false)
        #expect(store.focus == .diff)
    }

    @Test("The review-progress header never takes a keypress from the panes", .tags(.markProgress))
    func theProgressHeaderTakesNoKeys() async throws {
        let store = marking(.loaded(.mixedChanges))
        let window = keyWindow(reviewing: store)
        defer { window.dismiss() }

        // The header only renders when there are changed files, which is the state under test.
        try #require(store.files.isEmpty == false)
        try await claimFocus(of: window, store: store)
        press(.escape, on: window)
        try #require(store.focus == .fileList)

        press(.character("j"), on: window)
        #expect(store.selectedFileID == "README.md")
        press(.character("k"), on: window)
        #expect(store.selectedFileID == "docs/user-stories.md")
        press(.character(" "), on: window)

        // A focusable control in the title band would have swallowed at least one of the three.
        #expect(await settles { store.fileTree.viewedFileIDs == ["docs/user-stories.md"] })
        #expect(store.focus == .fileList)
    }

    /// Polls rather than sleeping a fixed spell: a full run has dozens of these windows
    /// competing for the main actor, and one fixed wait either flakes there or is far too
    /// long everywhere else.
    private func settles(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<100 where !condition() {
            turnRunLoop()
            try? await Task.sleep(for: .milliseconds(15))
        }
        return condition()
    }

    /// Deliberately not `async`: turning the run loop is unavailable from an async context,
    /// and a structural view change — a new scroll view for a new file — lands in AppKit's
    /// display pass, which a cooperative sleep never reaches.
    private func turnRunLoop() {
        CFRunLoopRunInMode(.defaultMode, 0.005, true)
    }

    /// The diff pane's scroll view — the wider of the two — once SwiftUI has given it a
    /// size, because before that its geometry has not reached the view and half a page means
    /// nothing. `replacing` waits for a *new* one: selecting another file replaces the scroll
    /// view rather than re-using it.
    private func laidOutDiff(in window: NSWindow, replacing previous: NSScrollView? = nil) async -> NSScrollView? {
        var diff: NSScrollView?
        _ = await settles {
            guard let widest = scrollViews(in: window).max(by: { $0.frame.width < $1.frame.width }),
                  widest !== previous,
                  widest.documentView.map({ $0.bounds.height > 0 }) == true,
                  widest.contentView.bounds.height > 0
            else { return false }
            diff = widest
            return true
        }
        return diff
    }

    private func tableViews(in window: NSWindow) -> [NSTableView] {
        func collect(_ view: NSView) -> [NSTableView] {
            (view as? NSTableView).map { [$0] } ?? view.subviews.flatMap(collect)
        }
        return window.contentView.map(collect) ?? []
    }

    private func scrollViews(in window: NSWindow) -> [NSScrollView] {
        func collect(_ view: NSView) -> [NSScrollView] {
            (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(collect)
        }
        return window.contentView.map(collect) ?? []
    }

    /// A pull request with one commented line, which is what gives the layer a row to anchor on.
    /// On the file list, so `claimFocus` has a handshake to run — the card is presented in a window
    /// of its own and SwiftUI moves focus only in a key one.
    @MainActor
    private func commented(_ path: String) -> ReviewFeature.State {
        var state = pullRequest(reviewing: [changed(path, hunks: 2)], focus: .fileList)
        state.writeThreads([ReviewThread(id: "T1", path: path, anchor: .line(1, side: .new), comments: [])])
        return state
    }

    /// The card's own window: the layer is presented in one of its own, which borrows the review's
    /// key status rather than taking it. The other visible window the process has — which
    /// is one more thing this suite being `.serialized` buys.
    private func cardWindow(besides window: NSWindow) -> NSWindow? {
        NSApp.windows.first { $0 !== window && $0.isVisible }
    }

    /// A click in the pane behind the layer, through `NSApplication`'s own dispatch, which is the
    /// nearest a synthesized event gets to the gesture a popover would close itself on.
    private func clickThroughApplication(in window: NSWindow) {
        let middle = CGPoint(x: window.frame.width / 2, y: window.frame.height / 2)
        for phase in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(
                with: phase,
                location: middle,
                modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber,
                context: nil,
                eventNumber: 0,
                clickCount: 1,
                pressure: 1
            ) else { continue }
            NSApp.sendEvent(event)
        }
    }

    /// The one text surface that is open — the verdict card's box, or the composer's, which lives
    /// in the card's **own** window and borrows the review's key status rather than taking it.
    private func textView(in window: NSWindow) -> NSTextView? {
        textViews(in: window).first
    }

    /// All of them, in the order they are stacked: for the composer, the prose field and then the
    /// suggestion block a draft opened with `i` carries.
    ///
    /// This window and the popover hanging off it, never every window the process has: a suite
    /// running beside this one hosts text surfaces of its own, and they are not this one's.
    private func textViews(in window: NSWindow) -> [NSTextView] {
        func collect(_ view: NSView) -> [NSTextView] {
            (view as? NSTextView).map { [$0] } ?? view.subviews.flatMap(collect)
        }
        return ([window] + (window.childWindows ?? []))
            .compactMap { $0.contentView.map(collect) }
            .flatMap(\.self)
    }

    /// Whether the text surface really holds first responder. A window with nobody focused reports
    /// *itself*, which is not an `NSView` at all, so the descendant test has to be the whole answer.
    private func holdsTheKeyboard(_ view: NSView, in window: NSWindow) -> Bool {
        (window.firstResponder as? NSView)?.isDescendant(of: view) == true
    }

    /// A key equivalent, through the pass `NSApplication` runs *before* `keyDown:`. `sendEvent` alone
    /// skips it, which is measurably not how a modified key reaches a text surface in the running app.
    private func pressKeyEquivalent(_ key: Key, on window: NSWindow) {
        guard let event = keyEvent(key, on: window) else { return }
        _ = window.performKeyEquivalent(with: event)
    }

    /// A live review whose seam takes every mark. `Space` is a write into the index (ADR-009), so
    /// a case that presses it needs an endpoint that answers — and has to wait for the answer,
    /// which is what `settles` is for.
    private func marking(_ state: ReviewFeature.State) -> StoreOf<ReviewFeature> {
        withDependencies {
            $0.reviewAdapter = ReviewAdapter.quiet.takingMarks()
        } operation: {
            Store(initialState: state) { ReviewFeature() }
        }
    }

    // MARK: - The comment layer, with real events

    // What every case below holds is an **outcome**, never the wiring that produced it, and that is
    // measured rather than assumed: taking `interactiveDismissDisabled()` off the card, the
    // `onExitCommand` off the composer's box, or the hidden `⌘⏎` button out of the composer leaves
    // all of them green, because the review's one key handler answers both keys over an open draft
    // and reaches the same reducer. Nothing synthesizable reaches those three: the
    // system's dismissal answers real events only, and neither `cancelOperation(_:)` up the
    // responder chain nor the card window's own key-equivalent pass reaches the SwiftUI handlers.
    // So the three wirings are checked by hand, and the cases below guard the reducer's rules.

    @Test("A click in the pane behind the layer leaves it standing", .tags(.reviewComments))
    func aClickBehindTheLayerLeavesItStanding() async throws {
        let store = Store(initialState: commented("a.txt")) { ReviewFeature() }
        let window = keyWindow(reviewing: store)
        defer { window.dismiss() }
        try await claimFocus(of: window, store: store)

        press(.character("c"), on: window)
        try #require(await settles { store.diff.comments != nil })
        try #require(await settles { cardWindow(besides: window) != nil }, "the card never appeared")

        clickThroughApplication(in: window)
        try await Task.sleep(for: .milliseconds(400))

        #expect(store.diff.comments != nil)
        #expect(cardWindow(besides: window) != nil, "the click took the card off the screen")
    }

    /// `Esc` with no draft open closes the layer. Which road the press took to get there is *not*
    /// what this holds — see the note above the group.
    @Test("Esc over the open layer closes it", .tags(.reviewComments))
    func escapeOverTheLayerReachesTheReducer() async throws {
        let store = Store(initialState: commented("a.txt")) { ReviewFeature() }
        let window = keyWindow(reviewing: store)
        defer { window.dismiss() }
        try await claimFocus(of: window, store: store)

        press(.character("c"), on: window)
        try #require(await settles { store.diff.comments != nil })
        try #require(await settles { cardWindow(besides: window) != nil }, "the card never appeared")

        press(.escape, on: window)
        #expect(await settles { store.diff.comments == nil })
    }

    /// The other stage: a draft is inside the layer, so the press that leaves it throws the words
    /// away and the card stays.
    @Test("Esc inside the composer throws the draft away and closes the card with it",
          .tags(.reviewComments))
    func escapeThrowsTheDraftAwayAndTakesTheCardWithIt() async throws {
        let store = withDependencies {
            $0.reviewAdapter = .quiet
        } operation: {
            Store(initialState: commented("a.txt")) { ReviewFeature() }
        }
        let window = keyWindow(reviewing: store)
        defer { window.dismiss() }
        try await claimFocus(of: window, store: store)

        press(.character("t"), on: window)
        try await Task.sleep(for: .milliseconds(400))
        try #require(store.diff.comments?.hasDraft == true)

        // Straight at the card's own window, which is where a real press lands while the composer
        // holds the keyboard.
        press(.escape, on: try #require(textView(in: window)?.window))
        try await Task.sleep(for: .milliseconds(400))
        #expect(store.diff.comments == nil, "Esc left the layer standing")
        #expect(cardWindow(besides: window) == nil, "the card stayed after its layer closed")
    }

    @Test("The card grows when a composer opens under the thread, rather than keeping its first size",
          .tags(.commentComposer))
    func theCardGrowsWithWhatItPresents() async throws {
        let store = withDependencies {
            $0.reviewAdapter = .quiet
        } operation: {
            Store(initialState: commented("a.txt")) { ReviewFeature() }
        }
        let window = keyWindow(reviewing: store)
        defer { window.dismiss() }
        try await claimFocus(of: window, store: store)

        press(.character("c"), on: window)
        try #require(await settles { cardWindow(besides: window) != nil }, "the card never appeared")
        let listAlone = try #require(cardWindow(besides: window)).frame.height

        press(.character("i"), on: window)
        try await Task.sleep(for: .milliseconds(400))
        try #require(store.diff.comments?.hasDraft == true)

        // The composer is a good hundred points of card; a presentation stuck at the size of its
        // first showing would clip it, which is what the hosting controller used to do.
        #expect(try #require(cardWindow(besides: window)).frame.height > listAlone)
    }

    @Test("The layer swallows the half page, so the pane cannot scroll out from under the popover",
          .tags(.reviewComments))
    func theLayerHoldsTheDiffStill() async throws {
        // Twelve hunks outgrow the pane, so a half page has somewhere to go if it is not silenced.
        var state = pullRequest(reviewing: [changed("Tall.swift", hunks: 12)])
        state.writeThreads([
            ReviewThread(id: "T1", path: "Tall.swift", anchor: .line(1, side: .new), comments: []),
            ReviewThread(id: "T2", path: "Tall.swift", anchor: .line(111, side: .new), comments: [])
        ])
        let store = Store(initialState: state) { ReviewFeature() }
        let window = keyWindow(reviewing: store)
        defer { window.dismiss() }
        try await awaitKeyboard(in: window)

        let diff = try #require(scrollViews(in: window).max { $0.frame.width < $1.frame.width })
        try #require(diff.documentView.map { $0.bounds.height > diff.bounds.height } == true)

        press(.character("c"), on: window)
        try await Task.sleep(for: .milliseconds(200))
        try #require(store.diff.comments != nil)
        let resting = diff.contentView.bounds.origin.y

        for _ in 0..<4 {
            press(.control("j"), on: window)
            press(.controlArrow(.down), on: window)
        }
        try await Task.sleep(for: .milliseconds(200))

        // The gate is in `dispatch(for:)` because the half page bypasses the reducer: anywhere else
        // and the pane would move while the popover stayed where it was pointing (ADR-008).
        #expect(store.diff.scrollTarget == nil)
        #expect(diff.contentView.bounds.origin.y == resting)
    }

    @Test("The review does not take the keyboard back from an open draft, and takes it back after")
    func theReviewLeavesTheDraftTheKeyboard() async throws {
        var client = ReviewAdapter.quiet
        client.write = { _, contribution in
            guard case .remark = contribution else {
                Issue.record("unexpected \(contribution)")
                return .posted
            }
            return .posted
        }
        let store = withDependencies {
            $0.reviewAdapter = client
        } operation: {
            Store(initialState: pullRequest(reviewing: [changed("a.txt", hunks: 2)])) { ReviewFeature() }
        }
        let window = keyWindow(reviewing: store)
        defer { window.dismiss() }
        try await awaitKeyboard(in: window)

        press(.character("t"), on: window)
        // Long enough for the keyboard re-claim to fire if it were going to: the composer's text
        // view takes first responder, SwiftUI reports the loss, and the guard has to decline.
        try await Task.sleep(for: .milliseconds(400))
        try #require(store.diff.comments?.hasDraft == true)
        #expect(store.state.hasHandedOverKeyboard)
        // The handover is real: the composer holds first responder in the popover's own window, and
        // the review's surface is not even a focus candidate while it lasts.
        // Measured: the popover borrows the review's key status rather than taking it, so the
        // composer is first responder in both windows at once.
        let composer = try #require(textView(in: window))
        #expect(composer.window?.firstResponder === composer)

        pressThroughApplication(.command("\r"), on: try #require(composer.window))
        try await Task.sleep(for: .milliseconds(400))

        // And the handback: every following key would land nowhere otherwise.
        #expect(store.diff.comments?.hasDraft == false)
        #expect(store.state.hasHandedOverKeyboard == false)
        press(.escape, on: window)
        try await Task.sleep(for: .milliseconds(200))
        #expect(store.diff.comments == nil)
    }

    @Test("A letter the review binds is a letter in the composer, not a review key", .tags(.commentComposer))
    func theComposerKeepsTheLettersTheReviewBinds() async throws {
        let store = withDependencies {
            $0.reviewAdapter = .quiet
        } operation: {
            Store(initialState: pullRequest(reviewing: [changed("a.txt", hunks: 2)])) { ReviewFeature() }
        }
        let window = keyWindow(reviewing: store)
        defer { window.dismiss() }
        try await awaitKeyboard(in: window)

        press(.character("t"), on: window)
        try await Task.sleep(for: .milliseconds(400))
        try #require(store.diff.comments?.hasDraft == true)
        let composer = try #require(textView(in: window))
        try #require(composer.window?.firstResponder === composer)

        // `j` steps the layer's cursor and `h` leaves it — while a draft is open both are letters
        // being typed, and the handler has to let them travel on.
        pressThroughApplication(.character("j"), on: window)
        try await Task.sleep(for: .milliseconds(200))
        pressThroughApplication(.character("h"), on: window)
        try await Task.sleep(for: .milliseconds(200))

        #expect(store.diff.comments?.content.draft?.body == "jh")
        #expect(store.diff.comments?.hasDraft == true)
    }

    @Test("Typing in the suggestion block stays in it, keystroke after keystroke", .tags(.commentComposer))
    func theProseFieldNeverTakesTheBlocksKeystrokes() async throws {
        let store = withDependencies {
            $0.reviewAdapter = .quiet
        } operation: {
            Store(initialState: pullRequest(reviewing: [changed("a.txt", hunks: 2)])) { ReviewFeature() }
        }
        let window = keyWindow(reviewing: store)
        defer { window.dismiss() }
        try await awaitKeyboard(in: window)

        // `i`, because the seeded block is the whole point of that key: it has to be typeable.
        press(.character("i"), on: window)
        try await Task.sleep(for: .milliseconds(400))
        try #require(store.diff.comments?.content.draft?.suggestion != nil)

        let fields = textViews(in: window)
        #expect(fields.count == 2)
        // The second box the composer stacks: the prose is first, the seeded block under it.
        let block = try #require(fields.last)
        let popover = try #require(block.window)
        popover.makeFirstResponder(block)

        // Two keystrokes, because one is not the bug: the first round-trips through the reducer,
        // and it is the *update* that used to hand the keyboard back to the prose field.
        press(.character("a"), on: popover)
        try await Task.sleep(for: .milliseconds(200))
        press(.character("b"), on: popover)
        try await Task.sleep(for: .milliseconds(200))

        let draft = try #require(store.diff.comments?.content.draft)
        #expect(draft.suggestion?.contains("ab") == true)
        #expect(draft.body.isEmpty)
        #expect(popover.firstResponder === block)
    }

    @Test("A comment past the box's five lines scrolls inside it, and the popover stays put", .tags(.commentComposer))
    func thePopoverGrowsWithTheComment() async throws {
        let store = withDependencies {
            $0.reviewAdapter = .quiet
        } operation: {
            Store(initialState: pullRequest(reviewing: [changed("a.txt", hunks: 2)])) { ReviewFeature() }
        }
        let window = keyWindow(reviewing: store)
        defer { window.dismiss() }
        try await awaitKeyboard(in: window)

        press(.character("t"), on: window)
        try await Task.sleep(for: .milliseconds(400))
        let composer = try #require(textView(in: window))
        let popover = try #require(composer.window)
        let box = try #require(composer.enclosingScrollView)
        let oneLine = popover.frame.height
        let viewport = box.contentSize.height

        // Plain `Return` is a newline here — only `⌘⏎` saves — so this types the shape the
        // reviewer types, rather than assigning a multi-line string the box never grew into.
        for _ in 0..<8 {
            press(.character("x"), on: popover)
            try await Task.sleep(for: .milliseconds(60))
            press(.return, on: popover)
            try await Task.sleep(for: .milliseconds(60))
        }
        try await Task.sleep(for: .milliseconds(300))

        try #require(store.diff.comments?.content.draft?.body.contains("\n") == true)
        // The box is the viewport the composer declares — its own padding aside — whatever is in
        // it, the typed lines scroll inside that, and the popover stays exactly as tall.
        #expect(abs(box.contentSize.height - CommentField.fiveLines) <= 8)
        #expect(box.contentSize.height == viewport)
        #expect(composer.frame.height > box.contentSize.height)
        #expect(popover.frame.height == oneLine)
    }

    @Test("Esc and ⌘⏎ are told apart inside the composer")
    func theComposerTellsTheTwoKeysApart() async throws {
        let notes = LockIsolated<[Annotation]>([])
        var client = ReviewAdapter.quiet
        client.write = { _, contribution in
            guard case let .remark(note) = contribution else { return .posted }
            notes.withValue { $0.append(note) }
            return .posted
        }
        let store = withDependencies {
            $0.reviewAdapter = client
        } operation: {
            Store(initialState: pullRequest(reviewing: [changed("a.txt", hunks: 2)])) { ReviewFeature() }
        }
        let window = keyWindow(reviewing: store)
        defer { window.dismiss() }
        try await awaitKeyboard(in: window)

        // `Esc` arrives at `cancelOperation(_:)`, which sees no key at all, so the save has to be
        // caught in `performKeyEquivalent(with:)` — the only pass where the flags are visible.
        press(.character("t"), on: window)
        try await Task.sleep(for: .milliseconds(400))
        store.send(.diff(.comments(.bodyChanged("thrown away"))))
        try await Task.sleep(for: .milliseconds(100))
        press(.escape, on: try #require(textView(in: window)?.window))
        try await Task.sleep(for: .milliseconds(300))
        notes.withValue { #expect($0.isEmpty) }

        // `i` this time, because the layer is still open and `t` is one of the keys it silences —
        // with nothing selected, `i` writes the first comment rather than answering one.
        press(.character("i"), on: window)
        try await Task.sleep(for: .milliseconds(400))
        store.send(.diff(.comments(.bodyChanged("kept"))))
        try await Task.sleep(for: .milliseconds(100))
        pressThroughApplication(.command("\r"), on: try #require(textView(in: window)?.window))
        try await Task.sleep(for: .milliseconds(400))

        notes.withValue { #expect($0.map(\.text) == ["kept"]) }
    }

    @Test("The card the badge opens takes every key from the panes behind it", .tags(.pullRequestInfo))
    func theInfoCardHoldsTheKeyboard() async throws {
        let store = Store(initialState: .loaded(.pullRequest, focus: .diff)) { ReviewFeature() }
        let window = keyWindow(reviewing: store)
        defer { window.dismiss() }

        try await claimFocus(of: window, store: store)
        let file = try #require(store.selectedFileID)
        // The button is the pointer's, so the card is opened the way it opens it.
        store.send(.infoToggled)
        try await Task.sleep(for: .milliseconds(200))
        try #require(store.isInfoVisible)

        // Through the real handler: `j` steps the card and leaves the review exactly where it was.
        // Without the layer this press would roll over to the next file, which is what makes it a
        // proof rather than a restatement of the reducer.
        press(.character("j"), on: window)
        #expect(store.infoScrollSteps == 1)
        #expect(store.selectedFileID == file)

        // And the keys the card silences reach nothing at all.
        press(.character(" "), on: window)
        #expect(store.marksInFlight.isEmpty)

        press(.escape, on: window)
        #expect(store.isInfoOpen == false)
        #expect(store.focus == .diff)
    }

    @Test("The verdict card ⌘⏎ opens takes every key from the panes behind it, and no button takes focus",
          .tags(.reviewVerdict))
    func theVerdictCardHoldsTheKeyboard() async throws {
        let store = Store(initialState: .loaded(.pullRequest, focus: .diff)) { ReviewFeature() }
        let window = keyWindow(reviewing: store)
        defer { window.dismiss() }

        try await claimFocus(of: window, store: store)
        let file = try #require(store.selectedFileID)

        // The real key, not the store: a button that quietly took focus would swallow this press.
        press(.command("\r"), on: window)
        try #require(store.submit != nil)

        // Through the real handler: `j` steps the verdict and leaves the review exactly where it was.
        press(.character("k"), on: window)
        #expect(store.submit?.choice == .requestChanges)
        #expect(store.selectedFileID == file)

        // And the keys the card silences reach nothing at all.
        press(.character(" "), on: window)
        #expect(store.marksInFlight.isEmpty)

        press(.escape, on: window)
        #expect(store.submit == nil)
        #expect(store.focus == .diff)
    }

    @Test(
        "The verdict card's box takes the keyboard and is typed into",
        .tags(.verdictComment),
        arguments: [DemoRepository.mixedChanges, DemoRepository.pullRequest]
    )
    func theVerdictBoxIsTypedInto(_ repository: DemoRepository) async throws {
        let store = Store(initialState: .loaded(repository, focus: .diff)) { ReviewFeature() }
        let window = keyWindow(reviewing: store)
        defer { window.dismiss() }

        try await claimFocus(of: window, store: store)
        press(.command("\r"), on: window)
        try #require(store.submit != nil)
        try await Task.sleep(for: .milliseconds(300))

        // The click, which is the only thing that hands the keyboard over — and the box holds it
        // against the review's own re-claim from there on.
        let box = try #require(textView(in: window))
        try #require(window.makeFirstResponder(box))
        try await Task.sleep(for: .milliseconds(300))
        #expect(store.submit?.isWritingComment == true)

        // Through the application, the path a real keystroke takes: `j` is a letter in the box,
        // and the review's own handler is what would otherwise step the verdict with it.
        pressThroughApplication(.character("j"), on: window)
        try await Task.sleep(for: .milliseconds(300))

        #expect(store.submit?.message == "j")
        #expect(store.submit?.choice == (repository == .pullRequest ? .comment : .approve))
        #expect(holdsTheKeyboard(box, in: window))
    }

    @Test("A card of the app takes the keyboard from the box and gives it back", .tags(.verdictComment))
    func aCardOverTheBoxIsNotAHandback() async throws {
        let reports = LockIsolated<[Bool]>([])
        var state = SubmitReviewFeature.State(review: DemoRepository.pullRequest.ref)
        state.message = "half written"
        state.setWriting(true)
        let card = { (isCovered: Bool) in
            CoverableCard(
                content: state.overlayContent,
                isCovered: isCovered,
                onWritingChanged: { now in reports.withValue { $0.append(now) } }
            )
        }
        let window = keyWindow(hosting: card(false))
        defer { window.dismiss() }
        let hosting = try #require(window.contentView as? NSHostingView<CoverableCard>)
        try await Task.sleep(for: .milliseconds(400))

        let box = try #require(textView(in: window))
        try #require(holdsTheKeyboard(box, in: window))

        // The card is typed into, so the box stands aside — and says nothing, because the
        // reviewer handed the keyboard to nobody.
        hosting.rootView = card(true)
        try await Task.sleep(for: .milliseconds(400))
        #expect(holdsTheKeyboard(box, in: window) == false)
        reports.withValue { #expect($0.isEmpty) }

        hosting.rootView = card(false)
        try await Task.sleep(for: .milliseconds(400))
        #expect(holdsTheKeyboard(box, in: window))
        reports.withValue { #expect($0.isEmpty) }
    }

    @Test("A verdict that needs words puts the caret in the box, in a real window", .tags(.verdictComment))
    func theWordlessVerdictClaimsTheBoxForReal() async throws {
        let store = withDependencies {
            $0.reviewAdapter = .quiet
        } operation: {
            Store(initialState: .loaded(.pullRequest, focus: .diff)) { ReviewFeature() }
        }
        let window = keyWindow(reviewing: store)
        defer { window.dismiss() }

        try await claimFocus(of: window, store: store)
        press(.command("\r"), on: window)
        try #require(store.submit != nil)
        press(.character("j"), on: window)
        press(.character("j"), on: window)
        try #require(store.submit?.choice == .comment)
        try await Task.sleep(for: .milliseconds(300))

        // The reducer's own claim, not a click: `↩` on a verdict GitHub refuses wordless turns the
        // box on, and only a live window can say whether the caret really went there.
        press(.return, on: window)
        try #require(store.submit?.isWritingComment == true)
        try await Task.sleep(for: .milliseconds(400))

        let box = try #require(textView(in: window))
        #expect(holdsTheKeyboard(box, in: window))

        pressThroughApplication(.character("x"), on: window)
        try await Task.sleep(for: .milliseconds(300))
        #expect(store.submit?.message == "x")
    }

    @Test("Esc unwinds the box before the card, and ⌘⏎ submits from inside it", .tags(.verdictComment))
    func theBoxUnwindsBeforeTheCard() async throws {
        let verdicts = LockIsolated<[ReviewVerdict]>([])
        let store = withDependencies {
            $0.reviewAdapter = .submitting(verdicts)
        } operation: {
            Store(initialState: .loaded(.pullRequest, focus: .diff)) { ReviewFeature() }
        }
        let window = keyWindow(reviewing: store)
        defer { window.dismiss() }

        try await claimFocus(of: window, store: store)
        press(.command("\r"), on: window)
        try #require(store.submit != nil)
        try await Task.sleep(for: .milliseconds(300))
        let box = try #require(textView(in: window))
        try #require(window.makeFirstResponder(box))
        try await Task.sleep(for: .milliseconds(300))
        pressThroughApplication(.character("x"), on: window)
        try await Task.sleep(for: .milliseconds(300))
        try #require(store.submit?.message == "x")

        // One ring at a time: the card is still up and what was typed is still in it.
        pressThroughApplication(.escape, on: window)
        try await Task.sleep(for: .milliseconds(400))
        #expect(store.submit?.isWritingComment == false)
        #expect(store.submit?.message == "x")

        press(.escape, on: window)
        #expect(store.submit == nil)
        #expect(store.focus == .diff)
    }

    @Test("⌘⏎ inside the box submits the review, and takes the comment with it", .tags(.verdictComment))
    func commandReturnSubmitsFromInsideTheBox() async throws {
        let verdicts = LockIsolated<[ReviewVerdict]>([])
        let messages = LockIsolated<[String]>([])
        let store = withDependencies {
            $0.reviewAdapter = .submitting(verdicts, messages: messages)
        } operation: {
            Store(initialState: .loaded(.pullRequest, focus: .diff)) { ReviewFeature() }
        }
        let window = keyWindow(reviewing: store)
        defer { window.dismiss() }

        try await claimFocus(of: window, store: store)
        press(.command("\r"), on: window)
        try #require(store.submit != nil)
        try await Task.sleep(for: .milliseconds(300))
        let box = try #require(textView(in: window))
        try #require(window.makeFirstResponder(box))
        try await Task.sleep(for: .milliseconds(300))
        pressThroughApplication(.character("x"), on: window)
        try await Task.sleep(for: .milliseconds(300))

        pressThroughApplication(.command("\r"), on: window)
        try await Task.sleep(for: .milliseconds(500))

        #expect(verdicts.value == [.comment])
        #expect(messages.value == ["x"])
    }

    /// Offscreen so a test run flashes no window; an offscreen window still becomes key,
    /// which is what event delivery needs. `toolbar` is what the app's own window carries and
    /// the spike did not: a toolbar is a responder of its own, ahead of the content (ADR-003).
    private func keyWindow(hosting view: some View, toolbar hasToolbar: Bool = false) -> NSWindow {
        let window = NSWindow(
            contentRect: CGRect(x: -4_000, y: -4_000, width: 1_000, height: 620),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        if hasToolbar {
            window.toolbar = NSToolbar(identifier: "review")
            window.toolbarStyle = .unified
        }
        window.contentView = NSHostingView(rootView: view)
        window.makeKeyAndOrderFront(nil)
        return window
    }

    /// The review with its motion pinned off, the way the snapshot strategy pins its scale: these
    /// suites measure where the pane came to rest, and a glide would have them read it in flight.
    @MainActor
    private func keyWindow(reviewing store: StoreOf<ReviewFeature>, toolbar hasToolbar: Bool = false) -> NSWindow {
        keyWindow(hosting: ReviewView(store: store).environment(\.animatesMotion, false), toolbar: hasToolbar)
    }

    /// The split view the container is built on, found the way a reference image is: by walking
    /// the hierarchy the window really has, rather than by asking SwiftUI.
    private func splitView(in window: NSWindow) -> NSSplitView? {
        func collect(_ view: NSView) -> [NSSplitView] {
            (view as? NSSplitView).map { [$0] } ?? view.subviews.flatMap(collect)
        }
        return window.contentView.map(collect)?.first
    }

    /// Whether the sidebar column is standing — the one thing a collapse would take away.
    private func isSidebarStanding(in window: NSWindow) -> Bool {
        guard let split = splitView(in: window), let sidebar = split.arrangedSubviews.first else { return false }
        return !split.isSubviewCollapsed(sidebar) && sidebar.frame.width > 0
    }

    /// SwiftUI installs the focusable surface a beat after the window appears, and how many
    /// beats is not ours to know. `l` is the handshake because it is idempotent, so retrying
    /// it cannot overshoot the way retrying `j` would.
    private func claimFocus(of window: NSWindow, store: StoreOf<ReviewFeature>) async throws {
        for _ in 0..<50 where store.focus != .diff {
            // Re-asserted every turn: `.serialized` orders this suite against itself, not against
            // the other suites that host a window, and only one of them can be key at a time.
            if !window.isKeyWindow {
                window.makeKeyAndOrderFront(nil)
            }
            press(.character("l"), on: window)
            try await Task.sleep(for: .milliseconds(20))
        }
        // A state that already reads `.diff` gives the loop above nothing to press, but that is
        // not proof AppKit has installed the claimed responder yet.
        try await awaitKeyboard(in: window)
    }

    /// `diffColumn`'s claim sits a `NavigationSplitView` layout pass deeper than the plain body
    /// it used to be, and a key sent before that pass lands finds the window itself still first
    /// responder and goes nowhere — the shape a flat sleep only approximates and, under load,
    /// approximates wrongly. Every case that presses a key right after opening a window waits on
    /// this instead of guessing a duration.
    private func awaitKeyboard(in window: NSWindow) async throws {
        try #require(
            await settles { window.firstResponder !== window },
            "the diff column never claimed first responder"
        )
    }

    /// Delivered synchronously, so the reducer has already run by the time this returns.
    /// `isARepeat` is the keyboard asking again while the key is held — the one thing about a
    /// press the review reads that is not part of the key itself (ADR-008).
    private func press(
        _ key: Key,
        on window: NSWindow,
        isARepeat: Bool = false,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        guard let event = keyEvent(key, on: window, isARepeat: isARepeat, sourceLocation: sourceLocation) else { return }
        window.sendEvent(event)
    }

    /// Through `NSApplication`'s own dispatch, which is the path the running app uses. It is not the
    /// same path as `press`: `sendEvent` on the window hands the key straight to its first responder,
    /// and while a text surface of the review's own holds that, the review's single `.onKeyPress`
    /// never sees the press at all — so a case that has to exercise *the handler's* answer over an
    /// open draft has to come in this way (issue #58).
    private func pressThroughApplication(_ key: Key, on window: NSWindow) {
        guard let event = keyEvent(key, on: window) else { return }
        NSApp.sendEvent(event)
    }

    private func keyEvent(
        _ key: Key,
        on window: NSWindow,
        isARepeat: Bool = false,
        sourceLocation: SourceLocation = #_sourceLocation
    ) -> NSEvent? {
        guard let event = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: key.modifiers,
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            characters: key.characters,
            charactersIgnoringModifiers: key.charactersIgnoringModifiers,
            isARepeat: isARepeat,
            keyCode: key.code
        ) else {
            Issue.record("Could not build a key event for \(key.characters.debugDescription)", sourceLocation: sourceLocation)
            return nil
        }
        return event
    }

    /// A key as the keyboard sends it: the character SwiftUI matches on, and the virtual code
    /// AppKit needs to build the event.
    private enum Key {
        case character(Character)
        /// A shifted character — `}` and `{` are typed with Shift on an ANSI keyboard, and
        /// AppKit reports them shifted on both of its character fields.
        case shifted(Character)
        /// Ctrl and a letter, which AppKit sends as the matching control character while
        /// still reporting the letter with the modifiers taken off.
        case control(Character)
        /// Command and a character — `⌘⏎`, which AppKit reports with the character intact
        /// (issue #58). Its own case because the review binds no other ⌘ combination.
        case command(Character)
        /// ⌃⌘ and ⌘⌥ with a letter: the two sidebar-toggle shortcuts reported in the wild, which
        /// this app binds to nothing and must keep binding to nothing (ADR-003).
        case commandControl(Character)
        case commandOption(Character)
        case `return`
        case escape
        /// The arrows the tests need: AppKit reports them as function-key scalars, which is
        /// what `onKeyPress` matches on, with the function and numeric-pad flags set.
        case leftArrow
        /// A bare vertical arrow — how a `List` is walked, which is the only way a chooser row
        /// gets selected without a mouse.
        case arrow(Arrow)
        /// Control and an arrow — the half page's other cap (ADR-008). Its own case because
        /// the flags AppKit puts on an arrow have to survive alongside Control.
        case controlArrow(Arrow)

        enum Arrow {
            case up
            case down

            /// The function-key scalar AppKit reports for the arrow.
            var scalar: String {
                switch self {
                case .up: "\u{F700}"
                case .down: "\u{F701}"
                }
            }

            var code: UInt16 {
                switch self {
                case .up: 126
                case .down: 125
                }
            }
        }

        var characters: String {
            switch self {
            case let .character(character), let .shifted(character), let .command(character),
                 let .commandControl(character), let .commandOption(character):
                String(character)

            case let .control(character): String(UnicodeScalar(character.asciiValue.map { $0 % 32 } ?? 0))
            case .return: "\r"
            case .escape: "\u{1B}"
            case .leftArrow: "\u{F702}"
            case let .arrow(arrow), let .controlArrow(arrow): arrow.scalar
            }
        }

        var charactersIgnoringModifiers: String {
            switch self {
            case let .control(character): String(character)

            case .character, .shifted, .command, .commandControl, .commandOption, .return, .escape,
                 .leftArrow, .arrow, .controlArrow:
                characters
            }
        }

        var modifiers: NSEvent.ModifierFlags {
            switch self {
            case .shifted: .shift
            case .control: .control
            case .command: .command
            case .commandControl: [.command, .control]
            case .commandOption: [.command, .option]
            case .leftArrow, .arrow: [.function, .numericPad]
            case .controlArrow: [.control, .function, .numericPad]
            case .character, .return, .escape: []
            }
        }

        var code: UInt16 {
            switch self {
            case let .character(character), let .shifted(character), let .control(character),
                 let .command(character), let .commandControl(character), let .commandOption(character):
                Self.virtualCodes[character] ?? 0

            case .return: 36
            case .escape: 53
            case .leftArrow: 123
            case let .arrow(arrow), let .controlArrow(arrow): arrow.code
            }
        }

        /// Only the keys the review surface binds, at their ANSI positions. The layout does
        /// not enter into it: `onKeyPress` matches on the characters, not on the code.
        private static let virtualCodes: [Character: UInt16] = [
            "h": 4, "j": 38, "k": 40, "l": 37, "d": 2, "u": 32, "}": 30, "{": 33, " ": 49,
            "i": 34, "t": 17, "?": 44, "c": 8, ".": 47, "a": 0, "b": 11, "\r": 36, "s": 1
        ]
    }
}

/// The verdict card with `isUnderACard` under the test's control, so the handover a card of the
/// app makes and the handback when it goes can both be measured.
private struct CoverableCard: View {
    let content: SubmitPromptContent
    let isCovered: Bool
    let onWritingChanged: (Bool) -> Void

    var body: some View {
        SubmitReviewOverlay(
            content: content,
            onCancel: {},
            onSubmit: {},
            onChoose: { _ in },
            onWritingChanged: onWritingChanged
        )
        .environment(\.isUnderACard, isCovered)
    }
}
