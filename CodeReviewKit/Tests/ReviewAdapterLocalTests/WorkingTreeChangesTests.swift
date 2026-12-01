import Clocks
import Dependencies
import Foundation
import Models
import Testing
import TestSupport

@testable import ReviewAdapterLocal

/// Covers what decides *when* a working-tree review is re-read and *whether* the answer is worth
/// handing on — the second of which is `ChangeStream`'s, shared with every other implementation of
/// the seam. The reading itself is `WorkingTreeRepositoryTests`' subject, so most of this drives a
/// scripted trigger and a test clock; one case goes all the way to a real repository and a real
/// FSEvents stream, because a watcher that never fires would pass every other test here.
@Suite("Working tree changes", .tags(.liveReload))
struct WorkingTreeChangesTests {
    @Test("A burst of events costs one re-read, and an answer that did not change emits nothing")
    func burstCoalescesAndUnchangedAnswersStaySilent() async {
        let clock = TestClock()
        let reads = LockIsolated(0)
        let trigger = ChangeTrigger()
        let stream = withDependencies {
            $0.continuousClock = clock
        } operation: {
            ChangeStream.changes(on: trigger, debounce: .milliseconds(200)) {
                reads.withValue { $0 += 1 }
                return ChangeSet(files: [changed("a.txt")])
            }
        }

        let emissions = LockIsolated(0)
        let consumer = Task {
            for await _ in stream {
                emissions.withValue { $0 += 1 }
            }
        }
        defer { consumer.cancel() }

        await letTheSequenceRun()
        #expect(reads.value == 1)
        #expect(emissions.value == 1)

        for _ in 0..<5 {
            trigger.fire()
        }
        await letTheSequenceRun()
        await clock.advance(by: .seconds(1))
        await letTheSequenceRun()

        // One re-read for the whole burst — a tree-wide formatter must not cost one per
        // file — and no emission at all, because git's answer is the same one.
        #expect(reads.value == 2)
        #expect(emissions.value == 1)
    }

    @Test("Nothing is re-read before the coalescing window has passed")
    func nothingIsReadBeforeTheWindowPasses() async {
        let clock = TestClock()
        let reads = LockIsolated(0)
        let trigger = ChangeTrigger()
        let stream = withDependencies {
            $0.continuousClock = clock
        } operation: {
            ChangeStream.changes(on: trigger, debounce: .milliseconds(200)) {
                reads.withValue { $0 += 1 }
                return ChangeSet(files: [])
            }
        }

        let consumer = Task {
            for await _ in stream {}
        }
        defer { consumer.cancel() }

        await letTheSequenceRun()
        trigger.fire()
        await letTheSequenceRun()
        await clock.advance(by: .milliseconds(199))
        await letTheSequenceRun()

        #expect(reads.value == 1)
    }

    @Test("A changed answer is handed on")
    func changedAnswerIsEmitted() async throws {
        let clock = TestClock()
        let answer = LockIsolated(ChangeSet(files: []))
        let trigger = ChangeTrigger()
        let stream = withDependencies {
            $0.continuousClock = clock
        } operation: {
            ChangeStream.changes(on: trigger, debounce: .milliseconds(200)) { answer.value }
        }

        var results = stream.makeAsyncIterator()
        #expect(try #require(await results.next()).get().files.isEmpty)

        answer.setValue(ChangeSet(files: [changed("a.txt")]))
        trigger.fire()
        await letTheSequenceRun()
        await clock.advance(by: .seconds(1))

        #expect(try #require(await results.next()).get().files.map(\.path) == ["a.txt"])
    }

    @Test("A failure is carried as a value, and the next state still arrives")
    func failureDoesNotEndTheSequence() async throws {
        let error = ReviewError.notARepository(path: "/gone")
        let clock = TestClock()
        let readable = LockIsolated(false)
        let trigger = ChangeTrigger()
        let stream = withDependencies {
            $0.continuousClock = clock
        } operation: {
            ChangeStream.changes(on: trigger, debounce: .milliseconds(200)) {
                guard readable.value else { throw error }
                return ChangeSet(files: [changed("a.txt")])
            }
        }

        var results = stream.makeAsyncIterator()
        let first = try #require(await results.next())
        #expect(throws: error) { try first.get() }

        readable.setValue(true)
        trigger.fire()
        await letTheSequenceRun()
        await clock.advance(by: .seconds(1))

        // The repository became readable again on its own, without being reopened.
        #expect(try #require(await results.next()).get().files.map(\.path) == ["a.txt"])
    }

