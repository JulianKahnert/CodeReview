import SwiftUI

/// The Locations pane's body: the one grant `o` needs to open a repository that is somebody's
/// package.
struct LocationsSection: View {
    var derivedDataPath: String?
    var chooseDerivedData: () -> Void = {}
    var forgetDerivedData: () -> Void = {}

    var body: some View {
        Section("Open in Xcode") {
            GrantRow(
                title: "DerivedData folder",
                buttonTitle: "Choose DerivedData Folder…",
                path: derivedDataPath,
                help: "O opens the file you are reading in Xcode. With Xcode's DerivedData "
                    + "folder granted, the project that uses the repository is found on its "
                    + "own — a package inside a larger workspace opens in that workspace.",
                choose: chooseDerivedData,
                forget: forgetDerivedData
            )
        }
    }
}

#if DEBUG
#Preview("Locations section") {
    ThemedPreview { _ in
        Form {
            LocationsSection(derivedDataPath: "/Users/demo/Library/Developer/Xcode/DerivedData")
        }
        .formStyle(.grouped)
        .frame(width: 420)
    }
}
#endif
