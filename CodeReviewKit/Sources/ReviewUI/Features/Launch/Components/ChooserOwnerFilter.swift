import SwiftUI

/// Whose reviews the chooser shows, as a pop-up: *All*, then every owner in its data.
struct ChooserOwnerFilter: View {
    let owners: [String]
    /// `nil` is *All*.
    var selection: Binding<String?>

    var body: some View {
        Picker("Owner", selection: selection) {
            Text("All").tag(String?.none)
            Divider()
            ForEach(owners, id: \.self) { owner in
                Text(owner).tag(String?.some(owner))
            }
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .fixedSize()
        // A filter, not a stop on the way to the rows: the keyboard stays in the list.
        .focusable(false)
    }
}

#if DEBUG
#Preview("Owner filter") {
    ThemedPreview { _ in
        ChooserOwnerFilter(owners: ["apple", "JulianKahnert", "octo"], selection: .constant("JulianKahnert"))
            .padding()
    }
}
#endif
