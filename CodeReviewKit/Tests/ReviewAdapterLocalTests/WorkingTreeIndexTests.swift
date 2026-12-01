import Foundation
import Models
import Testing
import TestSupport

@testable import ReviewAdapterLocal

/// What a mark does to a real index (ADR-009). The demo fixtures cannot answer this: staging is a
/// fact about git, and the only way to know the region arithmetic lines up with what `git diff`
/// reports is to write into a repository and read it back.
///
/// Every assertion is made with the real `git` binary reading the index afterwards — so the write
/// is held against git's own answer rather than against libgit2's opinion of it (issue #48). That
/// is the whole of the oracle now that the shell-out is gone: `git` builds the fixture and `git`
/// reads the result, and only the write between them is the app's (ADR-007).
///
/// A fuller matrix belongs here — a copy, a symlink, a type change, a submodule — plus the pure
/// region cases in an `IndexSpliceTests` of their own.
@Suite("Working tree index", .tags(.marksInIndex))
struct WorkingTreeIndexTests {
    // MARK: - One hunk's region

    @Test("Marking one hunk stages exactly its region, and the diff on screen does not move")
    func markingOneHunkStagesItsRegion() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit(["a.txt": numbered(30)])
            try repository.write(numbered(30, replacing: [3: "LINE 3", 25: "LINE 25"]), to: "a.txt")

            let before = try await MarkSeam.marked("a.txt", in: repository)
            try #require(before.hunks.count == 2)

            try await MarkSeam.setViewed(.hunk(before, before.hunks[0]), true, repository.root)

            let staged = try repository.output(["diff", "--cached", "--unified=0"])
            #expect(staged.contains("+LINE 3"))
            #expect(staged.contains("+LINE 25") == false)

