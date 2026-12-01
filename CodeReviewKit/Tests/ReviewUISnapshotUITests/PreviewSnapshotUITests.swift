import AppKit
import SnapshotTesting
import SwiftUI
import Testing

@testable import ReviewUI

/// Renders every screen in `PreviewCatalog` and compares it against a committed
/// reference image, so reviewing a change to this app means looking at the result
/// rather than at the SwiftUI that produces it.
///
/// Recorded with Xcode 26.6 on macOS 26 (Apple silicon). Rendering differences between
/// toolchains are real, so a version bump that moves pixels is a deliberate re-record
/// in its own commit.
@Suite("Preview snapshots", .snapshots(record: .missing), .fetchedReferences)
@MainActor
struct PreviewSnapshotUITests {
    @Test("Every catalogued screen matches its reference image", arguments: PreviewCatalog.all)
    func catalogueMatchesReferences(testCase: PreviewCase) async {
        let screen = PreviewCatalog.screen(for: testCase)
        await screen.settle()

        let controller = NSHostingController(rootView: screen.view.pinningTheAccent())
        controller.view.frame = CGRect(origin: .zero, size: testCase.size)
        // Set the appearance too: the catalogue pins `colorScheme` for SwiftUI, while
        // anything AppKit draws follows the hosting view's appearance instead.
        controller.view.appearance = NSAppearance(named: testCase.appearance == .dark ? .darkAqua : .aqua)

        if testCase.focus == .insert || testCase.fileAnchoredInsert {
            // Motion is pinned off above, so the card's transition itself is instant — what
            // still needs real turns is SwiftUI applying the conditional's own insertion to the
            // window-less host at all, unrelated to any animation.
            for _ in 0..<10 {
                controller.view.layoutSubtreeIfNeeded()
                try? await Task.sleep(for: .milliseconds(20))
            }
        }

        assertSnapshot(
            of: controller,
            // Every pixel has to match, each by a hair rather than exactly: a *fraction* of
            // pixels differing freely would let a column of wrong status letters through.
            as: .image(precision: 1, perceptualPrecision: 0.98, size: testCase.size, scale: 2),
            named: testCase.id
        )
    }
}
