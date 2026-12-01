import AppKit
import SnapshotTesting
import SwiftUI
import Testing

@testable import ReviewUI

/// The same contract as `PreviewSnapshotUITests`, one level down: a component that renders
/// nowhere else in the catalogued screens — the cursor bar in isolation, the pane chrome in
/// both focus states — still ships a reference image.
@Suite("Component snapshots", .snapshots(record: .missing), .fetchedReferences)
@MainActor
struct ComponentSnapshotUITests {
    @Test("Every catalogued component matches its reference image", arguments: ComponentCatalog.all)
    func catalogueMatchesReferences(testCase: ComponentCase) {
        let controller = NSHostingController(rootView: ComponentCatalog.view(for: testCase).pinningTheAccent())
        controller.view.frame = CGRect(origin: .zero, size: testCase.size)
        controller.view.appearance = NSAppearance(named: testCase.appearance == .dark ? .darkAqua : .aqua)

        assertSnapshot(
            of: controller,
            as: .image(precision: 1, perceptualPrecision: 0.98, size: testCase.size, scale: 2),
            named: testCase.id
        )
    }
}
