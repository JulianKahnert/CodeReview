import ComposableArchitecture
import Foundation
import Models
import Testing

@testable import ReviewUI

/// `MarkingFeature`'s own mechanics — target identity, in-flight swallowing, and the
/// `review:`/file-existence guards on a landed answer. The fold, checkbox and progress
/// *display* that a mark drives lives in `DiffFeatureTests`/`FileTreeFeatureTests` instead:
/// this suite only proves what `marksInFlight`/`markFailure` themselves do.
@Suite("Marking feature")
@MainActor
struct MarkingFeatureTests {
    private func makeState(
        review: ReviewRef = .demoRepository,
        files: [ChangedFile] = [],
        marksInFlight: Set<String> = [],
        markFailure: MarkFailureContent? = nil
    ) -> MarkingFeature.State {
        var state = MarkingFeature.State(
            review: review,
            marksInFlight: Shared(value: marksInFlight),
            files: files
        )
        state.markFailure = markFailure
        return state
    }

    @Test("A second Space on a mark that has not answered yet is swallowed")
    func aSecondRequestOnAMarkInFlightIsSwallowed() async {
        let file = changed("a.txt", hunks: 2)
        let target = MarkTarget.hunk(file, file.hunks[0])
        var client = ReviewAdapter.quiet
        client.setViewed = { _, _, _ in
            // Held open, because the point is a request arriving while the seam genuinely
            // has not answered.
            try await Task.sleep(for: .seconds(3_600))
        }
        let store = TestStore(initialState: makeState(files: [file])) {
            MarkingFeature()
        } withDependencies: {
            $0.reviewAdapter = client
        }

        let request = await store.send(.markRequested(target, viewed: true, review: .demoRepository)) {
            $0.$marksInFlight.withLock { _ = $0.insert(target.key) }
        }
        await store.receive(\.delegate.began)

        // Swallowed: resolving the intent again would read the state the first request has not
        // flipped yet and stage the same region twice — nothing is inserted twice and nothing
        // is delegated a second time.
        await store.send(.markRequested(target, viewed: true, review: .demoRepository))

        await request.cancel()
    }

    @Test("Two hunks of one file are different marks, and a whole-file mark is a third thing again")
    func aMarkIsIdentifiedByItsTarget() async {
        let file = changed("a.txt", hunks: 2)
        var client = ReviewAdapter.quiet
        client.setViewed = { _, _, _ in try await Task.sleep(for: .seconds(3_600)) }
        let hunk0 = MarkTarget.hunk(file, file.hunks[0])
        let hunk1 = MarkTarget.hunk(file, file.hunks[1])
        let whole = MarkTarget.file(file)
        let store = TestStore(initialState: makeState(files: [file])) {
            MarkingFeature()
        } withDependencies: {
            $0.reviewAdapter = client
        }

        // Marking two hunks in quick succession is ordinary review speed, so they must not
        // gate each other — the seam serialises the writes instead.
        let first = await store.send(.markRequested(hunk0, viewed: true, review: .demoRepository)) {
            $0.$marksInFlight.withLock { _ = $0.insert(hunk0.key) }
        }
        await store.receive(\.delegate.began)

        let second = await store.send(.markRequested(hunk1, viewed: true, review: .demoRepository)) {
            $0.$marksInFlight.withLock { _ = $0.insert(hunk1.key) }
        }
        await store.receive(\.delegate.began)

        let third = await store.send(.markRequested(whole, viewed: true, review: .demoRepository)) {
            $0.$marksInFlight.withLock { _ = $0.insert(whole.key) }
        }
        await store.receive(\.delegate.began)

        #expect(store.state.marksInFlight == [hunk0.key, hunk1.key, whole.key])

        await first.cancel()
        await second.cancel()
        await third.cancel()
    }

    @Test("A mark clears once it lands, so the next request on it succeeds again")
    func aClearedMarkCanBeRequestedAgain() async {
        let file = changed("a.txt", hunks: 1)
        let target = MarkTarget.hunk(file, file.hunks[0])
        let store = TestStore(initialState: makeState(files: [file])) {
            MarkingFeature()
        } withDependencies: {
            $0.reviewAdapter = ReviewAdapter.quiet.takingMarks()
        }
        // Non-exhaustive: `.began` and the seam's `.markApplied` are two effects racing over the
        // same `marksInFlight` box, and a client that answers with no real latency does not
        // guarantee which one the store observes first. The outcome, not the
        // interleaving, is what this test is about.
        store.exhaustivity = .off

        await store.send(.markRequested(target, viewed: true, review: .demoRepository))
        await store.finish()
        await store.skipReceivedActions()
        #expect(store.state.marksInFlight.isEmpty)

        // A swallowed second request would emit no `.began` at all (as the in-flight test above
        // proves) — receiving one here is what tells the two requests apart.
        await store.send(.markRequested(target, viewed: true, review: .demoRepository))
        await store.receive(\.delegate.began)
        await store.finish()
        await store.skipReceivedActions()
    }

    @Test("A refused mark clears the in-flight entry and delegates the refusal", .tags(.markFailure))
    func aRefusedMarkDelegatesRefused() async {
        let file = changed("a.txt", hunks: 1)
        let target = MarkTarget.hunk(file, file.hunks[0])
        let store = TestStore(
            initialState: makeState(files: [file], marksInFlight: [target.key])
        ) {
            MarkingFeature()
        }

        await store.send(.markFailed(target, message: "it has unresolved merge conflicts.", review: .demoRepository)) {
            $0.$marksInFlight.withLock { _ = $0.remove(target.key) }
            $0.markFailure = MarkFailureContent(path: "a.txt", detail: "it has unresolved merge conflicts.")
        }
        await store.receive(\.delegate.refused)
    }

    @Test("A mark answered after the review moved to another repository is ignored")
    func aLateAnswerFromAnotherRepositoryIsIgnored() async {
        let file = changed("a.txt", hunks: 2)
        let target = MarkTarget.file(file)
        let store = TestStore(initialState: makeState(files: [file])) {
            MarkingFeature()
        }
        // `AppFeature` replaces the review non-nil → non-nil, so nothing cancels the effect the
        // repository the reviewer left had in flight — and both its answers name that repository.
        let elsewhere = ReviewRef.workingTree(GrantID())

        await store.send(.markApplied(target, true, review: elsewhere))
        await store.send(.markFailed(target, message: "it has unresolved merge conflicts.", review: elsewhere))
    }

    // MARK: - m4: a landed mark for a file that has already left the diff

    @Test("A landed mark for a file that has already left the diff does not clear an older refusal banner")
    func aLandedMarkForAVanishedFileLeavesTheBannerAlone() async {
        let file = changed("a.txt", hunks: 1)
        let target = MarkTarget.hunk(file, file.hunks[0])
        // The file itself is not in `files` any more — a live update removed it while the mark
        // was in flight — and an older refusal is still on screen.
        let store = TestStore(
            initialState: makeState(files: [], marksInFlight: [target.key], markFailure: MarkFailureContent(path: "b.txt", detail: "an older refusal"))
        ) {
            MarkingFeature()
        }

        await store.send(.markApplied(target, true, review: .demoRepository)) {
            $0.$marksInFlight.withLock { _ = $0.remove(target.key) }
        }
        // Delegated all the same: the parent's `applyMark` leaves a vanished file alone, but the
        // read still restarts, which is what a landed mark always did.
        await store.receive(\.delegate.applied)

        #expect(store.state.markFailure == MarkFailureContent(path: "b.txt", detail: "an older refusal"))
    }
}
