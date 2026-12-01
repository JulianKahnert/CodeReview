import Models
import SwiftUI
import Testing

@testable import ReviewUI

/// Where the diff pane is scrolled to. The pane's offset is a fact about a rendered view, so the
/// reducer cannot assert it — but `DiffScroll` is the value the view is driven by, and what it
/// asks the scroll view for *is* checkable here, without a window.
@Suite("Diff scrolling")
struct DiffScrollTests {
    /// The file every row id here belongs to — the pane only ever shows one at a time.
    private static let path = "a.txt"
    private static let banner: CGFloat = 20
    private static let body: CGFloat = 60
    private static let page: CGFloat = 100

    /// The reveal a hunk step asks for — the shape `DiffView` hands to `show`.
    private func banner(_ hunk: DiffHunk.ID) -> DiffReveal {
        DiffReveal(rowID: HunkContent.id(filename: Self.path, hunkID: hunk, run: nil), placement: .topEdge)
    }

    /// The reveal the line cursor asks for: as little motion as makes the row visible (ADR-003).
    private func line(_ hunk: DiffHunk.ID, _ line: DiffLine.ID) -> DiffReveal {
        DiffReveal(
            rowID: HunkContent.Line.id(filename: Self.path, hunkID: hunk, line: line),
            placement: .nearestEdge
        )
    }

    /// Four parts of three 20 pt lines each, as the pane measures them — 320 pt of content, so a
    /// reveal near the end has something to be clamped by and one near the top something to come
    /// back up to.
    private func layout(folding folded: Set<DiffHunk.ID> = [], measured: Bool = true) -> PaneLayout {
        let rows = (0..<4).map { hunk in
            HunkContent(
                filename: Self.path,
                hunkID: hunk,
                lineRange: "@@ -1,3 +1,3 @@",
                mark: .unviewed,
                isFolded: folded.contains(hunk),
                lines: (0..<3).map { line in
                    HunkContent.Line(
                        filename: Self.path,
                        hunkID: hunk,
                        line: .context(line, old: line + 1, new: line + 1, "line \(line)"),
                        isViewed: false
                    )
                }
            )
        }
        guard measured else { return PaneLayout(rows: rows, headerHeights: [:], bodyHeights: [:]) }
        return PaneLayout(
            rows: rows,
            headerHeights: Dictionary(uniqueKeysWithValues: rows.map { ($0.id, Self.banner) }),
            bodyHeights: Dictionary(uniqueKeysWithValues: rows.map { ($0.id, Self.body) })
        )
    }

    /// A pane reporting itself: one page tall, standing at `offset` in content as tall as the
    /// layout, which is what every target is worked out against.
    private func pane(at offset: CGFloat = 0, in layout: PaneLayout) -> DiffScroll {
        var scroll = DiffScroll()
        scroll.observe(DiffScroll.Metrics(offset: offset, page: Self.page, content: layout.contentHeight))
        return scroll
    }

    // MARK: - A hunk step goes to the top edge

    @Test("A hunk step puts the banner's own top on the pane's top edge", .tags(.hunkReveal))
    func topEdgeLandsOnTheBanner() {
        let layout = layout()
        var scroll = pane(in: layout)

        scroll.show(banner(1), in: layout)

        #expect(scroll.held?.aimedAt == Self.banner + Self.body)
    }

    @Test("A banner too near the end is aimed at as far as the pane can go", .tags(.hunkReveal))
    func clampedAtTheEndOfTheContent() {
        let layout = layout()
        var scroll = pane(in: layout)

        scroll.show(banner(3), in: layout)

        #expect(scroll.held?.aimedAt == layout.contentHeight - Self.page)
    }

    @Test("A row the pane does not draw moves nothing")
    func unknownRowIsNotAimedAt() {
        let layout = layout()
        var scroll = pane(in: layout)
        scroll.show(banner(1), in: layout)

        scroll.show(banner(9), in: layout)

        #expect(scroll.held?.reveal == banner(1))
    }

    @Test("Another file opens at its leading edge, whatever the last one had scrolled to", .tags(.hunkReveal))
    func anotherFileOpensAtTheLeadingEdge() {
        let layout = layout()
        var scroll = pane(at: 200, in: layout)

        scroll.show(banner(1), in: layout, openingAnotherFile: true)

        // A point, not a `y`: both axes in the one write, because two writes to the same position
        // in an update overwrite each other (issue #147).
        #expect(scroll.position.point == CGPoint(x: 0, y: Self.banner + Self.body))
    }

    @Test("A file whose row needs no vertical move still comes back from the right", .tags(.hunkReveal))
    func anotherFileResetsEvenWithNothingToRevealVertically() {
        let layout = layout()
        var scroll = pane(in: layout)

        scroll.show(line(0, 1), in: layout, openingAnotherFile: true)

        #expect(scroll.position.point == .zero)
    }

    @Test("A step inside the file also comes back to the leading edge", .tags(.hunkMotion))
    func aStepInsideTheFileReturnsToTheLeadingEdge() {
        let layout = layout()
        var scroll = pane(in: layout)

        scroll.show(banner(1), in: layout)

        // A point, not a `y`: the hunk stepped to is the hunk read, and that starts at its own
        // first column, not wherever the last hunk's wide line had scrolled to.
        #expect(scroll.position.point == CGPoint(x: 0, y: Self.banner + Self.body))
        #expect(scroll.held?.aimedAt == Self.banner + Self.body)
    }

