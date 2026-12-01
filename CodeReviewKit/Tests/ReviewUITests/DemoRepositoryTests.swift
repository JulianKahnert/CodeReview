import ConcurrencyExtras
import Foundation
import Models
import ReviewAdapterDemo
import Testing

@testable import ReviewUI

/// The fixtures are written by hand and every preview and reference image is rendered from
/// them, so a hunk whose banner disagrees with its lines would ship a diff that no git
/// could produce.
@Suite("Demo repository")
struct DemoRepositoryTests {
    /// Only the widened fixtures: two of the standard ones predate this check and carry a
    /// count git would not have printed, which is a re-record of their reference images and
    /// so a change of its own.
    @Test("A widened hunk's banner agrees with the lines it carries", arguments: [DiffContext.lines(10), .lines(25)])
    func widenedHunkCountsMatchTheirLines(context: DiffContext) {
        for file in DemoRepository.mixedChanges.changedFiles(at: context) {
            for hunk in file.diff.hunks ?? [] {
                #expect(hunk.lines.count { $0.oldNumber != nil } == hunk.oldCount, "\(file.path) \(hunk.header)")
                #expect(hunk.lines.count { $0.newNumber != nil } == hunk.newCount, "\(file.path) \(hunk.header)")
            }
        }
    }

    /// The two newest hand-written diffs here: the tokenizer's, whose second hunk starts at a line
    /// number chosen to sit inside a construct, and the comparison's, whose second hunk pairs two
    /// removals against one addition — so both get the check the widened fixtures get, including
    /// that each side's numbers really do run consecutively.
    @Test(
        "The hand-written fixtures' banners agree with the lines they carry",
        arguments: [DemoRepository.swiftSource, .intralineChanges]
    )
    func handWrittenFixtureCountsMatchTheirLines(repository: DemoRepository) {
        for file in repository.changedFiles {
            for hunk in file.diff.hunks ?? [] {
                #expect(hunk.lines.count { $0.oldNumber != nil } == hunk.oldCount, "\(file.path) \(hunk.header)")
                #expect(hunk.lines.count { $0.newNumber != nil } == hunk.newCount, "\(file.path) \(hunk.header)")
                // Consecutive on each side, which a hand-written fixture is one typo away from.
                #expect(hunk.lines.compactMap(\.oldNumber) == Array(hunk.oldStart..<(hunk.oldStart + hunk.oldCount)))
                #expect(hunk.lines.compactMap(\.newNumber) == Array(hunk.newStart..<(hunk.newStart + hunk.newCount)))
            }
        }
    }

    @Test("A wider context really shows more, so a preview of it is not a copy")
    func aWiderContextShowsMore() throws {
        let standard = try #require(DemoRepository.mixedChanges.changedFiles(at: .default).last?.diff.hunks)
        let wide = try #require(DemoRepository.mixedChanges.changedFiles(at: .lines(10)).last?.diff.hunks)

        #expect(standard.count == wide.count)
        for (narrow, wide) in zip(standard, wide) {
            #expect(wide.lines.count { $0.kind == .context } > narrow.lines.count { $0.kind == .context })
            // The change itself is the same one, on the same lines.
            let changes = { (hunk: DiffHunk) in
                hunk.lines.filter { $0.kind != .context }.map { ($0.text, $0.oldNumber, $0.newNumber) }
            }
            #expect(changes(wide).map(\.0) == changes(narrow).map(\.0))
            #expect(changes(wide).map(\.1) == changes(narrow).map(\.1))
            #expect(changes(wide).map(\.2) == changes(narrow).map(\.2))
        }
    }

    @Test("The demo client records the edits it is handed instead of touching a file")
    func demoRecordsEdits() async throws {
        let edits = LockIsolated([FileEdit]())
        let edit = FileEdit(path: "a.txt", lines: 1..<2, replacement: ["x"], expecting: ["y"], hasTrailingNewline: true)

        _ = try await ReviewAdapter.demo(.mixedChanges, edits: { edit in edits.withValue { $0.append(edit) } })
            .write(.workingTree(GrantID()), .text(TextContribution(edit)))

        #expect(edits.value == [edit])
    }

    @Test("The demo client can script a refusal, so a reducer test can drive one")
    func demoScriptsARefusal() async {
        let client = ReviewAdapter.demo(.mixedChanges, applyEditFailure: .editConflicted(path: "a.txt"))
        let edit = FileEdit(path: "a.txt", lines: 1..<2, replacement: ["x"], expecting: ["y"], hasTrailingNewline: true)

        await #expect(throws: ReviewError.editConflicted(path: "a.txt")) {
            try await client.write(.workingTree(GrantID()), .text(TextContribution(edit)))
        }
    }
}