            let after = try await MarkSeam.marked("a.txt", in: repository)
            // The re-flow rule (ADR-009): the review renders the working tree against `HEAD`, and a mark
            // touches only the index — so the hunk boundaries have to be the same ones.
            #expect(after.hunks.map(\.header) == before.hunks.map(\.header))
            #expect(after.hunks.map(\.isViewed) == [true, false])
            #expect(after.isViewed == false)
        }
    }

    @Test("Unmarking the last staged hunk returns the index to HEAD")
    func unmarkingReturnsTheIndexToHead() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit(["a.txt": numbered(30)])
            try repository.write(numbered(30, replacing: [3: "LINE 3", 25: "LINE 25"]), to: "a.txt")

            let file = try await MarkSeam.marked("a.txt", in: repository)
            try await MarkSeam.setViewed(.hunk(file, file.hunks[1]), true, repository.root)
            try #require(try await MarkSeam.marked("a.txt", in: repository).hunks.map(\.isViewed) == [false, true])

            let staged = try await MarkSeam.marked("a.txt", in: repository)
            try await MarkSeam.setViewed(.hunk(staged, staged.hunks[1]), false, repository.root)

            #expect(try repository.output(["diff", "--cached"]).isEmpty)
            #expect(try await MarkSeam.marked("a.txt", in: repository).hunks.allSatisfy { !$0.isViewed })
        }
    }

    @Test("A partly staged hunk reads unviewed, and one mark completes it")
    func aPartlyStagedHunkCompletes() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit(["a.txt": numbered(30)])
            // What `git add -p` leaves when it takes an earlier version of the region: the index
            // sits between `HEAD` and the working tree over one hunk.
            try repository.write(numbered(30, replacing: [3: "HALF 3"]), to: "a.txt")
            try repository.git(["add", "a.txt"])
            try repository.write(numbered(30, replacing: [3: "LINE 3"]), to: "a.txt")

            let partly = try await MarkSeam.marked("a.txt", in: repository)
            try #require(partly.hunks.count == 1)
            // Partial credit does not exist at the hunk atom (ADR-009).
            #expect(partly.hunks[0].isViewed == false)

            try await MarkSeam.setViewed(.hunk(partly, partly.hunks[0]), true, repository.root)

            // The one gesture that flushes stale residue out of the index (ADR-009).
            let staged = try repository.output(["diff", "--cached", "--unified=0"])
            #expect(staged.contains("+LINE 3"))
            #expect(staged.contains("HALF 3") == false)
            #expect(try await MarkSeam.marked("a.txt", in: repository).isViewed)
        }
    }

    @Test("A seam on run boundaries reads viewed run by run")
    func aSeamOnRunBoundariesReadsPerRun() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit(["a.txt": numbered(10)])
            // Two changes two unchanged lines apart: one -U3 hunk, two runs. `git add` takes
            // the first alone — the terminal's `git add -p` `s`, without the ceremony.
            try repository.write(numbered(10, replacing: [3: "LINE 3"]), to: "a.txt")
            try repository.git(["add", "a.txt"])
            try repository.write(numbered(10, replacing: [3: "LINE 3", 6: "LINE 6"]), to: "a.txt")

            let file = try await MarkSeam.marked("a.txt", in: repository)
            try #require(file.hunks.count == 1)
            let hunk = file.hunks[0]
            try #require(hunk.changeRuns.count == 2)
            // The staged run keeps its credit and the hunk stops being the atom (ADR-009);
            // the whole-hunk verdict is the AND, so the file stays honest.
            #expect(hunk.viewedRuns == [true, false])
            #expect(hunk.isViewed == false)
        }
    }

    @Test("An edit inside a viewed hunk clears only the run it touched")
    func anEditInsideAViewedHunkClearsOnlyItsRun() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit(["a.txt": numbered(10)])
            try repository.write(numbered(10, replacing: [3: "LINE 3", 6: "LINE 6"]), to: "a.txt")
            try repository.git(["add", "a.txt"])
            try repository.write(numbered(10, replacing: [3: "LINE 3", 6: "LINE SIX"]), to: "a.txt")

            let file = try await MarkSeam.marked("a.txt", in: repository)
            try #require(file.hunks.count == 1)
            // The reset, one run at a time (ADR-009): the untouched run keeps its credit, the
            // edited one asks to be looked at again.
            #expect(file.hunks[0].viewedRuns == [true, false])
            #expect(file.hunks[0].isViewed == false)
        }
    }

    @Test("Index-only residue in a context gap never reads viewed, and now shows its own bytes too", .tags(.residueRows))
    func residueInAContextGapNeverReadsViewed() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit(["a.txt": numbered(10)])
            // Stage both changes plus an edit on an unchanged line between them, then revert
            // that line on disk: the index holds content no run of the display hunk claims.
            try repository.write(numbered(10, replacing: [3: "LINE 3", 5: "RESIDUE", 7: "LINE 7"]), to: "a.txt")
            try repository.git(["add", "a.txt"])
            try repository.write(numbered(10, replacing: [3: "LINE 3", 7: "LINE 7"]), to: "a.txt")

            let file = try await MarkSeam.marked("a.txt", in: repository)
            // The display hunk, its own mark bookkeeping untouched, and past it — sorted beside
            // it rather than woven into its rows — the pseudo-hunk that renders what neither run
            // explains (ADR-009).
            try #require(file.hunks.count == 2)
            let hunk = file.hunks[0]
            try #require(hunk.changeRuns.count == 2)
            // Both runs match the index, but partial credit here would read as done while a
            // commit resurrects the residue — so the residue is stamped and every run reads
            // unviewed, which every reader treats as an un-split, unviewed hunk (ADR-009).
            #expect(hunk.hasIndexResidue)
            #expect(hunk.isIndexResidue == false)
            #expect(hunk.viewedRuns == [false, false])
            #expect(hunk.isViewed == false)
            // The lines it holds stay facts: the poison is about the gap between them, not them.
            #expect(hunk.viewedLines.isEmpty == false)

            let residue = file.hunks[1]
            #expect(residue.isIndexResidue)
            #expect(residue.lines.map(\.text) == ["RESIDUE"])

            // Poisoned means the hunk's mark would flush the residue, which is staged content
            // nothing else holds: refused, index untouched. The residue row's own mark is the
            // explicit discard, and the hunk marks cleanly once it is gone.
            let cached = try repository.output(["diff", "--cached"])
            let expected = ReviewError.markRefused(
                path: "a.txt",
                reason: "a.txt has content staged only in the index, and this would overwrite it. "
                    + "Press Space on its 'Staged, not on disk' row to discard it, or unstage or commit it with git first."
            )
            await #expect(throws: expected) {
                try await MarkSeam.setViewed(.hunk(file, hunk), true, repository.root)
            }
            #expect(try repository.output(["diff", "--cached"]) == cached)

            try await MarkSeam.setViewed(.hunk(file, file.hunks[1]), true, repository.root)
            let cleared = try await MarkSeam.marked("a.txt", in: repository)
            try await MarkSeam.setViewed(.hunk(cleared, cleared.hunks[0]), true, repository.root)
            #expect(try repository.output(["diff", "--cached"]).contains("RESIDUE") == false)
            #expect(try await MarkSeam.marked("a.txt", in: repository).isViewed)
        }
    }

    @Test("A new file staged whole and edited down on disk poisons its own hunk", .tags(.residueRows))
    func anAdditionEditedDownPoisonsItsHunk() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit(["keep.txt": "keep\n"])
            try repository.write(numbered(10, replacing: [3: "GONE A", 6: "GONE B1", 7: "GONE B2"]), to: "a.txt")
            try repository.git(["add", "a.txt"])
            try repository.write("line 1\nline 2\nline 4\nline 5\nline 8\nline 9 edited\nline 10\n", to: "a.txt")

            let file = try await MarkSeam.marked("a.txt", in: repository)
            try #require(file.hunks.count == 3)
            let display = file.hunks[0]
            #expect(display.hasIndexResidue)
            #expect(display.isViewed == false)
            #expect(display.viewedLines.isEmpty == false)
            let restIsResidue = file.hunks[1...].allSatisfy(\.isIndexResidue)
            #expect(restIsResidue)

            // The hunk's own mark would drop both rows' staged content: refused, index untouched.
            let cached = try repository.output(["diff", "--cached"])
            let expected = ReviewError.markRefused(
                path: "a.txt",
                reason: "a.txt has content staged only in the index, and this would overwrite it. "
                    + "Press Space on its 'Staged, not on disk' row to discard it, or unstage or commit it with git first."
            )
            await #expect(throws: expected) {
                try await MarkSeam.setViewed(.hunk(file, display), true, repository.root)
            }
            #expect(try repository.output(["diff", "--cached"]) == cached)

            // Both residue rows marked away, the hunk's own mark no longer has anything to lose.
            for _ in 0..<2 {
                let current = try await MarkSeam.marked("a.txt", in: repository)
                let row = try #require(current.hunks.last)
                try #require(row.isIndexResidue)
                try await MarkSeam.setViewed(.hunk(current, row), true, repository.root)
            }
            let cleared = try await MarkSeam.marked("a.txt", in: repository)
            try #require(cleared.hunks.count == 1)
            try await MarkSeam.setViewed(.hunk(cleared, cleared.hunks[0]), true, repository.root)
            let done = try await MarkSeam.marked("a.txt", in: repository)
            #expect(done.hunks.count == 1)
            #expect(done.hunks[0].isViewed)
        }
    }

    @Test("Marking one of two residue rows clears it and leaves the other row and the display hunk alone", .tags(.residueRows))
    func markingOneResidueRowLeavesTheRest() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit(["keep.txt": "keep\n"])
            try repository.write(numbered(10, replacing: [3: "GONE A", 6: "GONE B1", 7: "GONE B2"]), to: "a.txt")
            try repository.git(["add", "a.txt"])
            try repository.write("line 1\nline 2\nline 4\nline 5\nline 8\nline 9 edited\nline 10\n", to: "a.txt")

            let file = try await MarkSeam.marked("a.txt", in: repository)
            try #require(file.hunks.count == 3)
            let display = file.hunks[0]

            try await MarkSeam.setViewed(.hunk(file, file.hunks[1]), true, repository.root)
            let partway = try await MarkSeam.marked("a.txt", in: repository)
            try #require(partway.hunks.count == 2)
            #expect(partway.hunks[0].viewedLines == display.viewedLines)
            #expect(partway.hunks[0].isViewed == false)
            #expect(partway.hunks[1].isIndexResidue)
        }
    }

    // MARK: - One run's region (ADR-009)

    @Test("Marking one run stages exactly its slice, and the diff on screen does not move")
    func markingOneRunStagesItsSlice() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit(["a.txt": numbered(10)])
            try repository.write(numbered(10, replacing: [3: "LINE 3", 6: "LINE 6"]), to: "a.txt")

            let before = try await MarkSeam.marked("a.txt", in: repository)
            try #require(before.hunks.count == 1)
            try #require(before.hunks[0].changeRuns.count == 2)

            try await MarkSeam.setViewed(.run(before, before.hunks[0], 0), true, repository.root)

            let staged = try repository.output(["diff", "--cached", "--unified=0"])
            #expect(staged.contains("+LINE 3"))
            #expect(staged.contains("+LINE 6") == false)

            let after = try await MarkSeam.marked("a.txt", in: repository)
            // The re-flow rule holds one level down: the mark touches only the index.
            #expect(after.hunks.map(\.header) == before.hunks.map(\.header))
            #expect(after.hunks[0].viewedRuns == [true, false])
            #expect(after.hunks[0].isViewed == false)
        }
    }

    @Test("Unmarking one run leaves the sibling's staged slice byte for byte")
    func unmarkingOneRunLeavesTheSiblingByteForByte() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit(["a.txt": numbered(10)])
            try repository.write(numbered(10, replacing: [3: "LINE 3", 6: "LINE 6"]), to: "a.txt")

            var file = try await MarkSeam.marked("a.txt", in: repository)
            try await MarkSeam.setViewed(.run(file, file.hunks[0], 0), true, repository.root)
            file = try await MarkSeam.marked("a.txt", in: repository)
            try await MarkSeam.setViewed(.run(file, file.hunks[0], 1), true, repository.root)
            try #require(try await MarkSeam.marked("a.txt", in: repository).isViewed)

            file = try await MarkSeam.marked("a.txt", in: repository)
            try await MarkSeam.setViewed(.run(file, file.hunks[0], 0), false, repository.root)

            // The blob, not the diff: an unmark that spliced the whole hunk's HEAD slice into a
            // run-sized region would corrupt exactly this — the sibling's content and the
            // unchanged lines between the runs.
            #expect(try repository.output(["cat-file", "blob", ":0:a.txt"]) == numbered(10, replacing: [6: "LINE 6"]))
            #expect(try await MarkSeam.marked("a.txt", in: repository).hunks[0].viewedRuns == [false, true])

            file = try await MarkSeam.marked("a.txt", in: repository)
            try await MarkSeam.setViewed(.run(file, file.hunks[0], 1), false, repository.root)
            // The last unmark is `git reset`: index back to HEAD, nothing left behind.
            #expect(try repository.output(["diff", "--cached"]).isEmpty)
        }
    }

    @Test("A run partly staged inside itself reads unviewed, and its mark flushes it whole")
    func aMidRunPartialFlushesThroughARunMark() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit(["a.txt": numbered(10)])
            // `git add -p`'s `e` in spirit: the index holds an earlier version of run 0's line.
            try repository.write(numbered(10, replacing: [3: "HALF 3"]), to: "a.txt")
            try repository.git(["add", "a.txt"])
            try repository.write(numbered(10, replacing: [3: "LINE 3", 6: "LINE 6"]), to: "a.txt")

            let partly = try await MarkSeam.marked("a.txt", in: repository)
            try #require(partly.hunks[0].changeRuns.count == 2)
            #expect(partly.hunks[0].viewedRuns == [false, false])

            try await MarkSeam.setViewed(.run(partly, partly.hunks[0], 0), true, repository.root)

            // The flush, unchanged one level down: the run's region takes the worktree
            // content whole, and the stale residue goes with it. The sibling stays out.
            let staged = try repository.output(["diff", "--cached", "--unified=0"])
            #expect(staged.contains("+LINE 3"))
            #expect(staged.contains("HALF 3") == false)
            #expect(staged.contains("+LINE 6") == false)
            #expect(try await MarkSeam.marked("a.txt", in: repository).hunks[0].viewedRuns == [true, false])
        }
    }

    @Test("The mode bit rides a run mark the way it rides a hunk's")
    func theModeBitRidesARunMark() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit(["a.txt": numbered(10)])
            try repository.write(numbered(10, replacing: [3: "LINE 3", 6: "LINE 6"]), to: "a.txt")
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o755],
                ofItemAtPath: repository.root.appending(path: "a.txt").path(percentEncoded: false)
            )

            let file = try await MarkSeam.marked("a.txt", in: repository)
            try await MarkSeam.setViewed(.run(file, file.hunks[0], 0), true, repository.root)
            #expect(try repository.output(["ls-files", "--stage", "--", "a.txt"]).hasPrefix("100755"))

            let staged = try await MarkSeam.marked("a.txt", in: repository)
            try await MarkSeam.setViewed(.run(staged, staged.hunks[0], 0), false, repository.root)
            // Down to HEAD equality is `git reset`, so the mode bit never stays behind.
            #expect(try repository.output(["ls-files", "--stage", "--", "a.txt"]).hasPrefix("100644"))
            #expect(try repository.output(["diff", "--cached"]).isEmpty)
        }
    }

    @Test("A rename pair assembles from a run mark too")
    func aRenamePairAssemblesFromARunMark() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit(["old.txt": numbered(10)])
            try FileManager.default.moveItem(
                at: repository.root.appending(path: "old.txt"),
                to: repository.root.appending(path: "new.txt")
            )
            try repository.write(numbered(10, replacing: [3: "LINE 3", 6: "LINE 6"]), to: "new.txt")

            let moved = try await MarkSeam.marked("new.txt", in: repository)
            try #require(moved.change == .renamed(from: "old.txt"))
            try #require(moved.hunks[0].changeRuns.count == 2)

            try await MarkSeam.setViewed(.run(moved, moved.hunks[0], 0), true, repository.root)
            // The first staged region records the old path's removal, whatever its size.
            #expect(try repository.output(["diff", "--cached", "--name-status", "--find-renames"]).hasPrefix("R"))

            let half = try await MarkSeam.marked("new.txt", in: repository)
            try await MarkSeam.setViewed(.run(half, half.hunks[0], 0), false, repository.root)
            // And the last unmark restores the old path's HEAD entry in the same breath.
            #expect(try repository.output(["diff", "--cached"]).isEmpty)
            #expect(try await MarkSeam.marked("new.txt", in: repository).change == .renamed(from: "old.txt"))
        }
    }

    // MARK: - A selection of lines (ADR-009)

    @Test("Staging one addition line takes it alone; its removal stays unapplied")
    func stagingOneLineTakesItAlone() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit(["a.txt": numbered(10)])
            try repository.write(numbered(10, replacing: [3: "LINE 3", 6: "LINE 6"]), to: "a.txt")

            let file = try await MarkSeam.marked("a.txt", in: repository)
            let hunk = file.hunks[0]
            let addition = try #require(hunk.lines.first { $0.kind == .addition && $0.text == "LINE 3" })

            try await MarkSeam.setViewed(.lines(file, hunk, [addition.id]), true, repository.root)

            // The new line arrives while the old one stays: half a change is honest content.
            let expected = "line 1\nline 2\nline 3\nLINE 3\n" + (4...10).map { "line \($0)\n" }.joined()
            #expect(try repository.output(["cat-file", "blob", ":0:a.txt"]) == expected)
            #expect(try await MarkSeam.marked("a.txt", in: repository).hunks[0].viewedLines == [addition.id])
        }
    }

    @Test("Unstaging one line of a fully staged hunk leaves the rest byte for byte")
    func unstagingOneLineLeavesTheRest() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit(["a.txt": numbered(10)])
            try repository.write(numbered(10, replacing: [3: "LINE 3", 6: "LINE 6"]), to: "a.txt")

            var file = try await MarkSeam.marked("a.txt", in: repository)
            try await MarkSeam.setViewed(.hunk(file, file.hunks[0]), true, repository.root)

            file = try await MarkSeam.marked("a.txt", in: repository)
            let hunk = file.hunks[0]
            let addition = try #require(hunk.lines.first { $0.kind == .addition && $0.text == "LINE 3" })
            try await MarkSeam.setViewed(.lines(file, hunk, [addition.id]), false, repository.root)

            // Only the one addition left the index; the staged removal of "line 3" stands.
            let expected = "line 1\nline 2\n" + (4...5).map { "line \($0)\n" }.joined()
                + "LINE 6\n" + (7...10).map { "line \($0)\n" }.joined()
            #expect(try repository.output(["cat-file", "blob", ":0:a.txt"]) == expected)
        }
    }

    @Test("A non-contiguous selection lands in one write")
    func aNonContiguousSelectionLandsInOneWrite() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit(["a.txt": numbered(10)])
            try repository.write(numbered(10, replacing: [3: "LINE 3", 6: "LINE 6"]), to: "a.txt")

            let file = try await MarkSeam.marked("a.txt", in: repository)
            let hunk = file.hunks[0]
            let additions = Set(hunk.lines.filter { $0.kind == .addition }.map(\.id))
            try #require(additions.count == 2)

            try await MarkSeam.setViewed(.lines(file, hunk, additions), true, repository.root)

            let expected = "line 1\nline 2\nline 3\nLINE 3\nline 4\nline 5\nline 6\nLINE 6\n"
                + (7...10).map { "line \($0)\n" }.joined()
            #expect(try repository.output(["cat-file", "blob", ":0:a.txt"]) == expected)
            #expect(try await MarkSeam.marked("a.txt", in: repository).hunks[0].viewedLines == additions.sorted())
        }
    }

    @Test("A line write over gap residue is refused and leaves the index untouched")
    func aLineWriteOverGapResidueIsRefused() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit(["a.txt": numbered(10)])
            try repository.write(numbered(10, replacing: [3: "LINE 3", 5: "RESIDUE", 7: "LINE 7"]), to: "a.txt")
            try repository.git(["add", "a.txt"])
            try repository.write(numbered(10, replacing: [3: "LINE 3", 7: "LINE 7"]), to: "a.txt")

            let file = try await MarkSeam.marked("a.txt", in: repository)
            let hunk = file.hunks[0]
            let addition = try #require(hunk.lines.first { $0.kind == .addition && $0.text == "LINE 7" })

            // The write reconstructs the whole hunk region, so the residue between the runs
            // would go with it: staged content nothing else holds (ADR-009).
            let before = try repository.output(["cat-file", "blob", ":0:a.txt"])
            let expected = ReviewError.markRefused(
                path: "a.txt",
                reason: "a.txt has content staged only in the index, and this would overwrite it. "
                    + "Press Space on its 'Staged, not on disk' row to discard it, or unstage or commit it with git first."
            )
            await #expect(throws: expected) {
                try await MarkSeam.setViewed(.lines(file, hunk, [addition.id]), true, repository.root)
            }
            #expect(try repository.output(["cat-file", "blob", ":0:a.txt"]) == before)
            #expect(before.contains("RESIDUE"))
        }
    }

    @Test("A whole-file mark over staged-only content is refused and leaves the index untouched", .tags(.residueRows))
    func aWholeFileMarkOverStagedOnlyContentIsRefused() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit(["a.txt": numbered(10)])
            try repository.write(numbered(10, replacing: [3: "LINE 3", 5: "RESIDUE", 7: "LINE 7"]), to: "a.txt")
            try repository.git(["add", "a.txt"])
            try repository.write(numbered(10, replacing: [3: "LINE 3", 7: "LINE 7"]), to: "a.txt")

            let file = try await MarkSeam.marked("a.txt", in: repository)
            let before = try repository.output(["cat-file", "blob", ":0:a.txt"])
            let expected = ReviewError.markRefused(
                path: "a.txt",
                reason: "a.txt has content staged only in the index, and this would overwrite it. "
                    + "Press Space on its 'Staged, not on disk' row to discard it, or unstage or commit it with git first."
            )
            await #expect(throws: expected) {
                try await MarkSeam.setViewed(.file(file), true, repository.root)
            }
            #expect(try repository.output(["cat-file", "blob", ":0:a.txt"]) == before)
        }
    }

    @Test("A whole-file unmark over staged-only content is refused and leaves the index untouched", .tags(.residueRows))
    func aWholeFileUnmarkOverStagedOnlyContentIsRefused() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit(["a.txt": numbered(10)])
            try repository.write(numbered(10, replacing: [3: "LINE 3", 5: "RESIDUE", 7: "LINE 7"]), to: "a.txt")
            try repository.git(["add", "a.txt"])
            try repository.write(numbered(10, replacing: [3: "LINE 3", 7: "LINE 7"]), to: "a.txt")

            let file = try await MarkSeam.marked("a.txt", in: repository)
            let before = try repository.output(["cat-file", "blob", ":0:a.txt"])
            let expected = ReviewError.markRefused(
                path: "a.txt",
                reason: "a.txt has content staged only in the index, and this would overwrite it. "
                    + "Press Space on its 'Staged, not on disk' row to discard it, or unstage or commit it with git first."
            )
            await #expect(throws: expected) {
                try await MarkSeam.setViewed(.file(file), false, repository.root)
            }
            #expect(try repository.output(["cat-file", "blob", ":0:a.txt"]) == before)
        }
    }

    @Test("A line mark on an undecodable file keeps its exact bytes")
    func aLineMarkOnUndecodableBytesRoundTrips() async throws {
        try await withTemporaryRepository { repository in
            // A Latin-1 comment: 0xE4 is not valid UTF-8, so the display text carries a
            // replacement character — the write must come from the real bytes regardless.
            let latin1 = Data([0x2F, 0x2F, 0x20, 0xE4, 0x0A])
            var base = Data("line 1\nline 2\n".utf8)
            base.append(latin1)
            base.append(Data("line 4\nline 5\n".utf8))
            try base.write(to: repository.root.appending(path: "a.txt"))
            try repository.git(["add", "a.txt"])
            try repository.git(["commit", "-q", "-m", "base"])

            var changed = Data("line 1\nLINE 2\n".utf8)
            changed.append(latin1)
            changed.append(Data("line 4\nline 5\n".utf8))
            try changed.write(to: repository.root.appending(path: "a.txt"))

            let file = try await MarkSeam.marked("a.txt", in: repository)
            let hunk = file.hunks[0]
            let addition = try #require(hunk.lines.first { $0.kind == .addition })

            try await MarkSeam.setViewed(.lines(file, hunk, [addition.id]), true, repository.root)

            // The blob byte for byte: the Latin-1 context survived, and only the staged
            // addition joined — nothing was laundered through a lossy decode.
            var expected = Data("line 1\nline 2\nLINE 2\n".utf8)
            expected.append(latin1)
            expected.append(Data("line 4\nline 5\n".utf8))
            let blob = try repository.outputData(["cat-file", "blob", ":0:a.txt"])
            #expect(blob == expected)
        }
    }

    @Test("Residue straddling the hunk's edge refuses the mark instead of flushing it")
    func straddlingResidueRefusesTheMark() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit(["a.txt": numbered(20)])
            // Stage edits at 13 and 14 — the last context line of the coming hunk and the
            // line beyond it — then revert the worktree there: index-only residue whose
            // fragment straddles the hunk's boundary.
            try repository.write(numbered(20, replacing: [13: "R13", 14: "R14"]), to: "a.txt")
            try repository.git(["add", "a.txt"])
            try repository.write(numbered(20, replacing: [10: "LINE 10"]), to: "a.txt")

            let file = try await MarkSeam.marked("a.txt", in: repository)
            let hunk = file.hunks[0]
            let addition = try #require(hunk.lines.first { $0.kind == .addition && $0.text == "LINE 10" })

            // The flank's staged-only edits would be flushed: refused, index untouched.
            let before = try repository.output(["cat-file", "blob", ":0:a.txt"])
            let expected = ReviewError.markRefused(
                path: "a.txt",
                reason: "a.txt has content staged only in the index, and this would overwrite it. "
                    + "Press Space on its 'Staged, not on disk' row to discard it, or unstage or commit it with git first."
            )
            await #expect(throws: expected) {
                try await MarkSeam.setViewed(.lines(file, hunk, [addition.id]), true, repository.root)
            }
            #expect(try repository.output(["cat-file", "blob", ":0:a.txt"]) == before)

            // Marking the straddling residue row itself discards it, and no neighbouring line goes with it.
            let residue = try #require(file.hunks.last)
            try #require(residue.isIndexResidue)
            try await MarkSeam.setViewed(.hunk(file, residue), true, repository.root)
            let blob = try repository.output(["cat-file", "blob", ":0:a.txt"])
            let lines = Set(blob.split(separator: "\n").map(String.init))
            for number in 1...20 where ![13, 14].contains(number) {
                let expected = number == 10 ? "line 10" : "line \(number)"
                #expect(lines.contains(expected), "line \(number) vanished from the blob")
            }
        }
    }

    @Test("A run mark over residue is refused and leaves the index untouched", .tags(.residueRows))
    func aRunOverResidueIsRefused() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit(["a.txt": numbered(20)])
            try repository.write(numbered(20, replacing: [13: "R13", 14: "R14"]), to: "a.txt")
            try repository.git(["add", "a.txt"])
            try repository.write(numbered(20, replacing: [10: "LINE 10"]), to: "a.txt")

            let file = try await MarkSeam.marked("a.txt", in: repository)
            let hunk = try #require(file.hunks.first { !$0.isIndexResidue })
            let before = try repository.output(["cat-file", "blob", ":0:a.txt"])
            await #expect(throws: ReviewError.self) {
                try await MarkSeam.setViewed(.run(file, hunk, 0), true, repository.root)
            }
            #expect(try repository.output(["cat-file", "blob", ":0:a.txt"]) == before)
        }
    }

    @Test("Line ids the hunk does not hold refuse rather than picking strangers")
    func staleLineIDsRefuse() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit(["a.txt": numbered(10)])
            try repository.write(numbered(10, replacing: [3: "LINE 3"]), to: "a.txt")

            let file = try await MarkSeam.marked("a.txt", in: repository)
            let expected = ReviewError.markRefused(path: "a.txt", reason: "the hunk no longer holds those lines.")
            await #expect(throws: expected) {
                try await MarkSeam.setViewed(.lines(file, file.hunks[0], [999]), true, repository.root)
            }
            #expect(try repository.output(["diff", "--cached"]).isEmpty)
        }
    }

    @Test("A file with no trailing newline keeps its exact bytes through a mark")
    func aMissingTrailingNewlineSurvives() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit(["a.txt": "one\ntwo\nthree"])
            try repository.write("one\nTWO\nthree", to: "a.txt")

            let file = try await MarkSeam.marked("a.txt", in: repository)
            try await MarkSeam.setViewed(.hunk(file, file.hunks[0]), true, repository.root)

            // The blob, not the diff: a splice that re-terminated the last line would leave the
            // index holding a file the working tree does not have.
            #expect(try repository.output(["cat-file", "blob", ":0:a.txt"]) == "one\nTWO\nthree")
            #expect(try await MarkSeam.marked("a.txt", in: repository).isViewed)
        }
    }

    @Test("A mode change rides the file's first marked region and its last")
    func theModeBitRidesTheMarks() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit(["a.txt": numbered(10)])
            try repository.write(numbered(10, replacing: [3: "LINE 3"]), to: "a.txt")
            try repository.git(["update-index", "--chmod=+x", "--add", "a.txt"])
            try repository.git(["reset", "-q", "HEAD", "--", "a.txt"])
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o755],
                ofItemAtPath: repository.root.appending(path: "a.txt").path(percentEncoded: false)
            )

            let file = try await MarkSeam.marked("a.txt", in: repository)
            try await MarkSeam.setViewed(.hunk(file, file.hunks[0]), true, repository.root)

            // Content staged with the mode declined would read all-hunks-viewed but in-progress;
            // the mark carries the bit so the file genuinely completes.
            #expect(try repository.output(["ls-files", "--stage", "--", "a.txt"]).hasPrefix("100755"))
            #expect(try await MarkSeam.marked("a.txt", in: repository).isViewed)

            let staged = try await MarkSeam.marked("a.txt", in: repository)
            try await MarkSeam.setViewed(.hunk(staged, staged.hunks[0]), false, repository.root)

            // And puts it back, so a mark never leaves the mode bit behind.
            #expect(try repository.output(["ls-files", "--stage", "--", "a.txt"]).hasPrefix("100644"))
            #expect(try repository.output(["diff", "--cached"]).isEmpty)
        }
    }

    // MARK: - A line of a brand-new or a deleted file (issue #61)

    @Test("Staging one line of a brand-new file takes that line alone", .tags(.lineStaging))
    func stagingOneLineOfABrandNewFileTakesItAlone() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit(["kept.txt": "kept\n"])
            try repository.write(numbered(6), to: "fresh.txt")

            let file = try await MarkSeam.marked("fresh.txt", in: repository)
            try #require(file.change == .added)
            let hunk = file.hunks[0]
            let line3 = try #require(hunk.lines.first { $0.kind == .addition && $0.text == "line 3" })

            try await MarkSeam.setViewed(.lines(file, hunk, [line3.id]), true, repository.root)

            #expect(try repository.output(["cat-file", "blob", ":0:fresh.txt"]) == "line 3\n")
            let after = try await MarkSeam.marked("fresh.txt", in: repository)
            #expect(after.hunks[0].viewedLines == [line3.id])
            #expect(after.isViewed == false)
            #expect(after.change == .added)
        }
    }

    @Test(
        "Two line marks on a new file compose, and taking both back returns it to untracked",
        .tags(.lineStaging)
    )
    func twoLineMarksOnANewFileComposeAndBothBackReturnsItToUntracked() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit(["kept.txt": "kept\n"])
            try repository.write(numbered(6), to: "fresh.txt")

            var file = try await MarkSeam.marked("fresh.txt", in: repository)
            var hunk = file.hunks[0]
            let line3 = try #require(hunk.lines.first { $0.kind == .addition && $0.text == "line 3" })
            try await MarkSeam.setViewed(.lines(file, hunk, [line3.id]), true, repository.root)

            file = try await MarkSeam.marked("fresh.txt", in: repository)
            hunk = file.hunks[0]
            let line5 = try #require(hunk.lines.first { $0.kind == .addition && $0.text == "line 5" })
            try await MarkSeam.setViewed(.lines(file, hunk, [line5.id]), true, repository.root)

            #expect(try repository.output(["cat-file", "blob", ":0:fresh.txt"]) == "line 3\nline 5\n")

            file = try await MarkSeam.marked("fresh.txt", in: repository)
            hunk = file.hunks[0]
            try await MarkSeam.setViewed(.lines(file, hunk, [line3.id]), false, repository.root)
            file = try await MarkSeam.marked("fresh.txt", in: repository)
            hunk = file.hunks[0]
            try await MarkSeam.setViewed(.lines(file, hunk, [line5.id]), false, repository.root)

            // Unmarking never delists an addition, however far it is taken back.
            #expect(try repository.output(["status", "--porcelain=v2"]).contains("? fresh.txt"))
            let unmarked = try await MarkSeam.marked("fresh.txt", in: repository)
            #expect(unmarked.isViewed == false)
            #expect(unmarked.change == .added)
        }
    }

    @Test("Staging one line of a deleted file leaves the rest of it in the index", .tags(.lineStaging))
    func stagingOneLineOfADeletedFileLeavesTheRestInTheIndex() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit(["gone.txt": numbered(6)])
            try FileManager.default.removeItem(at: repository.root.appending(path: "gone.txt"))

            let file = try await MarkSeam.marked("gone.txt", in: repository)
            try #require(file.change == .deleted)
            let hunk = file.hunks[0]
            let line3 = try #require(hunk.lines.first { $0.kind == .removal && $0.text == "line 3" })

            try await MarkSeam.setViewed(.lines(file, hunk, [line3.id]), true, repository.root)

            let expected = "line 1\nline 2\nline 4\nline 5\nline 6\n"
            #expect(try repository.output(["cat-file", "blob", ":0:gone.txt"]) == expected)
            let after = try await MarkSeam.marked("gone.txt", in: repository)
            #expect(after.hunks[0].viewedLines == [line3.id])
            #expect(after.isViewed == false)
            #expect(after.change == .deleted)
        }
    }

    @Test("A deletion staged line by line ends as a removal, not an emptied file", .tags(.lineStaging))
    func aDeletionStagedLineByLineEndsAsARemoval() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit(["gone.txt": numbered(3)])
            try FileManager.default.removeItem(at: repository.root.appending(path: "gone.txt"))

            var file = try await MarkSeam.marked("gone.txt", in: repository)
            try #require(file.change == .deleted)

            for text in ["line 1", "line 2"] {
                let hunk = file.hunks[0]
                let line = try #require(hunk.lines.first { $0.kind == .removal && $0.text == text })
                try await MarkSeam.setViewed(.lines(file, hunk, [line.id]), true, repository.root)
                #expect(try repository.output(["diff", "--cached", "--name-status"]).hasPrefix("M"))
                file = try await MarkSeam.marked("gone.txt", in: repository)
            }

            let hunk = file.hunks[0]
            let last = try #require(hunk.lines.first { $0.kind == .removal && $0.text == "line 3" })
            try await MarkSeam.setViewed(.lines(file, hunk, [last.id]), true, repository.root)

            #expect(try repository.output(["diff", "--cached", "--name-status"]).hasPrefix("D"))
            #expect(try repository.output(["ls-files", "--stage", "--", "gone.txt"]).isEmpty)
            #expect(try await MarkSeam.marked("gone.txt", in: repository).isViewed)
        }
    }

    @Test("One line back out of a fully staged deletion returns only that line", .tags(.lineStaging))
    func oneLineBackOutOfAFullyStagedDeletionReturnsOnlyThatLine() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit(["gone.txt": numbered(3)])
            try FileManager.default.removeItem(at: repository.root.appending(path: "gone.txt"))

            var file = try await MarkSeam.marked("gone.txt", in: repository)
            for text in ["line 1", "line 2", "line 3"] {
                let hunk = file.hunks[0]
                let line = try #require(hunk.lines.first { $0.kind == .removal && $0.text == text })
                try await MarkSeam.setViewed(.lines(file, hunk, [line.id]), true, repository.root)
                file = try await MarkSeam.marked("gone.txt", in: repository)
            }
            try #require(file.isViewed)

            let hunk = file.hunks[0]
            let line2 = try #require(hunk.lines.first { $0.kind == .removal && $0.text == "line 2" })
            try await MarkSeam.setViewed(.lines(file, hunk, [line2.id]), false, repository.root)

            #expect(try repository.output(["cat-file", "blob", ":0:gone.txt"]) == "line 2\n")
        }
    }

    @Test(
        "One line back out of a deletion staged whole with `git rm` returns only that line",
        .tags(.lineStaging)
    )
    func oneLineBackOutOfAGitRmStagedDeletionReturnsOnlyThatLine() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit(["gone.txt": numbered(3)])
            try repository.git(["rm", "-q", "gone.txt"])

            let file = try await MarkSeam.marked("gone.txt", in: repository)
            try #require(file.isViewed)
            let hunk = file.hunks[0]
            let line2 = try #require(hunk.lines.first { $0.kind == .removal && $0.text == "line 2" })

            try await MarkSeam.setViewed(.lines(file, hunk, [line2.id]), false, repository.root)

            #expect(try repository.output(["cat-file", "blob", ":0:gone.txt"]) == "line 2\n")
        }
    }

    @Test("A new file's executable bit survives a partial stage", .tags(.lineStaging))
    func aNewFilesExecutableBitSurvivesAPartialStage() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit(["kept.txt": "kept\n"])
            try repository.write(numbered(3), to: "run.sh")
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o755],
                ofItemAtPath: repository.root.appending(path: "run.sh").path(percentEncoded: false)
            )

            let file = try await MarkSeam.marked("run.sh", in: repository)
            let hunk = file.hunks[0]
            let line2 = try #require(hunk.lines.first { $0.kind == .addition && $0.text == "line 2" })

            try await MarkSeam.setViewed(.lines(file, hunk, [line2.id]), true, repository.root)

            #expect(try repository.output(["cat-file", "blob", ":0:run.sh"]) == "line 2\n")
            #expect(try repository.output(["ls-files", "--stage", "--", "run.sh"]).hasPrefix("100755"))
        }
    }

    @Test("A new file's missing trailing newline survives a partial stage", .tags(.lineStaging))
    func aNewFilesMissingTrailingNewlineSurvivesAPartialStage() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit(["kept.txt": "kept\n"])
            try repository.write("line 1\nline 2\nline 3", to: "fresh.txt")

            let file = try await MarkSeam.marked("fresh.txt", in: repository)
            let hunk = file.hunks[0]
            let last = try #require(hunk.lines.first { $0.kind == .addition && $0.text == "line 3" })

            try await MarkSeam.setViewed(.lines(file, hunk, [last.id]), true, repository.root)

            let blob = try repository.outputData(["cat-file", "blob", ":0:fresh.txt"])
            #expect(blob == Data("line 3".utf8))
        }
    }

    @Test("A new symlink still marks whole", .tags(.unmarkablePath, .lineStaging))
    func aNewSymlinkStillMarksWhole() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit(["kept.txt": "kept\n"])
            try repository.write("target content\n", to: "target.txt")
            try FileManager.default.createSymbolicLink(
                atPath: repository.root.appending(path: "alias").path(percentEncoded: false),
                withDestinationPath: "target.txt"
            )

            let file = try await MarkSeam.marked("alias", in: repository)
            try #require(file.change == .added)
            let hunk = try #require(file.hunks.first)

            try await MarkSeam.setViewed(.hunk(file, hunk), true, repository.root)

            #expect(try repository.output(["ls-files", "--stage", "--", ":(literal)alias"]).hasPrefix("120000"))
        }
    }

    @Test("A deleted symlink still marks whole", .tags(.unmarkablePath, .lineStaging))
    func aDeletedSymlinkStillMarksWhole() async throws {
        try await withTemporaryRepository { repository in
            try repository.write("target content\n", to: "target.txt")
            try FileManager.default.createSymbolicLink(
                atPath: repository.root.appending(path: "alias").path(percentEncoded: false),
                withDestinationPath: "target.txt"
            )
            try repository.git(["add", "--all"])
            try repository.git(["commit", "--message", "fixture"])
            try FileManager.default.removeItem(at: repository.root.appending(path: "alias"))

            let file = try await MarkSeam.marked("alias", in: repository)
            try #require(file.change == .deleted)
            let hunk = try #require(file.hunks.first)

            try await MarkSeam.setViewed(.hunk(file, hunk), true, repository.root)

            #expect(try repository.output(["diff", "--cached", "--name-status"]).hasPrefix("D"))
        }
    }

    @Test(
        "Hunk-mode Space on a brand-new file stages it whole, executable bit and missing newline intact",
        .tags(.lineStaging)
    )
    func hunkModeOnANewFileStagesItWholeUnchanged() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit(["kept.txt": "kept\n"])
            try repository.write("line 1\nline 2\nline 3", to: "run.sh")
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o755],
                ofItemAtPath: repository.root.appending(path: "run.sh").path(percentEncoded: false)
            )

            let file = try await MarkSeam.marked("run.sh", in: repository)
            let hunk = try #require(file.hunks.first)

            // This regular file now reaches `markRegion` rather than `markWholeFile` (issue #61),
            // so the whole-hunk mark has to still produce exactly what `git add` would.
            try await MarkSeam.setViewed(.hunk(file, hunk), true, repository.root)

            let blob = try repository.outputData(["cat-file", "blob", ":0:run.sh"])
            #expect(blob == Data("line 1\nline 2\nline 3".utf8))
            #expect(try repository.output(["ls-files", "--stage", "--", "run.sh"]).hasPrefix("100755"))
        }
    }

    @Test("Hunk-mode Space on a deleted file stages it whole, as a removal", .tags(.lineStaging))
    func hunkModeOnADeletedFileStagesItWholeAsARemoval() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit(["gone.txt": numbered(6)])
            try FileManager.default.removeItem(at: repository.root.appending(path: "gone.txt"))

            let file = try await MarkSeam.marked("gone.txt", in: repository)
            let hunk = try #require(file.hunks.first)

            try await MarkSeam.setViewed(.hunk(file, hunk), true, repository.root)

            #expect(try repository.output(["diff", "--cached", "--name-status"]).hasPrefix("D"))
            #expect(try repository.output(["ls-files", "--stage", "--", "gone.txt"]).isEmpty)
        }
    }

    // MARK: - A whole file

    @Test("An untracked file marks whole, and unmarking returns it to untracked without delisting it")
    func anUntrackedFileRoundTrips() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit(["kept.txt": "kept\n"])
            try repository.write("brand new\n", to: "new.txt")

            let added = try await MarkSeam.marked("new.txt", in: repository)
            try #require(added.change == .added)
            try await MarkSeam.setViewed(.file(added), true, repository.root)

            #expect(try await MarkSeam.marked("new.txt", in: repository).isViewed)

            let staged = try await MarkSeam.marked("new.txt", in: repository)
            try await MarkSeam.setViewed(.file(staged), false, repository.root)

            // Unmarking never removes a file from the review: it is still an addition in the
            // changed-file set.
            let unmarked = try await MarkSeam.marked("new.txt", in: repository)
            #expect(unmarked.isViewed == false)
            #expect(unmarked.change == .added)
            #expect(try repository.output(["diff", "--cached"]).isEmpty)
        }
    }

    @Test("A deletion marks at file level, and a binary file with it")
    func aDeletionAndABinaryFileMarkWhole() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit(["gone.txt": "gone\n", "icon.bin": "\u{0}\u{1}binary\u{0}\n"])
            try FileManager.default.removeItem(at: repository.root.appending(path: "gone.txt"))
            try repository.write("\u{0}\u{2}changed\u{0}\n", to: "icon.bin")

            let deletion = try await MarkSeam.marked("gone.txt", in: repository)
            try #require(deletion.change == .deleted)
            try await MarkSeam.setViewed(.file(deletion), true, repository.root)
            #expect(try await MarkSeam.marked("gone.txt", in: repository).isViewed)

            let binary = try await MarkSeam.marked("icon.bin", in: repository)
            try #require(binary.diff == .binary)
            try await MarkSeam.setViewed(.file(binary), true, repository.root)
            // File-level index-vs-worktree equality is derivable with no hunks at all, which is
            // what retired the stored whole-file mark (ADR-009).
            #expect(try await MarkSeam.marked("icon.bin", in: repository).isViewed)
        }
    }

    // MARK: - Paths git must match as themselves

    @Test("A glob in a filename marks only the file it names, at file level")
    func aGlobbedNameMarksOnlyItself() async throws {
        try await withTemporaryRepository { repository in
            // `pages/[id].tsx` is an ordinary Next.js dynamic route, and as a pathspec its
            // brackets also match `pages/i.tsx`.
            try repository.commit(["pages/[id].tsx": numbered(6), "pages/i.tsx": numbered(6)])
            try repository.write(numbered(6, replacing: [2: "ROUTE"]), to: "pages/[id].tsx")
            try repository.write(numbered(6, replacing: [2: "SIBLING"]), to: "pages/i.tsx")

            let route = try await MarkSeam.marked("pages/[id].tsx", in: repository)
            try await MarkSeam.setViewed(.file(route), true, repository.root)

            // A file nobody reviewed must not be staged, or its content rides the next commit
            // behind a checkbox that never claimed it (ADR-009).
            #expect(try repository.output(["diff", "--cached", "--name-only"]) == "pages/[id].tsx\n")
            #expect(try await MarkSeam.marked("pages/[id].tsx", in: repository).isViewed)
            #expect(try await MarkSeam.marked("pages/i.tsx", in: repository).isViewed == false)

            let staged = try await MarkSeam.marked("pages/[id].tsx", in: repository)
            try await MarkSeam.setViewed(.file(staged), false, repository.root)
            #expect(try repository.output(["diff", "--cached", "--name-only"]).isEmpty)
        }
    }

    @Test("A glob in a filename splices only that file's region, not a sibling's hunks")
    func aGlobbedNameSplicesOnlyItsOwnRegion() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit(["pages/[id].tsx": numbered(30), "pages/i.tsx": numbered(30)])
            try repository.write(numbered(30, replacing: [3: "ROUTE 3", 25: "ROUTE 25"]), to: "pages/[id].tsx")
            // An unstaged insertion in the sibling: read as this file's alignment it would shift
            // the region walk and the spliced blob would come out with lines dropped and doubled.
            try repository.write(numbered(30, replacing: [1: "SIBLING"]) + "extra\n", to: "pages/i.tsx")

            let route = try await MarkSeam.marked("pages/[id].tsx", in: repository)
            try #require(route.hunks.count == 2)
            try await MarkSeam.setViewed(.hunk(route, route.hunks[0]), true, repository.root)

            // The whole point: the blob the index holds is this file with exactly one region
            // moved, and the sibling is untouched.
            #expect(
                try repository.output(["cat-file", "blob", ":0:pages/[id].tsx"])
                    == numbered(30, replacing: [3: "ROUTE 3"])
            )
            #expect(try repository.output(["diff", "--cached", "--name-only"]) == "pages/[id].tsx\n")

            let after = try await MarkSeam.marked("pages/[id].tsx", in: repository)
            #expect(after.hunks.map(\.isViewed) == [true, false])
            #expect(try await MarkSeam.marked("pages/i.tsx", in: repository).isViewed == false)
        }
    }

    @Test("Two marks racing on one file both survive")
    func concurrentMarksBothSurvive() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit(["a.txt": numbered(30)])
            try repository.write(numbered(30, replacing: [3: "LINE 3", 25: "LINE 25"]), to: "a.txt")

            let file = try await MarkSeam.marked("a.txt", in: repository)
            try #require(file.hunks.count == 2)

            // Both marks read the index, splice and write it back. git's lock protects each command
            // and not the cycle, so without serialisation whichever `update-index` lands second
            // drops the other's region — and the checkbox claims what the index does not hold
            // (ADR-009).
            try await withThrowingTaskGroup(of: Void.self) { group in
                for hunk in file.hunks {
                    group.addTask {
                        try await MarkSeam.setViewed(.hunk(file, hunk), true, repository.root)
                    }
                }
                try await group.waitForAll()
            }

            #expect(try await MarkSeam.marked("a.txt", in: repository).hunks.allSatisfy(\.isViewed))
            #expect(
                try repository.output(["cat-file", "blob", ":0:a.txt"])
                    == numbered(30, replacing: [3: "LINE 3", 25: "LINE 25"])
            )
        }
    }

    // MARK: - Entries that are not a regular file

    @Test("A file replaced by a symlink never reaches the splice")
    func aTypechangeToASymlinkMarksWhole() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit(["f.txt": "a\nb\nc\n", "target.txt": "target content\n"])
            try FileManager.default.removeItem(at: repository.root.appending(path: "f.txt"))
            try FileManager.default.createSymbolicLink(
                atPath: repository.root.appending(path: "f.txt").path(percentEncoded: false),
                withDestinationPath: "target.txt"
            )

            // git reports a typechange as a deleted plus a new section, so it arrives as an
            // ordinary modification carrying hunks — which is the whole trap. Splicing would read
            // the *destination's* bytes — `Data(contentsOf:)` follows the link — into a mode-120000
            // entry, and `git commit` would then produce a symlink whose target is spliced file
            // content.
            let typechange = try await MarkSeam.marked("f.txt", in: repository)
            try #require(typechange.change == .modified)
            let hunk = try #require(typechange.hunks.first)

            try await MarkSeam.marksWholeOrRefuses(.hunk(typechange, hunk), of: typechange, in: repository)

            // A symlink's blob is the path it names, unterminated.
            #expect(try repository.output(["ls-files", "--stage", "--", ":(literal)f.txt"]).hasPrefix("120000"))
            #expect(try repository.output(["cat-file", "blob", ":0:f.txt"]) == "target.txt")
            #expect(try await MarkSeam.marked("f.txt", in: repository).isViewed)
        }
    }

    @Test("A symlink replaced by a regular file never reaches the splice either")
    func aTypechangeFromASymlinkStagesTheFile() async throws {
        try await withTemporaryRepository { repository in
            try repository.write("target content\n", to: "target.txt")
            try FileManager.default.createSymbolicLink(
                atPath: repository.root.appending(path: "link.txt").path(percentEncoded: false),
                withDestinationPath: "target.txt"
            )
            try repository.git(["add", "--all"])
            try repository.git(["commit", "--message", "fixture"])
            try FileManager.default.removeItem(at: repository.root.appending(path: "link.txt"))
            try repository.write("new\ncontent\n", to: "link.txt")

            let typechange = try await MarkSeam.marked("link.txt", in: repository)
            let hunk = try #require(typechange.hunks.first)
            try await MarkSeam.marksWholeOrRefuses(.hunk(typechange, hunk), of: typechange, in: repository)

            // The whole-file mark records the file's own bytes at the file's own mode, whether it
            // was reached directly or after the region mark was refused.
            #expect(try repository.output(["ls-files", "--stage", "--", ":(literal)link.txt"]).hasPrefix("100644"))
            #expect(try repository.output(["cat-file", "blob", ":0:link.txt"]) == "new\ncontent\n")
            #expect(try await MarkSeam.marked("link.txt", in: repository).isViewed)
        }
    }

    @Test("A moved submodule pointer never reaches the splice")
    func aSubmodulePointerMarksWhole() async throws {
        try await withTemporaryRepository { repository in
            try await withSubmoduleSource { source in
                // `protocol.file.allow` because git refuses a file-transport submodule by default.
                try repository.git([
                    "-c", "protocol.file.allow=always", "submodule", "add", "-q",
                    source.root.path(percentEncoded: false), "sub"
                ])
                try repository.git(["commit", "--message", "add the submodule"])
                try source.write("two\n", to: "f.txt")
                try source.git(["commit", "--all", "--message", "move the pointer"])
                let moved = try source.output(["rev-parse", "HEAD"]).trimmingCharacters(in: .whitespacesAndNewlines)
                let checkout = TemporaryRepository(root: repository.root.appending(path: "sub"))
                try checkout.git(["fetch", "-q", "origin"])
                try checkout.git(["checkout", "-q", moved])

                // A gitlink renders as a one-hunk modification whose "line" is the commit id, so
                // the hunk path used to reach it and fail on a directory it cannot read.
                let pointer = try await MarkSeam.marked("sub", in: repository)
                let hunk = try #require(pointer.hunks.first)
                try await MarkSeam.marksWholeOrRefuses(.hunk(pointer, hunk), of: pointer, in: repository)

                #expect(try repository.output(["ls-files", "--stage", "--", ":(literal)sub"]).hasPrefix("160000"))
                #expect(try repository.output(["diff", "--cached", "--name-only"]).contains("sub"))
                #expect(try await MarkSeam.marked("sub", in: repository).isViewed)
            }
        }
    }

    @Test("A path behind a filter libgit2 cannot run refuses the mark rather than corrupting it",
          .tags(.unmarkablePath))
    func aFilteredPathRefusesEveryMark() async throws {
        try await withTemporaryRepository { repository in
            // Exactly what `git lfs track "*.bin"` writes. git itself needs `filter.lfs.clean` in
            // its configuration before it runs anything, so the fixture needs no git-lfs on the
            // machine — libgit2 could not run the driver even if it were there.
            try repository.commit([
                ".gitattributes": "*.bin filter=lfs -text\n",
                "asset.bin": numbered(10)
            ])
            try repository.write(numbered(10, replacing: [3: "LINE 3"]), to: "asset.bin")

            let review = ReviewRef.workingTree(WorkingTreeGrants.grantForTesting(repository.root))
            let file = try await ReviewAdapter.libGit2.changedFiles(review, .default, .all)
                .files
                .first { $0.path == "asset.bin" }
            let asset = try #require(file)
            let hunk = try #require(asset.hunks.first)

            // Staging the working file's bytes where the pointer belongs would put the payload in
            // git at the next commit — corruption, not degradation (issue #48). Both sizes of mark
            // refuse, and both directions: a checkbox that moved one way would claim the path is
            // markable when it is not (ADR-009).
            let expected = ReviewError.markRefused(
                path: "asset.bin",
                reason: "its content goes through the ‘lfs’ filter, which this app cannot run."
            )
            for target in [MarkTarget.hunk(asset, hunk), .file(asset)] {
                for viewed in [true, false] {
                    await #expect(throws: expected) {
                        try await ReviewAdapter.libGit2.setViewed(review, target, viewed)
                    }
                }
            }
            #expect(try repository.output(["diff", "--cached"]).isEmpty)
            #expect(try await ReviewAdapter.libGit2.changedFiles(review, .default, .all)
                .files
                .allSatisfy { !$0.isViewed })
        }
    }

    // MARK: - The awkward shapes

    @Test("A worktree-only rename marks as a pair, and unmarking restores the old path")
    func aMovedFileMarksAsAPair() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit(["old.txt": numbered(30)])
            try FileManager.default.moveItem(
                at: repository.root.appending(path: "old.txt"),
                to: repository.root.appending(path: "new.txt")
            )
            try repository.write(numbered(30, replacing: [3: "LINE 3", 25: "LINE 25"]), to: "new.txt")

            let moved = try await MarkSeam.marked("new.txt", in: repository)
            try #require(moved.change == .renamed(from: "old.txt"))
            try #require(moved.hunks.count == 2)

            try await MarkSeam.setViewed(.hunk(moved, moved.hunks[0]), true, repository.root)
            // The first marked region also records the old path's removal — never an addition that
            // leaves the old path tracked (ADR-009).
            #expect(try repository.output(["diff", "--cached", "--name-status", "--find-renames"]).hasPrefix("R"))

            let half = try await MarkSeam.marked("new.txt", in: repository)
            #expect(half.hunks.map(\.isViewed) == [true, false])
            try await MarkSeam.setViewed(.hunk(half, half.hunks[1]), true, repository.root)
            #expect(try await MarkSeam.marked("new.txt", in: repository).isViewed)

            // Unmarking back down to nothing un-assembles the move.
            var whole = try await MarkSeam.marked("new.txt", in: repository)
            try await MarkSeam.setViewed(.hunk(whole, whole.hunks[0]), false, repository.root)
            whole = try await MarkSeam.marked("new.txt", in: repository)
            try await MarkSeam.setViewed(.hunk(whole, whole.hunks[1]), false, repository.root)

            #expect(try repository.output(["diff", "--cached"]).isEmpty)
            #expect(try await MarkSeam.marked("new.txt", in: repository).change == .renamed(from: "old.txt"))
        }
    }

    @Test("An edit-less mv marks at file level and assembles the move")
    func anEditlessMoveMarksWhole() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit(["old.txt": numbered(10)])
            try FileManager.default.moveItem(
                at: repository.root.appending(path: "old.txt"),
                to: repository.root.appending(path: "new.txt")
            )

            // No hunks at all — a pure move is a whole-file mark like a binary blob, and the only
            // path that exercises the rename pair's whole-file arm.
            let moved = try await MarkSeam.marked("new.txt", in: repository)
            try #require(moved.change == .renamed(from: "old.txt"))
            try #require(moved.hunks.isEmpty)

            try await MarkSeam.setViewed(.file(moved), true, repository.root)

            #expect(try repository.output(["diff", "--cached", "--name-status", "--find-renames"]).hasPrefix("R"))
            #expect(try await MarkSeam.marked("new.txt", in: repository).isViewed)

            let staged = try await MarkSeam.marked("new.txt", in: repository)
            try await MarkSeam.setViewed(.file(staged), false, repository.root)

            // Unmarking restores the old path's `HEAD` entry and leaves the new one untracked —
            // and the review still shows the move, because that is what the working tree holds.
            #expect(try repository.output(["diff", "--cached"]).isEmpty)
            let unmarked = try await MarkSeam.marked("new.txt", in: repository)
            #expect(unmarked.change == .renamed(from: "old.txt"))
            #expect(unmarked.isViewed == false)
        }
    }

    @Test("An unmerged path refuses to mark, and reads unviewed until it is resolved")
    func anUnmergedPathRefuses() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit(["c.txt": "one\n"])
            try repository.git(["checkout", "-q", "-b", "side"])
            try repository.write("side\n", to: "c.txt")
            try repository.git(["commit", "-qam", "side"])
            try repository.git(["checkout", "-q", "main"])
            try repository.write("main\n", to: "c.txt")
            try repository.git(["commit", "-qam", "main"])
            // Exits non-zero by design: the conflict *is* the fixture.
            try? repository.git(["merge", "side"])

            let conflicted = try await MarkSeam.marked("c.txt", in: repository)
            #expect(conflicted.isViewed == false)

            let expected = ReviewError.markRefused(path: "c.txt", reason: "it has unresolved merge conflicts.")
            await #expect(throws: expected) {
                // Staging a conflicted file would *resolve* it, which is past ADR-009's
                // carve-out; unstaging one would destroy the merge stages.
                try await MarkSeam.setViewed(.file(conflicted), true, repository.root)
            }
            #expect(try repository.output(["ls-files", "-u"]).contains("c.txt"))
        }
    }

    @Test("A file staged and then reverted on disk stays listed, unviewed, with the staged line as a residue removal", .tags(.residueRows))
    func indexResidueStaysListed() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit(["a.txt": "one\n"])
            try repository.write("two\n", to: "a.txt")
            try repository.git(["add", "a.txt"])
            try repository.write("one\n", to: "a.txt")

            let residue = try await MarkSeam.marked("a.txt", in: repository)
            // A working-tree diff alone would show nothing here; the row is what a `git commit`
            // would resurrect that the reviewer never chose to stage.
            try #require(residue.hunks.count == 1)
            let hunk = residue.hunks[0]
            #expect(hunk.isIndexResidue)
            #expect(hunk.lines.map(\.kind) == [.removal])
            #expect(hunk.lines.first?.text == "two")
            #expect(residue.isViewed == false)
            #expect(residue.change == .modified)
        }
    }

    @Test("A file staged as new and then deleted from disk renders every staged line as a residue removal", .tags(.residueRows))
    func aFileStagedNewThenDeletedIsAllResidue() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit(["kept.txt": "kept\n"])
            try repository.write(numbered(4), to: "fresh.txt")
            try repository.git(["add", "fresh.txt"])
            try FileManager.default.removeItem(at: repository.root.appending(path: "fresh.txt"))

            let file = try await MarkSeam.marked("fresh.txt", in: repository)
            try #require(file.hunks.count == 1)
            let hunk = file.hunks[0]
            #expect(hunk.isIndexResidue)
            #expect(hunk.lines.allSatisfy { $0.kind == .removal })
            #expect(hunk.lines.map(\.text) == ["line 1", "line 2", "line 3", "line 4"])
            #expect(file.isViewed == false)
            #expect(file.change == .added)
        }
    }

    @Test("An insert staged whole and reverted alone leaves the earlier hunk viewed and adds the insert as residue", .tags(.residueRows))
    func anInsertRevertedAloneAddsResidueBesideAViewedHunk() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit(["a.txt": numbered(6)])
            try repository.write(numbered(6, replacing: [2: "LINE 2"]), to: "a.txt")
            // Stage the edit above plus an insert past the file's end — what `i` followed by a
            // whole-file `Space` would leave in the index.
            try repository.write(numbered(6, replacing: [2: "LINE 2"]) + "EXTRA\n", to: "a.txt")
            try repository.git(["add", "a.txt"])
            // Revert the insert alone: the earlier edit stays on disk, the insert does not.
            try repository.write(numbered(6, replacing: [2: "LINE 2"]), to: "a.txt")

            let file = try await MarkSeam.marked("a.txt", in: repository)
            try #require(file.hunks.count == 2)
            let (edit, residue) = (file.hunks[0], file.hunks[1])
            // The earlier hunk's own region is fully staged and matches the worktree, so it reads
            // viewed — untouched by the insert's own residue, which sits past it (ADR-009).
            #expect(edit.isViewed)
            #expect(edit.isIndexResidue == false)
            #expect(residue.isIndexResidue)
            #expect(residue.lines.map(\.kind) == [.removal])
            #expect(residue.lines.first?.text == "EXTRA")
            // Sorted among the display hunks by worktree position: the insert sat after them.
            #expect(residue.newStart >= edit.newStart + edit.newCount)

            try await MarkSeam.setViewed(.hunk(file, residue), true, repository.root)
            #expect(try repository.output(["diff"]).isEmpty)
            let staged = try repository.output(["diff", "--cached"])
            #expect(staged.contains("+LINE 2"))
            #expect(staged.contains("EXTRA") == false)
        }
    }

    @Test(
        "An insert reverted right beside a hunk's own edit — inside its rendered span — still shows as residue",
        .tags(.residueRows)
    )
    func anInsertTouchingTheHunkSpanStillShowsAsResidue() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit(["a.txt": numbered(5)])
            let edited = numbered(5, replacing: [2: "LINE 2"])
            try repository.write(edited, to: "a.txt")
            // The insert lands directly after the edited line — the shape `i` produces sitting
            // right where the reviewer was typing — so its fragment's own region touches the
            // *run*, not merely the hunk's wider rendered span (the report's exact repro).
            try repository.write(edited.replacingOccurrences(of: "LINE 2\n", with: "LINE 2\nEXTRA\n"), to: "a.txt")
            try repository.git(["add", "a.txt"])
            try repository.write(edited, to: "a.txt")

            let file = try await MarkSeam.marked("a.txt", in: repository)
            try #require(file.hunks.count == 2)
            let (edit, residue) = (file.hunks[0], file.hunks[1])
            // A ticked checkbox beside a row the hunk still holds is over-reported coverage
            // (ADR-009): the veto has to see this fragment the same way the row does.
            #expect(edit.hasIndexResidue)
            #expect(edit.isViewed == false)
            #expect(residue.isIndexResidue)
            #expect(residue.lines.map(\.text) == ["EXTRA"])

            try await MarkSeam.setViewed(.hunk(file, residue), true, repository.root)
            #expect(try repository.output(["diff"]).isEmpty)
            #expect(try repository.output(["diff", "--cached"]).contains("EXTRA") == false)
        }
    }

    @Test("Widening the context to the whole file does not make residue disappear", .tags(.residueRows))
    func residueSurvivesFullContext() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit(["a.txt": numbered(5)])
            try repository.write(numbered(5, replacing: [2: "LINE 2"]), to: "a.txt")
            try repository.write(numbered(5, replacing: [2: "LINE 2"]) + "EXTRA\n", to: "a.txt")
            try repository.git(["add", "a.txt"])
            try repository.write(numbered(5, replacing: [2: "LINE 2"]), to: "a.txt")

            // At `.full` context the display hunk spans the entire file, so every fragment's
            // region touches it — exactly the degenerate case a region-touch filter would drop
            // every residue row to.
            let review = ReviewRef.workingTree(WorkingTreeGrants.grantForTesting(repository.root))
            let files = try await ReviewAdapter.libGit2.changedFiles(review, .full, .all).files
            let file = try #require(files.first { $0.path == "a.txt" })
            try #require(file.hunks.count == 2)
            #expect(file.hunks[1].isIndexResidue)
            #expect(file.hunks[1].lines.map(\.text) == ["EXTRA"])
        }
    }

    @Test("Resolving residue externally — an index reset — makes it vanish on the next read", .tags(.residueRows))
    func residueVanishesOnceTheIndexIsReset() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit(["a.txt": "one\n"])
            try repository.write("two\n", to: "a.txt")
            try repository.git(["add", "a.txt"])
            try repository.write("one\n", to: "a.txt")

            let before = try await MarkSeam.marked("a.txt", in: repository)
            try #require(before.hunks.count == 1)
            #expect(before.hunks[0].isIndexResidue)

            // What the FSEvents re-read answers to when a reviewer resolves it in a terminal —
            // nothing here is cached across a read (ADR-006).
            try repository.git(["reset", "-q", "HEAD", "--", "a.txt"])

            let review = ReviewRef.workingTree(WorkingTreeGrants.grantForTesting(repository.root))
            let files = try await ReviewAdapter.libGit2.changedFiles(review, .default, .all).files
            #expect(files.contains { $0.path == "a.txt" } == false)
        }
    }

    @Test("Space on a residue row stages the revert, so index and worktree agree", .tags(.residueRows))
    func markingResidueStagesTheRevert() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit(["a.txt": "one\n"])
            try repository.write("two\n", to: "a.txt")
            try repository.git(["add", "a.txt"])
            try repository.write("one\n", to: "a.txt")

            let file = try await MarkSeam.marked("a.txt", in: repository)
            let hunk = try #require(file.hunks.first)
            try await MarkSeam.setViewed(.hunk(file, hunk), true, repository.root)
            try await expectCleared("a.txt", in: repository)

            // The same shape, marked as a whole file.
            try repository.write("two\n", to: "a.txt")
            try repository.git(["add", "a.txt"])
            try repository.write("one\n", to: "a.txt")
            let again = try await MarkSeam.marked("a.txt", in: repository)
            try await MarkSeam.setViewed(.file(again), true, repository.root)
            try await expectCleared("a.txt", in: repository)
        }
    }

    @Test("Space on a file staged as new and then deleted drops the staged addition", .tags(.residueRows))
    func markingAStagedNewFileThenDeletedClearsIt() async throws {
        for wholeFile in [false, true] {
            try await withTemporaryRepository { repository in
                try repository.commit(["kept.txt": "kept\n"])
                try repository.write(numbered(4), to: "fresh.txt")
                try repository.git(["add", "fresh.txt"])
                try FileManager.default.removeItem(at: repository.root.appending(path: "fresh.txt"))

                let file = try await MarkSeam.marked("fresh.txt", in: repository)
                let hunk = try #require(file.hunks.first)
                let target = wholeFile ? MarkTarget.file(file) : .hunk(file, hunk)
                try await MarkSeam.setViewed(target, true, repository.root)
                try await expectCleared("fresh.txt", in: repository)
            }
        }
    }

    @Test("A binary file staged as one thing and changed on disk to another refuses the mark, index untouched", .tags(.residueRows))
    func aBinaryStagedOnlyContentRefusesTheMark() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit(["icon.bin": "\u{0}A\u{0}\n"])
            try repository.write("\u{0}B\u{0}\n", to: "icon.bin")
            try repository.git(["add", "icon.bin"])
            try repository.write("\u{0}C\u{0}\n", to: "icon.bin")

            let file = try await MarkSeam.marked("icon.bin", in: repository)
            let before = try repository.output(["ls-files", "--stage", "icon.bin"])
            for viewed in [true, false] {
                await #expect(throws: ReviewError.self) {
                    try await MarkSeam.setViewed(.file(file), viewed, repository.root)
                }
            }
            #expect(try repository.output(["ls-files", "--stage", "icon.bin"]) == before)
        }
    }

    @Test("A staged edit under a rename refuses the mark, index untouched", .tags(.residueRows))
    func aStagedEditUnderARenameRefusesTheMark() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit(["old.txt": numbered(30)])
            try repository.write(numbered(30, replacing: [3: "LINE 3"]), to: "old.txt")
            try repository.git(["add", "old.txt"])
            try FileManager.default.moveItem(
                at: repository.root.appending(path: "old.txt"),
                to: repository.root.appending(path: "new.txt")
            )

            let file = try await MarkSeam.marked("new.txt", in: repository)
            let before = try repository.output(["ls-files", "--stage"])
            var targets: [MarkTarget] = [.file(file)]
            if let hunk = file.hunks.first {
                targets.append(.hunk(file, hunk))
            }
            for target in targets {
                await #expect(throws: ReviewError.self) {
                    try await MarkSeam.setViewed(target, true, repository.root)
                }
            }
            #expect(try repository.output(["ls-files", "--stage"]) == before)
        }
    }

    @Test("A residue row is marked whole or not at all", .tags(.residueRows))
    func aResidueRowIsMarkedWholeOrNotAtAll() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit(["a.txt": "one\n"])
            try repository.write("two\n", to: "a.txt")
            try repository.git(["add", "a.txt"])
            try repository.write("one\n", to: "a.txt")

            let file = try await MarkSeam.marked("a.txt", in: repository)
            let hunk = try #require(file.hunks.first)
            let before = try repository.output(["diff", "--cached"])
            let targets: [(MarkTarget, Bool)] = [
                (.hunk(file, hunk), false),
                (.run(file, hunk, 0), true),
                (.lines(file, hunk, [0]), true)
            ]
            let wholeOnly = "a residue row can only be marked whole."
            let nothingToUnstage = "it is staged content the working tree no longer has; there is nothing of it to unstage."
            let reasons = [nothingToUnstage, wholeOnly, wholeOnly]
            for ((target, viewed), reason) in zip(targets, reasons) {
                await #expect(throws: ReviewError.markRefused(path: "a.txt", reason: reason)) {
                    try await MarkSeam.setViewed(target, viewed, repository.root)
                }
            }
            #expect(try repository.output(["diff", "--cached"]) == before)
        }
    }
}

