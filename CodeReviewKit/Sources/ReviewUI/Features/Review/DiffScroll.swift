import SwiftUI

/// Where the diff pane is scrolled to. The reviewer's place in the *review* is the
/// highlighted hunk, which lives in the reducer; how far down the pane is scrolled is a
/// fact about the rendered pane, so it lives here (ADR-008).
public struct DiffScroll {
    public enum Direction: Equatable, Hashable, Sendable {
        case up
        case down

        var sign: CGFloat {
            switch self {
            case .up: -1
            case .down: 1
            }
        }
    }

    /// What the pane is showing: where its content sits, how tall the pane is, and how tall the
    /// content is — "half a page" means nothing without the first two, and cannot stop at the
    /// bottom without the third.
    struct Metrics: Equatable {
        var offset: CGFloat = 0
        var page: CGFloat = 0
        var content: CGFloat = 0
    }

    /// The reveal the pane is still holding, and the `y` it was last sent to — `nil` there while
    /// the row was already placed and the pane was told nothing at all.
    struct Held: Equatable {
        let reveal: DiffReveal
        let aimedAt: CGFloat?
    }

    var position = ScrollPosition()
    private(set) var metrics = Metrics()

    /// Where the last half page was aimed, until the pane reports having got there.
    ///
    /// `metrics.offset` is where the pane *is*, which during a scroll is behind where it is going.
    /// Three presses in a row all read the same stale offset and therefore all aim at the same
    /// place — one half page for three presses. Counting from the last target instead makes a
    /// burst add up.
    private var aim: CGFloat?

    /// Half pages that were asked for in the same update as a reveal, and so cannot be spent yet:
    /// the offset the pane still reports is the one from *before* the step, and half a page
    /// counted from there lands above the row the reveal was aiming at.
    private var owed = 0

    /// The live reveal: held so a half page owed to the same update is counted from where it
    /// lands, and so a layout that settles under it can be aimed at again (ADR-003).
    private(set) var held: Held?

    /// Where the pane stood when that reveal was written. The pane reporting anything else is what
    /// says the reveal has landed, and its landing is the only offset a half page owed to the same
    /// update can be counted from.
    private var revealedFrom: CGFloat = 0

    /// The scroll-content margin the pane reads, written by the reveal that aimed it.
    private(set) var margin: CGFloat = DiffReveal.Placement.topEdge.contentMargin

    /// How tall the rows stack, from the layout the last reveal was resolved against.
    private var rowsHeight: CGFloat = 0

    // swiftlint:disable:next todo
    // TODO: check on screen whether half a page is the right step
    private static let step: CGFloat = 0.5

    /// What the pane reports about itself, and the one place the aim is retired: once the offset
    /// has reached where it was sent, the pane's own word is the truth again — which is what keeps
    /// a later scroll by hand from being counted off a target nobody is heading for any more.
    ///
    /// It is also the pane's word on the reveal: the offset it reports once the pane has moved is
    /// where the revealed row is, which is what anything owed to that update is counted from.
    mutating func observe(_ metrics: Metrics) {
        self.metrics = metrics
        if let aim, abs(metrics.offset - aim) < 1 {
            self.aim = nil
        }
        // Scrolled by hand, the pane is the reviewer's to place: a layout settling afterwards must
        // not drag it back to a row nobody is heading for any more.
        if position.isPositionedByUser {
            held = nil
        }
        if held == nil || metrics.offset != revealedFrom {
            spendOwedHalfPages()
        }
    }

    /// Spent at once: with no reveal in the same update there is nothing to wait for. Whatever a
    /// reveal owed and the pane never reported goes with it, so a step that happened to move the
    /// pane nowhere cannot strand the presses that came with it.
    mutating func halfPages(_ count: Int) {
        owed += count
        spendOwedHalfPages()
    }

