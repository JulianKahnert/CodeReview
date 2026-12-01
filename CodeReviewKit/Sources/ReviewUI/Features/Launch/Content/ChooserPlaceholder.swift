import Foundation

/// What an answered chooser group with no rows says in place of them.
public enum ChooserPlaceholder: Equatable, Sendable {
    /// The group's own wording: there is nothing in it.
    case empty
    /// The owner filter left nothing in it.
    case nothingFrom(String)
}
