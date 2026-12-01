import Foundation
import Models

/// Which row of the chooser is highlighted. One `List` has one selection type, and the
/// groups address different things.
public enum ChooserSelection: Hashable, Sendable {
    case request(URL)
    case ownPullRequest(URL)
    case recent(RecentReview.ID)
}
