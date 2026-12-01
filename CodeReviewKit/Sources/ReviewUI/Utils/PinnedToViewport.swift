import SwiftUI

extension View {
    /// Holds a view against the scroll view's leading edge while the pane scrolls sideways, so the
    /// diff's numbers and bubbles stay put and only the code travels.
    func pinnedToLeadingEdge() -> some View {
        // `visualEffect` runs in the render pass with no state round-trip: writing the offset into
        // `@State` would re-evaluate every hunk's body on every horizontal scroll tick.
        visualEffect { content, proxy in
            // Clamped at zero so it rubber-bands with the content instead of leaving its origin.
            content.offset(x: max(0, -proxy.frame(in: .scrollView).minX))
        }
    }

    /// Lays a row out one viewport wide and counter-translates the scroll offset. A hunk banner is
    /// otherwise as wide as the whole scrollable content, and its checkbox parks outside the window.
    func pinnedToViewport() -> some View {
        containerRelativeFrame(.horizontal, alignment: .leading)
            .pinnedToLeadingEdge()
    }
}
