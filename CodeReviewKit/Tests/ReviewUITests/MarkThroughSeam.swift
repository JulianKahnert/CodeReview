import ComposableArchitecture
import Models

@testable import ReviewUI

extension ReviewAdapter {
    /// The same seam with an endpoint that takes every mark. `Space` writes into the index
    /// (ADR-009), so a test that presses it needs an answer — the ones about a *refused* mark
    /// script `setViewed` themselves.
    func takingMarks() -> Self {
        var client = self
        client.setViewed = { _, _, _ in }
        return client
    }

    /// One scripted answer per subscription *start*, so a restart — a landed mark, a committed
    /// edit, a context change — sees the next state rather than replaying the first.
    static func rereading(_ states: LockIsolated<[[ChangedFile]]>) -> Self {
        var client = Self()
        client.setViewed = { _, _, _ in }
        client.changes = { _, _, _ in
            AsyncStream { continuation in
                if let next = states.withValue({ $0.isEmpty ? nil : $0.removeFirst() }) {
                    continuation.yield(.success(ChangeSet(files: next)))
                }
                continuation.finish()
            }
        }
        return client
    }

    /// A seam that re-reads nothing. A landed mark restarts the subscription, so a case that is
    /// about the state a press *leaves* would otherwise trip the unimplemented report on `changes`;
    /// the cases that are about the re-read script it themselves.
    static var quiet: Self {
        var client = Self()
        client.changes = { _, _, _ in .finished }
        return client
    }
}

extension TestStore<ReviewFeature.State, ReviewFeature.Action> {
    @MainActor
    static func marking(
        _ state: ReviewFeature.State,
        _ client: ReviewAdapter = .quiet
    ) -> TestStoreOf<ReviewFeature> {
        TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = client.takingMarks()
            $0.continuousClock = ImmediateClock()
        }
    }

    /// `Space` and the round trip it now takes through `MarkingFeature` and `DiffFeature` before it
    /// settles — non-exhaustive, scoped to just this press, because the fold state
    /// those hops mutate is reachable only through the production reducer, not through an assert
    /// closure. The explicit receive is what keeps the press honest: it says the mark *landed*,
    /// which the settling sweep on its own would let a refusal pass for.
    func pressSpace(
        fileID: StaticString = #fileID,
        file filePath: StaticString = #filePath,
        line: UInt = #line,
        column: UInt = #column
    ) async {
        let previous = exhaustivity
        exhaustivity = .off
        defer { exhaustivity = previous }
        await send(.keyPressed(KeyInput(.space)), fileID: fileID, file: filePath, line: line, column: column)
        await receive(\.marking.markApplied, fileID: fileID, file: filePath, line: line, column: column)
        await settle(fileID: fileID, file: filePath, line: line, column: column)
    }
}
