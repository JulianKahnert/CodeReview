import Foundation

/// The Settings window's sidebar, one topic per pane the way Xcode splits its own —
/// `navigation` rather than `reviewing`, since in a review app every pane is "reviewing" and
/// what the switch changes is where the cursor goes next.
///
/// `rawValue` is persisted (`SettingsFeature.selectedSectionKey`): the case spellings are a
/// stored format and must not be renamed without a migration.
enum SettingsSection: String, CaseIterable, Identifiable, Hashable {
    case general, navigation, appearance, accounts, git, locations

    /// Falls back to `.general` when the persisted string does not decode — a first run, a
    /// renamed case, or a hand-edited default.
    init(persisted rawValue: String) {
        self = SettingsSection(rawValue: rawValue) ?? .general
    }

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "General"
        case .navigation: "Navigation"
        case .appearance: "Appearance"
        case .accounts: "Accounts"
        case .git: "Git"
        case .locations: "Locations"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .navigation: "arrow.down.right.circle"
        case .appearance: "paintbrush"
        case .accounts: "person.crop.circle"
        case .git: "arrow.triangle.branch"
        case .locations: "folder"
        }
    }
}