/// The residue mark's outcome as git sees it: nothing pending, and the review no longer lists the path.
private func expectCleared(
    _ path: String,
    in repository: TemporaryRepository,
    sourceLocation: SourceLocation = #_sourceLocation
) async throws {
    #expect(try repository.output(["status", "--porcelain"]).isEmpty, sourceLocation: sourceLocation)
    let review = ReviewRef.workingTree(WorkingTreeGrants.grantForTesting(repository.root))
    let files = try await MarkSeam.client.changedFiles(review, .default, .all).files
    #expect(files.contains { $0.path == path } == false, sourceLocation: sourceLocation)
}

// MARK: - The seam

/// The working-tree implementation of the mark, and the review read that proves what it wrote.
///
/// A namespace rather than a value: every case above went through both implementations while the
/// shell-out existed, and libgit2 is the one left (ADR-007).
enum MarkSeam {
    static let client = ReviewAdapter.libGit2

    static func setViewed(_ target: MarkTarget, _ viewed: Bool, _ repository: URL) async throws {
        try await client.setViewed(.workingTree(WorkingTreeGrants.grantForTesting(repository)), target, viewed)
    }

    /// A region mark on an entry that is not file content on both sides — a changed symlink, a
    /// submodule — refuses rather than splicing, and the file-level `Space` is the recourse, which
    /// never splices (ADR-007). The file ends up marked whole either way, so the cases that
    /// use this assert the same index afterwards.
    static func marksWholeOrRefuses(
        _ target: MarkTarget,
        of file: ChangedFile,
        in repository: TemporaryRepository,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async throws {
        let expected = ReviewError.markRefused(
            path: file.path,
            reason: "git does not store both of its sides as file content, so only the whole file can be marked."
        )
        await #expect(throws: expected, sourceLocation: sourceLocation) {
            try await setViewed(target, true, repository.root)
        }
        // ADR-009's invariant: a refused mark leaves the index exactly as it was.
        #expect(try repository.output(["diff", "--cached"]).isEmpty, sourceLocation: sourceLocation)
        try await setViewed(.file(file), true, repository.root)
    }

