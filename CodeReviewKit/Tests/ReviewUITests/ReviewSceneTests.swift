import Testing

@testable import ReviewUI

/// The autosave is AppKit's to get right; what is pinned here is the identity it saves under.
/// Changing the id resets every reviewer's window shape, so it is a deliberate act with a
/// failing test rather than a rename.
@Suite("Review scene identity")
struct ReviewSceneTests {
    @Test("The scene id is a stable literal", .tags(.rememberedWindowFrame))
    func theIdIsStable() {
        #expect(ReviewScene.id == "review")
    }

    @Test("The scene id carries no runtime address", .tags(.rememberedWindowFrame))
    func theIdIsNotDerivedFromATypeName() {
        // The bug this replaces: the name SwiftUI derived from the root view's type carried
        // `(unknown context at $…)`, which is a different key on every launch.
        #expect(ReviewScene.id.contains("$") == false)
        #expect(ReviewScene.id.contains("unknown context") == false)
    }
}
