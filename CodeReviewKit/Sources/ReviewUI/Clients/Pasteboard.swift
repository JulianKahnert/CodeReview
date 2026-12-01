import AppKit
import Dependencies
import DependenciesMacros

/// Putting text where the rest of the system can reach it, and looking at what is already there.
///
/// A client rather than an `NSPasteboard` call in a view body, so what a click *does* is the
/// reducer's and a test can read what was written. It became worth having when the same click grew
/// a second errand — the file opening in Xcode — and one of the two was a dependency
/// while the other was not.
@DependencyClient
public struct Pasteboard: Sendable {
    public var write: @Sendable (_ text: String) -> Void
    /// The pasteboard's own change counter — what says whether there is anything new to look at.
    public var changeCount: @Sendable () -> Int = { 0 }
    /// The web address on the pasteboard, or `nil`.
    public var webURL: @Sendable () async -> URL?
}

extension Pasteboard: TestDependencyKey {
    /// Nothing is written: a test process shares the machine's pasteboard with whoever is using it,
    /// and a suite that clobbered it would be a suite nobody runs twice. Count zero: nothing to look at.
    public static let testValue = Self(write: { _ in }, changeCount: { 0 }, webURL: { nil })

    #if DEBUG
    public static let previewValue = Self(write: { _ in }, changeCount: { 0 }, webURL: { nil })
    #endif
}

extension Pasteboard: DependencyKey {
    public static let liveValue = Self(
        write: { text in
            // Cleared first, or the old contents survive alongside the new ones in another type.
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        },
        changeCount: { NSPasteboard.general.changeCount },
        webURL: { await readWebURL() }
    )

    /// Two calls, and the order is the point: `detectedPatterns` is documented as answering
    /// *without notifying the person using the app*, `detectedValues` is what macOS asks about.
    private static func readWebURL() async -> URL? {
        let pasteboard = NSPasteboard.general
        let pattern: PartialKeyPath<NSPasteboard.DetectedValues> = \.probableWebURL
        guard pasteboard.accessBehavior != .alwaysDeny,
              let matched = try? await pasteboard.detectedPatterns(for: [pattern]), matched.contains(pattern),
              // Thrown rather than empty where the read was refused, which is a refusal to swallow.
              let detected = try? await pasteboard.detectedValues(for: [pattern]),
              detected.patterns.contains(pattern)
        else { return nil }
        return URL(string: detected.probableWebURL)
    }
}

extension DependencyValues {
    public var pasteboard: Pasteboard {
        get { self[Pasteboard.self] }
        set { self[Pasteboard.self] = newValue }
    }
}
