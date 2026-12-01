import SwiftUI

/// A security-scoped grant: the button that opens the panel, the path it granted, and the help
/// that says what the grant buys — the shape every Settings grant uses.
struct GrantRow: View {
    let title: String
    let buttonTitle: String
    let path: String?
    var help: String?
    var choose: () -> Void = {}
    var forget: () -> Void = {}
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(title)
                Spacer(minLength: 20)
                Button(buttonTitle, action: choose)
                // Forget is conditional on a path being present, exactly as the grant itself is.
                if path != nil {
                    Button("Forget", action: forget)
                }
            }
            if let path {
                Text(path)
                    .font(theme.fonts.label)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            if let help {
                Text(help)
                    .font(theme.fonts.label)
                    .foregroundStyle(theme.colors.secondaryForeground)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 2)
    }
}

#if DEBUG
#Preview("Grant row") {
    ThemedPreview { _ in
        Form {
            Section("Granted") {
                GrantRow(
                    title: "DerivedData folder",
                    buttonTitle: "Choose…",
                    path: "/Users/demo/Library/Developer/Xcode/DerivedData",
                    help: "Lets the app find the project on its own."
                )
            }
            Section("Not granted") {
                GrantRow(title: "DerivedData folder", buttonTitle: "Choose…", path: nil)
            }
        }
        .formStyle(.grouped)
        .frame(width: 420)
    }
}
#endif
