import SwiftUI

/// A path as Xcode's jump bar spells it: the folders leading to a file, then its own name
/// carrying the focus emphasis (ADR-002). Shared by the diff band and the editing card, so a
/// path is spelled one way in the app.
struct PathBreadcrumb: View {
    let folders: [String]
    let name: String
    let isFocused: Bool
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 5) {
            // By position, not by name: a path repeats its own folder names often enough
            // (`Sources/CodeReviewKit/…/CodeReviewKit`) that the name is not an identity.
            ForEach(Array(folders.enumerated()), id: \.offset) { offset, folder in
                Text(folder)
                    .foregroundStyle(theme.colors.secondaryForeground)
                    // Rising with the position, so a band too narrow for the path spends its
                    // *head* — the segments are separate `Text`s and each truncates on its own.
                    .layoutPriority(Double(offset))
                Image(systemName: "chevron.compact.right")
                    .font(theme.fonts.caption)
                    .foregroundStyle(theme.colors.secondaryForeground)
            }
            Text(name)
                .font(theme.fonts.title(isFocused: isFocused))
                .foregroundStyle(theme.colors.title(isFocused: isFocused))
                // Above every folder: the file's own name is what identifies the row.
                .layoutPriority(Double(folders.count))
        }
    }
}

#if DEBUG
#Preview {
    ThemedPreview { _ in
        VStack(alignment: .leading, spacing: 12) {
            PathBreadcrumb(folders: ["Sources", "ReviewUI", "Features"], name: "ReviewView.swift", isFocused: true)
            PathBreadcrumb(folders: ["Sources", "ReviewUI", "Features"], name: "ReviewView.swift", isFocused: false)
            PathBreadcrumb(folders: [], name: "README.md", isFocused: true)
        }
        .padding()
    }
}
#endif
