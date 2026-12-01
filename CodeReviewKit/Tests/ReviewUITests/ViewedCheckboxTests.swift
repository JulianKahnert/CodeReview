import AppKit
import Models
import Testing

@testable import ReviewUI

/// The claims `ViewedCheckbox` makes about its glyphs, checked against the symbols rather than
/// against a screenshot — a rendered comparison would have the tint in it, which is exactly what
/// these assertions have to be blind to.
@Suite("Viewed checkbox")
struct ViewedCheckboxTests {
    @Test("A round trip that ends on the glyph it started from is not drawn on, in either leg")
    func anUnchangedGlyphArrivesWithoutMotion() {
        // The second of three hunks marked in a file that stays partially viewed: the same
        // checkmark stands before and after, so neither leg of the round trip is drawn.
        #expect(ViewedCheckbox.drawsItsArrival(at: .partiallyViewed, comingFrom: .partiallyViewed) == false)
        #expect(ViewedCheckbox.drawsItsArrival(at: .pending, comingFrom: .partiallyViewed) == false)
        #expect(ViewedCheckbox.drawsItsArrival(at: .viewed, comingFrom: .partiallyViewed))
        #expect(ViewedCheckbox.drawsItsArrival(at: .partiallyViewed, comingFrom: .unviewed))
    }

    @Test("The states are told apart by shape, not only by colour")
    func theStatesDifferInShape() throws {
        let images = try MarkState.allCases.map { try symbol(for: $0) }

        // A system symbol image is a template: it carries coverage and no colour at all. So this
        // fails the moment two states differ only in tint, which the accessibility constraint
        // forbids ("status must never be conveyed by colour alone").
        let coverage = images.map(\.tiffRepresentation)
        #expect(Set(coverage).count == coverage.count)
    }

    @Test("Toggling the checkbox cannot shift the row beside it")
    func theStatesAreTheSameSize() throws {
        let sizes = try MarkState.allCases.map { try symbol(for: $0).size }

        // Every glyph comes from the same `app` family. If one were wider, marking a hunk would
        // move the text on its row — and both panes reserve their cursor width for exactly that
        // reason (ADR-003).
        #expect(Set(sizes.map(\.width)).count == 1)
        #expect(Set(sizes.map(\.height)).count == 1)
    }

    private func symbol(for state: MarkState, sourceLocation: SourceLocation = #_sourceLocation) throws -> NSImage {
        let name = ViewedCheckbox.symbol(for: state)
        return try #require(
            NSImage(systemSymbolName: name, accessibilityDescription: nil),
            "\(name) is not a system symbol on this OS",
            sourceLocation: sourceLocation
        )
    }
}
