import AppKit
import Dependencies
import DependenciesMacros
import Foundation

/// Handing a file to the editor the reviewer would fix it in, through `NSWorkspace` rather than
/// by running `xed` — which would be a child process, and gains nothing (ADR-007).
@DependencyClient
public struct ExternalEditor: Sendable {
    /// Opens `file` at `line`, in `project`, or does nothing where there is no editor. Nothing is
    /// reported back: a review does not wait on the other side, and a missing editor simply does less.
    public var open: @Sendable (_ file: URL, _ line: Int?, _ project: URL) -> Void
}

extension ExternalEditor: TestDependencyKey {
    /// A test that is not about the editor must not launch an application; one that is scripts it.
    public static let testValue = Self(open: { _, _, _ in })

    #if DEBUG
    public static let previewValue = Self(open: { _, _, _ in })
    #endif
}

extension ExternalEditor: DependencyKey {
    public static let liveValue = Self.xcode
}

extension DependencyValues {
    public var externalEditor: ExternalEditor {
        get { self[ExternalEditor.self] }
        set { self[ExternalEditor.self] = newValue }
    }
}

extension ExternalEditor {
    /// By bundle identifier, so a beta or a renamed copy resolves and a machine without Xcode
    /// answers `nil` rather than failing a launch.
    public static let xcode = Self(
        open: { file, line, project in
            guard let application = NSWorkspace.shared
                .urlForApplication(withBundleIdentifier: "com.apple.dt.Xcode")
            else { return }
            let event = XedCommand(files: [file], line: line, project: project).event()
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.appleEvent = event
            // No retry: the sandbox carries the event, and a cold launch reports no error
            // to retry on anyway.
            NSWorkspace.shared.open(
                documents(besides: event, for: file),
                withApplicationAt: application,
                configuration: configuration
            )
        }
    )

    /// Alternatives, never both: LaunchServices opens every URL it is given as a document of its
    /// own, so a file named in the event *and* here arrives twice.
    static func documents(besides event: NSAppleEventDescriptor?, for file: URL) -> [URL] {
        event == nil ? [file] : []
    }
}
