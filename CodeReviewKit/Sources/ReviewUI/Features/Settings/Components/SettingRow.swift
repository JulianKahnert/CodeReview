import SwiftUI

/// Title left, control right, help underneath — the row shape every grouped `Section` in
/// Settings uses inside its rounded container.
struct SettingRow<Control: View>: View {
    var title: String?
    var help: String?
    @ViewBuilder var control: Control
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                if let title {
                    Text(title)
                }
                Spacer(minLength: 20)
                control
            }
            if let help {
                Text(.init(help))
                    .font(theme.fonts.label)
                    .foregroundStyle(theme.colors.secondaryForeground)
                    // Ideal height, which is what a grouped `Form` sizes a row by, would
                    // otherwise be short of the wrapped text — the last line ends in an ellipsis.
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 2)
    }
}

#if DEBUG
#Preview("Setting row") {
    ThemedPreview { _ in
        Form {
            Section("With help") {
                SettingRow(title: "Show animations", help: "Turn the motion off or on.") {
                    Toggle("", isOn: .constant(true)).labelsHidden()
                }
            }
            Section("Without help") {
                SettingRow(title: "Watch the clipboard") {
                    Toggle("", isOn: .constant(false)).labelsHidden()
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 420)
    }
}
#endif
