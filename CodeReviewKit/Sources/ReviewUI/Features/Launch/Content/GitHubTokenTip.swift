import SwiftUI
import TipKit

/// The chooser's one tip: no token is stored (*Set up a GitHub token*). Whether it is warranted
/// is `LaunchFeature`'s to resolve; whether it has been closed is TipKit's.
struct GitHubTokenTip: Tip {
    static let openSettingsActionID = "openSettings"

    var title: Text { Text("No usable GitHub token") }

    var message: Text? {
        Text("Reviewing a pull request needs one. A local repository needs none.")
    }

    var image: Image? { Image(systemName: "key.slash") }

    /// No `perform:` handler: the click is handled where the tip is rendered, which is the only
    /// place that can reach SwiftUI's `openSettings`.
    var actions: [Action] {
        Action(id: Self.openSettingsActionID, title: "Set Up a Token…")
    }
}
