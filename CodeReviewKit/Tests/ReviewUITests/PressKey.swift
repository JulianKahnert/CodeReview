import ComposableArchitecture

@testable import ReviewUI

/// A keystroke, spelled as the reviewer's finger and nothing else. Every review test drives
/// the store the way the keyboard does — the store is the only thing that knows what a key
/// means, so a test that reached for `.motion` or `.editStarted` would be re-stating the
/// keymap it is supposed to be checking (ADR-008).
extension TestStore<ReviewFeature.State, ReviewFeature.Action> {
    /// The source location is threaded through so a failed expectation reports at the
    /// keystroke that caused it, not inside this helper.
    @discardableResult
    func press(
        _ key: KeyInput.Key,
        _ modifiers: KeyInput.Modifiers = [],
        fileID: StaticString = #fileID,
        file filePath: StaticString = #filePath,
        line: UInt = #line,
        column: UInt = #column,
        assert updateStateToExpectedResult: ((_ state: inout ReviewFeature.State) throws -> Void)? = nil
    ) async -> TestStoreTask {
        await send(
            .keyPressed(KeyInput(key, modifiers)),
            assert: updateStateToExpectedResult,
            fileID: fileID,
            file: filePath,
            line: line,
            column: column
        )
    }

    /// Drains a multi-hop delegate chain a single press can now start —
    /// `finish()` alone only waits for a genuine async effect (a write, a mark's round trip);
    /// the `.send`-chained actions in between (`insertRequested` → `.delegate(.entered)`, a
    /// commit's `.exited`/`.writeSettled`, a click's `.selectionRequested`) sit queued behind
    /// it until something consumes them, which `skipReceivedActions` does in one sweep. Scoped
    /// to non-exhaustive mode: the hops themselves are asserted where they are now resolved,
    /// in each child's own test file, not by re-deriving them here.
    func settle(
        fileID: StaticString = #fileID,
        file filePath: StaticString = #filePath,
        line: UInt = #line,
        column: UInt = #column
    ) async {
        await finish(fileID: fileID, file: filePath, line: line, column: column)
        await skipReceivedActions(strict: false, fileID: fileID, file: filePath, line: line, column: column)
    }

    /// A press followed by `settle()` — the shape almost every non-exhaustive interaction in
    /// this suite takes.
    @discardableResult
    func press(
        settling key: KeyInput.Key,
        _ modifiers: KeyInput.Modifiers = [],
        fileID: StaticString = #fileID,
        file filePath: StaticString = #filePath,
        line: UInt = #line,
        column: UInt = #column
    ) async -> TestStoreTask {
        let task = await press(key, modifiers, fileID: fileID, file: filePath, line: line, column: column)
        await settle(fileID: fileID, file: filePath, line: line, column: column)
        return task
    }
}

/// The same keystroke against a live store, for the suites that need a real view hierarchy
/// around it rather than a `TestStore`'s assertions.
extension Store<ReviewFeature.State, ReviewFeature.Action> {
    @discardableResult
    func press(_ key: KeyInput.Key, _ modifiers: KeyInput.Modifiers = []) -> StoreTask {
        send(.keyPressed(KeyInput(key, modifiers)))
    }
}
