import Models
import SwiftUI

/// The viewed state as a glyph: a filled checkbox for done, a hollow checked one for a review under
/// way, a dashed one while a mark is out, and a faint empty one for untouched — four shapes of the
/// same size, so it survives "never by colour alone" and toggling it shifts nothing beside it.
struct ViewedCheckbox: View {
    let state: MarkState
    @Environment(\.theme) private var theme
    @Environment(\.animatesMotion) private var animatesMotion
    /// The last settled state, `.pending` skipped: an answer has to be compared with the glyph
    /// that stood before the mark went out, not with the dashed box in between.
    @State private var lastGlyph = MarkState.unviewed

    init(state: MarkState) {
        self.state = state
    }

    var body: some View {
        // A transition plays only inside an animated transaction: without this the effect below
        // compiles and never draws.
        glyph
            .animation(animatesArrival ? .default : nil, value: state)
            // Remembered here rather than resolved in the state: which effect a glyph arrives with
            // is presentation, and the pane's own `lastReportedTopRow` keeps its memory the same way.
            .onChange(of: state, initial: true) { _, now in
                guard now != .pending else { return }
                lastGlyph = now
            }
    }

    @ViewBuilder
    private var glyph: some View {
        Image(systemName: Self.symbol(for: state))
            .foregroundStyle(tint)
            .symbolEffect(.breathe.plain, options: .speed(1.5), isActive: state == .pending && animatesMotion)
            .accessibilityLabel(label)
            // What makes partially viewed → viewed an insertion rather than a swapped image:
            // without it the orange box becomes the green one with nothing to animate.
            .id(state)
            // Layer by layer whatever it replaces: `.wholeSymbol` leaves a fill's single path to
            // draw and shows nothing. Taking a mark back is a correction, so removal is instant.
            .transition(AsymmetricTransition(
                insertion: .symbolEffect(.drawOn.individually, options: .nonRepeating),
                removal: .identity
            ))
            .opacity(state == .unviewed ? 0.1 : 1)
    }

    /// `animatesMotion` is the reviewer's own switch; `drawsItsArrival` is what keeps a round trip
    /// that ends on the glyph it started from out of the transaction entirely.
    private var animatesArrival: Bool {
        animatesMotion && Self.drawsItsArrival(at: state, comingFrom: lastGlyph)
    }

    private var tint: Color {
        switch state {
        case .viewed: theme.colors.viewedIndicator
        case .partiallyViewed: theme.colors.partialIndicator
        case .unviewed, .pending: theme.colors.secondaryForeground
        }
    }

    private var label: String {
        switch state {
        case .viewed: "Viewed"
        case .partiallyViewed: "Partially viewed"
        case .unviewed: "Not viewed"
        case .pending: "Marking…"
        }
    }

    /// Whether the arrival at `state` is drawn on: a settled answer only, and only where its glyph
    /// differs from `previous`. Marking one hunk of three answers with the same checkmark twice over.
    nonisolated static func drawsItsArrival(at state: MarkState, comingFrom previous: MarkState) -> Bool {
        guard state != .pending else { return false }
        return symbol(for: state) != symbol(for: previous)
    }

    /// Named through a function so `ViewedCheckboxTests` can check the shape claims against the
    /// symbols themselves, where no tint is involved.
    nonisolated static func symbol(for state: MarkState) -> String {
        switch state {
        case .unviewed: "app"
        case .partiallyViewed: "checkmark.app"
        case .pending: "app.dashed"
        case .viewed: "checkmark.app.fill"
        }
    }
}

#if DEBUG
#Preview("States") {
    ThemedPreview { _ in ViewedCheckboxStates() }
}

#Preview("Marking") {
    ThemedPreview { theme in
        HStack(spacing: 8) {
            ViewedCheckbox(state: .pending)
            Text("marking…")
        }
        .font(theme.fonts.label)
        .foregroundStyle(theme.colors.codeForeground)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(12)
        .background(theme.colors.paneBackground)
    }
}

/// Rendered by the preview above and by the snapshot suite (see `ComponentCatalog`). A
/// `.grayscale(1)` variant was tried and dropped — `cacheDisplay` drops colour filters, so it came
/// out byte-identical to this one; `ViewedCheckboxTests` checks the shape claim instead.
struct ViewedCheckboxStates: View {
    @Environment(\.theme) private var theme

    /// `.pending` is deliberately absent from the snapshot catalogue's copy of this — it animates,
    /// and `cacheDisplay` would freeze whichever frame it happened to catch, giving a reference
    /// image that never matches twice. It belongs in the preview, where the look is judged.
    private static let states: [(label: String, state: MarkState)] = [
        ("viewed", .viewed),
        ("partially viewed", .partiallyViewed),
        ("not viewed", .unviewed)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Self.states, id: \.label) { state in
                HStack(spacing: 8) {
                    ViewedCheckbox(state: state.state)
                    Text(state.label)
                }
            }
        }
        .font(theme.fonts.label)
        .foregroundStyle(theme.colors.codeForeground)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(12)
        .background(theme.colors.paneBackground)
    }
}

// The one place the three arrivals can be watched — out of nothing into orange, orange into green,
// and out of nothing into green — since a still image cannot show any of them and the snapshot
// catalogue must not try: `cacheDisplay` would freeze whichever frame it caught.
#Preview("Draw on") {
    @Previewable @State var step = 0
    let cycle: [MarkState] = [.unviewed, .partiallyViewed, .pending, .viewed]

    ThemedPreview { theme in
        VStack(spacing: 12) {
            ViewedCheckbox(state: cycle[step % cycle.count])
            Text(String(describing: cycle[step % cycle.count]))
            Button("Next") { step += 1 }
        }
        .font(theme.fonts.label)
        .foregroundStyle(theme.colors.codeForeground)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(12)
        .background(theme.colors.paneBackground)
    }
}
#endif