    /// Brings the row the reviewer just moved to into view, at the `y` the pane's own layout puts
    /// it at (ADR-003). A row the layout does not hold moves nothing.
    ///
    /// A `.topEdge` reveal also returns the pane to its leading edge: a hunk step is a step to a
    /// new place in the review, so its first line has to be read from its own first column, not
    /// wherever the last hunk's wide line had scrolled to. `.nearestEdge` — the line cursor
    /// walking a hunk already on screen — leaves the sideways scroll where the reviewer put it.
    ///
    /// This and `halfPages` write the same `ScrollPosition`, which is the point: a second
    /// mechanism beside it — a `ScrollViewReader`'s proxy, say — scrolls the pane without the
    /// bound position knowing, and the next time SwiftUI applies that stale position the jump
    /// is undone.
    mutating func show(_ reveal: DiffReveal, in layout: PaneLayout, openingAnotherFile: Bool = false) {
        guard let frame = layout.frame(of: reveal.rowID) else { return }
        // The aim was a y for a half page. Keeping it would have the next one counted from a place
        // the pane is no longer heading for.
        aim = nil
        margin = reveal.placement.contentMargin
        rowsHeight = layout.contentHeight
        revealedFrom = metrics.offset
        // Scrolling by hand latches `isPositionedByUser`, and it stays latched: the pane is then
        // held to be the reviewer's to place, which is not true of a hunk step — that is the app
        // moving them. Cleared first so the reveal is not read as a value to preserve.
        position.isPositionedByUser = false
        let target = target(for: reveal.placement, frame: frame)
        held = Held(reveal: reveal, aimedAt: target)
        if openingAnotherFile || reveal.placement == .topEdge {
            // One write carrying both axes: two writes to the one position in an update would
            // overwrite each other, and the vertical one is the reveal's.
            position.scrollTo(point: CGPoint(x: 0, y: target ?? metrics.offset))
        } else if let target {
            position.scrollTo(y: target)
        }
    }

    /// The pane's heights settled. A held reveal whose row has moved is aimed at again, which is
    /// what puts the opening reveal right once the first measurements arrive and what lands a
    /// reveal fired alongside a fold on the layout the fold leaves behind.
    mutating func layoutChanged(_ layout: PaneLayout) {
        guard let held, let frame = layout.frame(of: held.reveal.rowID) else { return }
        rowsHeight = layout.contentHeight
        let aim = target(for: held.reveal.placement, frame: frame)
        guard let aim, aim != held.aimedAt else { return }
        self.held = Held(reveal: held.reveal, aimedAt: aim)
        position.scrollTo(y: aim)
    }

    /// Where the pane has to stand for the row to be placed the way the reveal asks — or `nil`
    /// while it already is, which is the line cursor's rule: it walks the page that is on screen
    /// and only reaching an edge scrolls (ADR-003).
    private func target(for placement: DiffReveal.Placement, frame: CGRect) -> CGFloat? {
        switch placement {
        case .topEdge:
            return min(frame.minY, furthest)

        case .nearestEdge:
            guard frame.minY >= metrics.offset else { return frame.minY }
            // Visible in full: the pane holds still. Below the page, it comes up far enough to
            // leave the margin's room under the row rather than parking it on the bottom edge.
            guard frame.maxY > metrics.offset + metrics.page else { return nil }
            return min(frame.maxY + margin - metrics.page, furthest)
        }
    }

    /// The furthest the pane can be scrolled, which every write is clamped to. Read from whichever
    /// of the two knows the taller content: what the pane last reported, and what the rows stack to
    /// once the margin is on them — they differ only while one is catching up with the other, and
    /// a clamp read off the stale one would hold the opening reveal at 0 with nothing to correct it.
    private var furthest: CGFloat {
        max(0, max(metrics.content, rowsHeight + margin) - metrics.page)
    }

    /// Clamped here rather than left to the scroll view: it clamps what it *shows*, but the aim
    /// has to stop at the bottom too, or pressing past the end would bank a target far below the
    /// content and the first press back up would appear to do nothing.
    private mutating func spendOwedHalfPages() {
        guard metrics.page > 0, owed != 0 else { return }
        let from = aim ?? metrics.offset
        let target = min(max(0, from + CGFloat(owed) * metrics.page * Self.step), furthest)
        owed = 0
        aim = target
        // The pane is where the reviewer sent it now, not on the row the reveal was holding.
        held = nil
        position.scrollTo(y: target)
    }
}

private extension DiffReveal.Placement {
    /// Room a nearest-edge reveal keeps below a row it steps *down* to (ADR-003); a step up
    /// still lands flush against the top edge.
    var contentMargin: CGFloat {
        switch self {
        case .topEdge: 0
        case .nearestEdge: 60
        }
    }
}
