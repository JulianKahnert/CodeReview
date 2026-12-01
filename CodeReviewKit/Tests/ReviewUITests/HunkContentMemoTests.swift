import ComposableArchitecture
import Foundation
import Models
import ReviewAdapterDemo
import Testing

@testable import ReviewUI

/// `hunkContents` re-shapes the whole file on every read (#171): `HunkRunCache`'s one-slot memo is
/// what stops a scroll frame from paying that cost again. This suite pins the regression — a
/// sequence of reads and scroll-frame actions that change nothing resolves once — and, for each of
/// `HunkRunCache.ContentKey`'s eleven fields, that changing it alone still invalidates the memo.
@Suite("Hunk content memo")
@MainActor
struct HunkContentMemoTests {
    // MARK: - The regression itself

    @Test("Reading hunkContents repeatedly, with nothing changed, resolves the rows exactly once")
    func repeatedReadsResolveOnce() {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [bigFile(lines: 1000)]))

        let first = state.diff.hunkContents
        for _ in 0..<19 {
            #expect(state.diff.hunkContents == first)
        }

        #expect(state.diff.hunkRuns.resolutionCount == 1)
    }

    @Test("A scroll frame's topRowChanged dispatch resolves no rows")
    func scrollFrameDoesNotReResolve() async {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [bigFile(lines: 1000)]))
        let warmed = state.diff.hunkContents
        let store = TestStore.marking(state)

        await store.send(.diff(.topRowChanged("scroll-frame-row"))) {
            $0.diff.topVisibleRowID = "scroll-frame-row"
        }

        #expect(store.state.diff.hunkContents == warmed)
        #expect(store.state.diff.hunkRuns.resolutionCount == 1)
    }

    // MARK: - Every key field, changed alone, invalidates the memo

    @Test("file: a rewritten line invalidates the memo")
    func changingTheFileChangesTheRows() {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [changed("a.txt", hunks: 1)]))
        let before = state.diff.hunkContents

        state.apply(ChangeSet(files: [changed("a.txt", hunks: 1, text: "rewritten")]))

        #expect(before != state.diff.hunkContents)
    }

    @Test("collapsed: folding the highlighted atom invalidates the memo")
    func foldingChangesTheRows() {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [changed("a.txt", hunks: 1)]))
        state.setFocus(.diff)
        let before = state.diff.hunkContents

        state.diff.toggleHighlightedFold()

        #expect(before != state.diff.hunkContents)
    }

    @Test("splitHunks: a session split not carried by the file invalidates the memo")
    func aSessionSplitChangesTheRows() {
        let file = ChangedFile(path: "a.txt", change: .modified, diff: .text([
            hunk(id: 0, covering: 1...9, changing: [3, 6])
        ]))
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [file]))
        state.setFocus(.diff)
        let before = state.diff.hunkContents

        // Plants a `sessionSplits` anchor without touching `files` — the one way `isSplit`
        // changes independently of the `file` key field (ADR-009).
        state.diff.settle(.run(file, file.hunks[0], 0), viewed: true, wasSplit: false, disagrees: false)

        #expect(before != state.diff.hunkContents)
    }

    @Test("threads: a new review thread invalidates the memo")
    func addingAThreadChangesTheRows() {
        var state = pullRequest(reviewing: [changed("a.txt", hunks: 1)])
        let before = state.diff.hunkContents

        state.writeThreads([
            ReviewThread(
                id: "t1",
                path: "a.txt",
                anchor: .line(1, side: .new),
                comments: [ReviewThread.Comment(id: "c1", author: "octocat", body: "note", createdAt: Date())]
            )
        ])

        #expect(before != state.diff.hunkContents)
    }

    @Test("anchor: opening the comment layer invalidates the memo")
    func openingCommentsChangesTheRows() {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [changed("a.txt", hunks: 1)]))
        state.setFocus(.diff)
        let before = state.diff.hunkContents

        state.diff.toggleComments()

        #expect(before != state.diff.hunkContents)
    }

    @Test("lineMode: entering the line layer, then stepping its cursor, each invalidate the memo")
    func lineModeChangesTheRows() throws {
        let file = ChangedFile(path: "a.txt", change: .modified, diff: .text([
            hunk(id: 0, covering: 1...9, changing: [3, 6])
        ]))
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [file]))
        state.setFocus(.diff)
        let beforeLayer = state.diff.hunkContents

        state.diff.enterLineLayer()
        let afterEnter = state.diff.hunkContents
        #expect(beforeLayer != afterEnter)

        state.diff.lineMode?.moveCursor(by: 1)

        #expect(afterEnter != state.diff.hunkContents)
    }

    @Test("editedHunk: opening an editor session invalidates the memo")
    func openingAnEditorSessionChangesTheRows() {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [changed("a.txt", hunks: 1)]))
        state.setFocus(.diff)
        let before = state.diff.hunkContents

        state.enterInsert()

        #expect(before != state.diff.hunkContents)
    }

    @Test("marksInFlight: an in-flight mark on the highlighted hunk invalidates the memo")
    func aPendingMarkChangesTheRows() throws {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [changed("a.txt", hunks: 1)]))
        state.setFocus(.diff)
        let before = state.diff.hunkContents

        let file = try #require(state.diff.selectedFile)
        let target = MarkTarget.hunk(file, try #require(file.hunks.first))
        state.diff.$marksInFlight.withLock { _ = $0.insert(target.key) }

        #expect(before != state.diff.hunkContents)
    }

    @Test("highlighted: stepping the highlight invalidates the memo")
    func steppingTheHighlightChangesTheRows() {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [changed("a.txt", hunks: 2)]))
        state.setFocus(.diff)
        state.diff.highlight(0)
        let before = state.diff.hunkContents

        state.diff.highlight(1)

        #expect(before != state.diff.hunkContents)
    }

    @Test("isFocused: losing focus while a hunk is highlighted invalidates the memo")
    func losingFocusChangesTheRows() {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [changed("a.txt", hunks: 1)]))
        state.setFocus(.diff)
        state.diff.highlight(0)
        let before = state.diff.hunkContents

        state.setFocus(.fileList)

        #expect(before != state.diff.hunkContents)
    }

    @Test("tourStep: starting the guided tour on a highlighted hunk invalidates the memo")
    func startingTheTourChangesTheRows() {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [changed("a.txt", hunks: 1)]))
        state.setFocus(.diff)
        state.diff.highlight(0)
        let before = state.diff.hunkContents

        state.tourStep = .hunkMode
        state.syncTourAnchor()

        #expect(before != state.diff.hunkContents)
    }
}

// MARK: - The big-file fixture

/// A single hunk of `count` lines, cycling through addition/removal/context — what a scroll frame
/// resolves against in the running app (#171).
private func bigFile(lines count: Int) -> ChangedFile {
    var lines: [DiffLine] = []
    for index in 0..<count {
        let text = "    let value\(index) = compute(\"payload \(index)\", index: \(index)) // note \(index)"
        if index % 3 == 0 {
            lines.append(.addition(index, new: index + 1, text))
        } else if index % 3 == 1 {
            lines.append(.removal(index, old: index + 1, text))
        } else {
            lines.append(.context(index, old: index + 1, new: index + 1, text))
        }
    }
    return ChangedFile(
        path: "Sources/Big.swift",
        change: .modified,
        diff: .text([
            DiffHunk(
                id: 0,
                oldStart: 1,
                oldCount: count,
                newStart: 1,
                newCount: count,
                heading: "",
                lines: lines
            )
        ])
    )
}
