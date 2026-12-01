import SwiftUI

/// The field as a reference image sees it: `.searchable` renders nothing into the `isCapturing`
/// `HStack` that `cacheDisplay` captures, so this static row draws it in that place instead
/// (*Find a file by name*). Mounted unconditionally, exactly as the real field is always on
/// screen — a reference set drawing it only while searching would depict a sidebar the app does
/// not have, and hide a layout regression in the field from every screen but two. Never
/// interactive: no `TextField`, no `@FocusState`, no key handling.
struct FileSearchStandIn: View {
    let query: String
    let hasNoMatches: Bool
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(theme.colors.secondaryForeground)
                Text(query.isEmpty ? "Find a file" : query)
                    .font(theme.fonts.label)
                    .foregroundStyle(query.isEmpty ? theme.colors.secondaryForeground : theme.colors.codeForeground)
            }
            if hasNoMatches {
                Text("No files match")
                    .font(theme.fonts.caption)
                    .foregroundStyle(theme.colors.secondaryForeground)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
    }
}

#if DEBUG
#Preview("File search stand-in") {
    ThemedPreview { _ in FileSearchStandInStates() }
}

#Preview("File search stand-in · dark") {
    ThemedPreview(.dark) { _ in FileSearchStandInStates() }
}

/// The stand-in's three states — empty (its everyday look, since it is always on screen),
/// narrowing the list, and a query nothing matches — rendered by the previews above. The
/// screen-level reference is `PreviewCatalog`'s `.nestedFolders` cases.
struct FileSearchStandInStates: View {
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 0) {
            FileSearchStandIn(query: "", hasNoMatches: false)
            Divider()
            FileSearchStandIn(query: "File", hasNoMatches: false)
            Divider()
            FileSearchStandIn(query: "zzz", hasNoMatches: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(theme.colors.sidebarBackground)
    }
}
#endif
