import ComposableArchitecture

/// The pasteboard change count the app has already acted on — shared, so several windows raise one
/// card between them and a declined offer waits for the next copy.
struct ClipboardWatch: Equatable, Sendable {
    /// A live pasteboard's count is always above zero, so this makes the first activation look.
    var lastLookedAt = 0
}

extension SharedKey where Self == InMemoryKey<ClipboardWatch> {
    static var clipboardWatch: Self { .inMemory("clipboardWatch") }
}
