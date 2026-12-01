import SwiftUI
import TipKit

/// The chooser's second tip: an empty **Recent** offers to build and open the example repository.
/// Whether it is warranted is `LaunchFeature`'s to resolve; whether it is closed is TipKit's.
struct ExampleRepositoryTip: Tip {
    static let createActionID = "createExampleRepository"

    var title: Text { Text("Start with an example") }

    var message: Text? {
        Text(
            "A small Swift repository with one commit and uncommitted changes of every kind — "
                + "edits, moves, a deletion, new files. It is rebuilt from scratch each time."
        )
    }

    var image: Image? { Image(systemName: "shippingbox") }

    /// No `perform:` handler: the click is handled where the tip is rendered, which is the only
    /// place that can reach the reducer.
    var actions: [Action] {
        Action(id: Self.createActionID, title: "Create Example Repository")
    }
}