    /// The file the review reports for `path`, marks and all.
    static func marked(
        _ path: String,
        in repository: TemporaryRepository,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async throws -> ChangedFile {
        let review = ReviewRef.workingTree(WorkingTreeGrants.grantForTesting(repository.root))
        let files = try await client.changedFiles(review, .default, .all).files
        return try #require(files.first { $0.path == path }, sourceLocation: sourceLocation)
    }
}

// MARK: - Fixture

/// A second repository for a submodule to point at, in its own directory so it is not part of the
/// repository under test.
private func withSubmoduleSource(_ body: (TemporaryRepository) async throws -> Void) async throws {
    let root = URL.temporaryDirectory.appending(path: "CodeReviewTests-submodule-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }

    let source = TemporaryRepository(root: root)
    try source.git(["-c", "init.templateDir=", "init", "--initial-branch", "main"])
    try source.git(["config", "user.name", "CodeReview Tests"])
    try source.git(["config", "user.email", "tests@example.com"])
    try source.git(["config", "commit.gpgsign", "false"])
    try source.commit(["f.txt": "one\n"])
    try await body(source)
}

private func numbered(_ count: Int, replacing changes: [Int: String] = [:]) -> String {
    (1...count).map { "\(changes[$0] ?? "line \($0)")\n" }.joined()
}

extension TemporaryRepository {
    /// `output` decodes; a mark on an undecodable file is asserted on the raw bytes.
    func outputData(_ arguments: [String]) throws -> Data {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["-C", root.path(percentEncoded: false)] + arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = try pipe.fileHandleForReading.readToEnd() ?? Data()
        process.waitUntilExit()
        return data
    }

    /// git's own answer, for asserting on the *index*: the review's read only ever reports the
    /// working tree against `HEAD`, so nothing above the seam can see what a mark wrote.
    func output(_ arguments: [String]) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["-C", root.path(percentEncoded: false)] + arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = try pipe.fileHandleForReading.readToEnd() ?? Data()
        process.waitUntilExit()
        // swiftlint:disable:next optional_data_string_conversion
        return String(decoding: data, as: UTF8.self)
    }
}
