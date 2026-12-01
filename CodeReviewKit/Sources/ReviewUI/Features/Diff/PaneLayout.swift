import Foundation

/// Where the diff pane's rows sit in its content, worked out from the heights the pane measured:
/// a banner over its body, in `rows` order, with nothing between them.
///
/// This is what lets a reveal aim at a `y` and the top row be read back from one, so a row *name*
/// is still the only thing that crosses into the state (ADR-003). The frames are built
/// from the bodies' natural heights and the **final** fold flags, never from what a fold's curve
/// is passing through — which is what makes a reveal fired alongside a fold land where the layout
/// settles.
struct PaneLayout: Equatable {
    /// One part as it stacks: `bodyHeight` is `0` while the part is folded or still unmeasured.
    private struct Part: Equatable {
        let id: String
        let lineIDs: [String]
        let bannerMinY: CGFloat
        let bannerHeight: CGFloat
        let bodyHeight: CGFloat

        var bodyMinY: CGFloat { bannerMinY + bannerHeight }
        var maxY: CGFloat { bodyMinY + bodyHeight }
        var lineHeight: CGFloat { lineIDs.isEmpty ? 0 : bodyHeight / CGFloat(lineIDs.count) }
    }

    private let parts: [Part]
    let contentHeight: CGFloat

    init(rows: [HunkContent], headerHeights: [String: CGFloat], bodyHeights: [String: CGFloat]) {
        var y: CGFloat = 0
        var parts: [Part] = []
        for part in rows {
            let bannerHeight = headerHeights[part.id] ?? 0
            let bodyHeight = part.isFolded ? 0 : (bodyHeights[part.id] ?? 0)
            parts.append(Part(
                id: part.id,
                lineIDs: part.lines.map(\.id),
                bannerMinY: y,
                bannerHeight: bannerHeight,
                bodyHeight: bodyHeight
            ))
            y += bannerHeight + bodyHeight
        }
        self.parts = parts
        contentHeight = y
    }

    /// The content-space frame of a banner (a `HunkContent.id`) or of one line
    /// (a `HunkContent.Line.id`). `x` and `width` are `0`: the pane only ever aims vertically.
    func frame(of rowID: String) -> CGRect? {
        for part in parts {
            if part.id == rowID {
                return CGRect(x: 0, y: part.bannerMinY, width: 0, height: part.bannerHeight)
            }
            guard let index = part.lineIDs.firstIndex(of: rowID) else { continue }
            let height = part.lineHeight
            return CGRect(x: 0, y: part.bodyMinY + CGFloat(index) * height, width: 0, height: height)
        }
        return nil
    }

    /// The row the pane is standing on: the banner while `y` is inside it, else the line `y` falls
    /// in. Past the end it is the last row, above the top the first — a pane is always on a row.
    func rowID(atContentY y: CGFloat) -> String? {
        guard let first = parts.first else { return nil }
        guard y > 0 else { return first.id }
        for part in parts {
            if y < part.bodyMinY { return part.id }
            guard y < part.maxY, part.lineHeight > 0 else { continue }
            let index = Int(((y - part.bodyMinY) / part.lineHeight).rounded(.down))
            return part.lineIDs[min(index, part.lineIDs.count - 1)]
        }
        // A folded last part draws no lines, so its banner is the last row there is.
        return parts.last.map { $0.lineHeight > 0 ? ($0.lineIDs.last ?? $0.id) : $0.id }
    }
}
