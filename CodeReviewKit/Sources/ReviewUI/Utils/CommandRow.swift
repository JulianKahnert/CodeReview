import SwiftUI

/// A line to paste, on the keycap background, that copies itself on click — the shape the token
/// prompt's `gh auth token` row and the terminal card's alias line share (ADR-012).
struct CommandRow: View {
    let command: String
    var didCopy = false
    var onCopy: () -> Void = {}
    @Environment(\.theme) private var theme

    var body: some View {
        Button(action: onCopy) {
            HStack(spacing: 6) {
                Spacer(minLength: 0)
                Text(command)
                    .font(theme.fonts.code)
                    .foregroundStyle(theme.colors.codeForeground)
                Image(systemName: didCopy ? "checkmark" : "doc.on.doc")
                    .font(theme.fonts.caption)
                    .foregroundStyle(theme.colors.focus)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            // The keycap fill, because this is a thing to be typed or run — the same surface the
            // `?` overlay puts under a key.
            .background(theme.colors.keycapBackground, in: .rect(cornerRadius: 5))
        }
        .buttonStyle(.plain)
        .help("Copy the command")
    }
}

#if DEBUG
#Preview("Command row") {
    ThemedPreview { _ in
        VStack(alignment: .leading, spacing: 16) {
            CommandRow(command: "alias codereview='open -b de.JulianKahnert.CodeReview'")
            CommandRow(command: "alias codereview='open -b de.JulianKahnert.CodeReview'", didCopy: true)
        }
        .padding(16)
        .frame(width: 480)
    }
}
#endif