    @Test("Tearing the watcher down releases the trigger it handed to FSEvents")
    func teardownReleasesTheTrigger() throws {
        let folder = URL.temporaryDirectory.appending(path: "CodeReviewTests-watch-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        weak var trigger: ChangeTrigger?
        let stop: @Sendable () -> Void
        do {
            let strong = ChangeTrigger()
            trigger = strong
            stop = WorkingTreeWatcher.watch(folder, firing: strong)
        }

        // FSEvents holds the trigger by an unbalanced retain until the teardown runs;
        // if that retain ever stops being balanced, the second expectation fails.
        #expect(trigger != nil)
        stop()
        #expect(trigger == nil)
    }

    @Test("An answer that differs only in what is viewed is still a new answer")
    func aChangeInViewedStateIsNotNothing() async {
        let clock = TestClock()
        let reads = LockIsolated(0)
        let trigger = ChangeTrigger()
        let stream = withDependencies {
            $0.continuousClock = clock
        } operation: {
            ChangeStream.changes(on: trigger, debounce: .milliseconds(200)) {
                let read = reads.withValue { count -> Int in
                    count += 1
                    return count
                }
                // The same diff both times: only the index moved under it, which is what a
                // terminal `git add` does.
                var file = changed("a.txt")
                file.setViewed(read > 1)
                return ChangeSet(files: [file])
            }
        }

        let emissions = LockIsolated(0)
        let consumer = Task {
            for await _ in stream {
                emissions.withValue { $0 += 1 }
            }
        }
        defer { consumer.cancel() }

        await letTheSequenceRun()
        #expect(emissions.value == 1)

        trigger.fire()
        await letTheSequenceRun()
        await clock.advance(by: .milliseconds(200))
        await letTheSequenceRun()

        // Staged-ness is part of the state whose change is visible (ADR-009), so an event that
        // moves no diff content is precisely *not* nothing. `[ChangedFile]` equality carries
        // `isViewed`, which is what makes the dedupe let this through.
        #expect(reads.value == 2)
        #expect(emissions.value == 2)
    }

    @Test("A terminal `git add` mid-review reaches the sequence as a viewed hunk", .timeLimit(.minutes(1)))
    func aRealStageReachesTheSequence() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit(["a.txt": "one\n"])
            let stream = withDependencies {
                $0.continuousClock = ContinuousClock()
            } operation: {
                ReviewAdapter.libGit2.changes(
                    .workingTree(WorkingTreeGrants.grantForTesting(repository.root)),
                    .default,
                    .all
                )
            }

            var results = stream.makeAsyncIterator()
            #expect(try #require(await results.next()).get().files.isEmpty)

            try repository.write("two\n", to: "a.txt")
            let unstaged = try #require(await results.next()).get().files
            #expect(unstaged.map(\.isViewed) == [false])

            // The watcher's root covers `.git`, so an index write arrives the way a worktree write
            // does — and nothing else about the diff changed.
            try repository.git(["add", "a.txt"])

            let staged = try #require(await results.next()).get().files
            #expect(staged.map(\.path) == ["a.txt"])
            #expect(staged.map(\.isViewed) == [true])
            #expect(staged.first?.hunks.allSatisfy(\.isViewed) == true)
        }
    }

    @Test("A file written on disk reaches the sequence", .timeLimit(.minutes(1)))
    func aRealChangeReachesTheSequence() async throws {
        try await withTemporaryRepository { repository in
            let stream = withDependencies {
                $0.continuousClock = ContinuousClock()
            } operation: {
                ReviewAdapter.libGit2.changes(
                    .workingTree(WorkingTreeGrants.grantForTesting(repository.root)),
                    .default,
                    .all
                )
            }

            var results = stream.makeAsyncIterator()
            #expect(try #require(await results.next()).get().files.isEmpty)

            try repository.write("print(\"hi\")\n", to: "Sources/new.swift")

            #expect(try #require(await results.next()).get().files.map(\.path) == ["Sources/new.swift"])
        }
    }
}

/// The sequence runs on a task of its own, so a test has to give the scheduler a turn
/// before asserting on what it did — or deliberately did not — do.
private func letTheSequenceRun() async {
    for _ in 0..<10 {
        await Task.yield()
    }
    try? await Task.sleep(for: .milliseconds(20))
}

/// A one-line modification — all this file's dedupe assertions need from a `ChangedFile`.
/// Duplicated from `ReviewUITests/ReviewFeatureTests.swift`'s fuller fixture builder, which a
/// test target cannot see.
private func changed(_ path: String, _ text: String = "changed") -> ChangedFile {
    ChangedFile(
        path: path,
        change: .modified,
        diff: .text([
            DiffHunk(
                id: 0,
                oldStart: 1,
                oldCount: 1,
                newStart: 1,
                newCount: 1,
                heading: "",
                lines: [.removal(0, old: 1, "original"), .addition(1, new: 1, text)]
            )
        ])
    )
}