    // MARK: - The line cursor moves the pane as little as it can

    @Test("A line already on the page moves the pane not at all", .tags(.lineCursorScroll))
    func visibleLineWritesNothing() {
        let layout = layout()
        var scroll = pane(in: layout)
        let standing = scroll.position

        scroll.show(line(0, 1), in: layout)

        #expect(scroll.held?.aimedAt == nil)
        // The position itself, not only the record: `ScrollPosition` counts its writes, so this
        // fails if the pane is sent anywhere at all — the same y included.
        #expect(scroll.position == standing)
    }

    @Test("A line below the page comes up to it, with the room a step down keeps", .tags(.lineCursorScroll))
    func lineBelowThePageComesUp() {
        let layout = layout()
        var scroll = pane(in: layout)

        scroll.show(line(1, 2), in: layout)

        // The line's bottom edge is at 160, and a step down keeps 60 pt of room under it (ADR-003).
        #expect(scroll.held?.aimedAt == 160 + 60 - Self.page)
    }

    @Test("The line cursor leaves the sideways scroll where the reviewer put it", .tags(.lineCursorScroll))
    func theLineCursorKeepsTheSidewaysScroll() {
        let layout = layout()
        var scroll = pane(in: layout)

        scroll.show(line(1, 2), in: layout)

        // `point` is non-nil only for a write that carried both axes, so this fails the moment the
        // line cursor — still inside the hunk already on screen — starts touching `x`.
        #expect(scroll.position.point == nil)
    }

    @Test("A line above the page lands flush against the top edge", .tags(.lineCursorScroll))
    func lineAboveThePageLandsFlush() {
        let layout = layout()
        var scroll = pane(at: 200, in: layout)

        scroll.show(line(0, 0), in: layout)

        #expect(scroll.held?.aimedAt == Self.banner)
    }

    @Test("The room a line reveal keeps below a row is part of what can be scrolled", .tags(.lineCursorScroll))
    func theMarginIsPartOfTheScrollableExtent() {
        let layout = layout()
        var scroll = pane(in: layout)

        scroll.show(line(3, 2), in: layout)

        // The last line's bottom edge is the content's, and the 60 pt under it is scrollable —
        // one extent, so a half page and a reveal cannot stop in different places (issue #147).
        #expect(scroll.held?.aimedAt == layout.contentHeight + 60 - Self.page)
    }

    // MARK: - The layout settling under a held reveal

    @Test("A reveal whose row moved while the layout settled is aimed again", .tags(.hunkReveal, .manualFold))
    func layoutChangeReAimsAHeldReveal() {
        let opened = layout()
        var scroll = pane(in: opened)
        scroll.show(banner(2), in: opened)
        #expect(scroll.held?.aimedAt == 2 * (Self.banner + Self.body))

        let aimed = scroll.position

        scroll.layoutChanged(layout(folding: [0]))

        #expect(scroll.held?.aimedAt == 2 * Self.banner + Self.body)
        #expect(scroll.position != aimed)
    }

    @Test("A layout that settled where it already was is not aimed at twice", .tags(.hunkReveal))
    func layoutChangeWithoutMotionWritesNothing() {
        let layout = layout()
        var scroll = pane(in: layout)
        scroll.show(banner(2), in: layout)
        let aimed = scroll.position

        scroll.layoutChanged(layout)

        // The write is what this pins, not the record: `ScrollPosition` counts its writes, so a
        // re-aim to the same y — one per geometry tick — fails here.
        #expect(scroll.position == aimed)
        #expect(scroll.held?.aimedAt == 2 * (Self.banner + Self.body))
    }

    @Test("The opening reveal aims at nothing measured, and is put right once the heights arrive")
    func theOpeningRevealIsCorrected() {
        let unmeasured = layout(measured: false)
        var scroll = pane(in: unmeasured)
        scroll.show(banner(2), in: unmeasured)
        #expect(scroll.held?.aimedAt == 0)

        scroll.layoutChanged(layout())

        #expect(scroll.held?.aimedAt == 2 * (Self.banner + Self.body))
    }

    // MARK: - Half pages retire the hold

    @Test("Half a page is the reviewer placing the pane, so no reveal is held for it any more", .tags(.halfPageScroll))
    func aHalfPageRetiresTheHeldReveal() {
        let layout = layout()
        var scroll = pane(in: layout)
        scroll.show(banner(1), in: layout)

        scroll.halfPages(1)

        #expect(scroll.held == nil)
    }

    @Test("Scrolling by hand drops the hold, so a settling layout cannot drag the pane back", .tags(.halfPageScroll))
    func scrollingByHandDropsTheHold() {
        let layout = layout()
        var scroll = pane(in: layout)
        scroll.show(banner(1), in: layout)

        scroll.position.isPositionedByUser = true
        scroll.observe(DiffScroll.Metrics(offset: 200, page: Self.page, content: layout.contentHeight))

        #expect(scroll.held == nil)
    }
}
