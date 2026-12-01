import Foundation
import Testing

@testable import Models

@Suite("Unified diff parsing")
struct UnifiedDiffTests {
    @Test("A modification yields one hunk with both sides numbered")
    func modification() throws {
        // Built line by line rather than as a multiline literal: git writes a lone
        // space for an empty context line, and editors strip trailing whitespace.
        let patch = [
            "diff --git a/README.md b/README.md",
            "index 1234567..89abcde 100644",
            "--- a/README.md",
            "+++ b/README.md",
            "@@ -1,4 +1,5 @@",
            " # Title",
            "-old line",
            "+new line",
            "+another new line",
            " ",
            " tail"
        ].joined(separator: "\n")

        let sections = UnifiedDiff.parse(patch)
        #expect(sections.count == 1)
        let section = try #require(sections.first)
        #expect(section.oldPath == "README.md")
        #expect(section.newPath == "README.md")

        let hunks = try #require(section.diff.hunks)
        #expect(hunks.count == 1)
        let hunk = try #require(hunks.first)
        #expect(hunk.oldStart == 1)
        #expect(hunk.oldCount == 4)
        #expect(hunk.newStart == 1)
        #expect(hunk.newCount == 5)
        #expect(hunk.header == "@@ -1,4 +1,5 @@")
        #expect(hunk.heading.isEmpty)

        #expect(hunk.lines.map(\.kind) == [.context, .removal, .addition, .addition, .context, .context])
        #expect(hunk.lines.map(\.oldNumber) == [1, 2, nil, nil, 3, 4])
        #expect(hunk.lines.map(\.newNumber) == [1, nil, 2, 3, 4, 5])
        #expect(hunk.lines.map(\.text) == ["# Title", "old line", "new line", "another new line", "", "tail"])
    }

    @Test("A new file has no old side")
    func addedFile() throws {
        let patch = """
            diff --git a/CHANGELOG.md b/CHANGELOG.md
            new file mode 100644
            index 0000000..e69de29
            --- /dev/null
            +++ b/CHANGELOG.md
            @@ -0,0 +1,2 @@
            +# Changelog
            +
            """

        let section = try #require(UnifiedDiff.parse(patch).first)
        #expect(section.oldPath == nil)
        #expect(section.newPath == "CHANGELOG.md")
        let hunk = try #require(section.diff.hunks?.first)
        #expect(hunk.oldStart == 0)
        #expect(hunk.oldCount == 0)
        #expect(hunk.lines.map(\.kind) == [.addition, .addition])
        #expect(hunk.lines.map(\.newNumber) == [1, 2])
    }

    @Test("A binary file is reported as binary rather than as empty text")
    func binaryFile() throws {
        let patch = """
            diff --git a/icon.png b/icon.png
            index 1111111..2222222 100644
            Binary files a/icon.png and b/icon.png differ
            """

        let section = try #require(UnifiedDiff.parse(patch).first)
        #expect(section.diff == .binary)
    }

    @Test("An exact rename carries no hunks and no paths of its own")
    func exactRename() throws {
        let patch = """
            diff --git a/notes/client.md b/docs/client.md
            similarity index 100%
            rename from notes/client.md
            rename to docs/client.md
            """

        let section = try #require(UnifiedDiff.parse(patch).first)
        #expect(section.oldPath == nil)
        #expect(section.newPath == nil)
        #expect(section.diff == .text([]))
    }

    @Test("A missing trailing newline is kept as its own line")
    func missingTrailingNewline() throws {
        let patch = """
            diff --git a/a.txt b/a.txt
            --- a/a.txt
            +++ b/a.txt
            @@ -1 +1 @@
            -one
            +two
            \\ No newline at end of file
            """

        let hunk = try #require(UnifiedDiff.parse(patch).first?.diff.hunks?.first)
        // An omitted count means a single line.
        #expect(hunk.oldCount == 1)
        #expect(hunk.newCount == 1)
        #expect(hunk.lines.map(\.kind) == [.removal, .addition, .noNewline])
        let marker = try #require(hunk.lines.last)
        #expect(marker.oldNumber == nil)
        #expect(marker.newNumber == nil)
    }

    @Test("The text after the closing @@ is kept as the hunk's heading")
    func hunkHeading() throws {
        let patch = """
            diff --git a/App.swift b/App.swift
            --- a/App.swift
            +++ b/App.swift
            @@ -12,3 +12,4 @@ struct App: SwiftUI.App {
                 var body: some Scene {
            +        WindowGroup { AppView() }
                 }
             }
            """

        let hunk = try #require(UnifiedDiff.parse(patch).first?.diff.hunks?.first)
        #expect(hunk.heading == "struct App: SwiftUI.App {")
        #expect(hunk.header == "@@ -12,3 +12,4 @@")
    }

    @Test("Content that looks like a diff header is content once a hunk has started")
    func contentThatLooksLikeAHeader() throws {
        let patch = """
            diff --git a/patch.txt b/patch.txt
            --- a/patch.txt
            +++ b/patch.txt
            @@ -1,2 +1,2 @@
            --- a/old
            +++ b/new
            """

        let hunk = try #require(UnifiedDiff.parse(patch).first?.diff.hunks?.first)
        #expect(hunk.lines.map(\.kind) == [.removal, .addition])
        #expect(hunk.lines.map(\.text) == ["-- a/old", "++ b/new"])
    }

    @Test("Several files in one patch are split at the diff --git boundaries")
    func multipleFiles() throws {
        let patch = """
            diff --git a/one.txt b/one.txt
            --- a/one.txt
            +++ b/one.txt
            @@ -1 +1 @@
            -one
            +ONE
            diff --git a/two.txt b/two.txt
            --- a/two.txt
            +++ b/two.txt
            @@ -1 +1 @@
            -two
            +TWO
            """

        let sections = UnifiedDiff.parse(patch)
        #expect(sections.map(\.newPath) == ["one.txt", "two.txt"])
        #expect(sections.compactMap { $0.diff.hunks?.count } == [1, 1])
    }

    @Test("Several hunks in one file are numbered in order")
    func multipleHunks() throws {
        let patch = """
            diff --git a/a.swift b/a.swift
            --- a/a.swift
            +++ b/a.swift
            @@ -1,2 +1,2 @@
            -a
            +A
             b
            @@ -30,2 +30,2 @@
            -c
            +C
             d
            """

        let hunks = try #require(UnifiedDiff.parse(patch).first?.diff.hunks)
        #expect(hunks.map(\.id) == [0, 1])
        #expect(hunks.map(\.oldStart) == [1, 30])
    }

    @Test("A context line that lost its marker space still reads as context")
    func contextLineWithStrippedMarker() throws {
        let patch = [
            "diff --git a/a.txt b/a.txt",
            "--- a/a.txt",
            "+++ b/a.txt",
            "@@ -1,3 +1,3 @@",
            " one",
            "",
            "-three",
            "+THREE"
        ].joined(separator: "\n")

        let hunk = try #require(UnifiedDiff.parse(patch).first?.diff.hunks?.first)
        #expect(hunk.lines.map(\.kind) == [.context, .context, .removal, .addition])
        #expect(hunk.lines.map(\.oldNumber) == [1, 2, 3, nil])
    }

    @Test("A path containing a space loses git's tab terminator, not part of its name")
    func pathWithSpace() throws {
        // git appends a literal TAB to these two lines whenever the path contains
        // whitespace — its disambiguation for `patch`.
        let patch = [
            "diff --git a/Preview Content/notes.md b/Preview Content/notes.md",
            "--- a/Preview Content/notes.md\t",
            "+++ b/Preview Content/notes.md\t",
            "@@ -1 +1 @@",
            "-old",
            "+new"
        ].joined(separator: "\n")

        let section = try #require(UnifiedDiff.parse(patch).first)
        #expect(section.oldPath == "Preview Content/notes.md")
        #expect(section.newPath == "Preview Content/notes.md")
    }

    @Test("The two sections of a type change fold into one diff with unique hunk ids")
    func combinesTypeChangeSections() throws {
        let patch = [
            "diff --git a/config.yml b/config.yml",
            "deleted file mode 100644",
            "--- a/config.yml",
            "+++ /dev/null",
            "@@ -1,2 +0,0 @@",
            "-port: 8080",
            "-host: local",
            "diff --git a/config.yml b/config.yml",
            "new file mode 120000",
            "--- /dev/null",
            "+++ b/config.yml",
            "@@ -0,0 +1 @@",
            "+shared/config.yml"
        ].joined(separator: "\n")

        let combined = UnifiedDiff.combine(UnifiedDiff.parse(patch))

        let hunks = try #require(combined.hunks)
        #expect(hunks.count == 2)
        #expect(hunks.map(\.id) == [0, 1])
        #expect(hunks.flatMap(\.lines).map(\.kind) == [.removal, .removal, .addition])
    }

    @Test("Combining keeps binary binary, whichever section reports it")
    func combineKeepsBinary() {
        let patch = [
            "diff --git a/icon.png b/icon.png",
            "Binary files a/icon.png and b/icon.png differ"
        ].joined(separator: "\n")

        #expect(UnifiedDiff.combine(UnifiedDiff.parse(patch)) == .binary)
        #expect(UnifiedDiff.combine([]) == .text([]))
    }

    @Test("An empty patch parses to nothing")
    func emptyPatch() {
        #expect(UnifiedDiff.parse("").isEmpty)
        #expect(UnifiedDiff.parse("\n").isEmpty)
    }

    // MARK: - Hunk headers

    /// One `@@` line and the four numbers it has to yield.
    struct HeaderForm: Sendable {
        let text: String
        let oldStart: Int
        let oldCount: Int
        let newStart: Int
        let newCount: Int
        let heading: String
    }

    @Test(
        "Every hunk-header form git writes is read, an omitted count meaning one line",
        arguments: [
            HeaderForm(text: "@@ -1,4 +1,5 @@", oldStart: 1, oldCount: 4, newStart: 1, newCount: 5, heading: ""),
            HeaderForm(text: "@@ -3 +3,2 @@", oldStart: 3, oldCount: 1, newStart: 3, newCount: 2, heading: ""),
            HeaderForm(text: "@@ -7,2 +9 @@", oldStart: 7, oldCount: 2, newStart: 9, newCount: 1, heading: ""),
            HeaderForm(text: "@@ -1 +1 @@", oldStart: 1, oldCount: 1, newStart: 1, newCount: 1, heading: ""),
            HeaderForm(text: "@@ -0,0 +1,2 @@", oldStart: 0, oldCount: 0, newStart: 1, newCount: 2, heading: ""),
            HeaderForm(
                text: "@@ -1,2 +1,2 @@ func run() throws {",
                oldStart: 1,
                oldCount: 2,
                newStart: 1,
                newCount: 2,
                heading: "func run() throws {"
            ),
            HeaderForm(
                text: "@@ -1,2 +1,2 @@ // a @@ inside the heading, and a + too",
                oldStart: 1,
                oldCount: 2,
                newStart: 1,
                newCount: 2,
                heading: "// a @@ inside the heading, and a + too"
            )
        ]
    )
    func hunkHeaderForms(form: HeaderForm) throws {
        let patch = gitPatch(
            "diff --git a/a.txt b/a.txt",
            "--- a/a.txt",
            "+++ b/a.txt",
            form.text,
            "-old",
            "+new"
        )

        let hunk = try #require(UnifiedDiff.parse(patch).first?.diff.hunks?.first)
        #expect(hunk.oldStart == form.oldStart)
        #expect(hunk.oldCount == form.oldCount)
        #expect(hunk.newStart == form.newStart)
        #expect(hunk.newCount == form.newCount)
        #expect(hunk.heading == form.heading)
    }

    @Test("A hunk header whose numbers are not numbers is not a hunk")
    func malformedHunkHeader() throws {
        let patch = gitPatch(
            "diff --git a/a.txt b/a.txt",
            "--- a/a.txt",
            "+++ b/a.txt",
            "@@ -x,y +1,2 @@",
            "-old",
            "+new"
        )

        let section = try #require(UnifiedDiff.parse(patch).first)
        // No hunk was ever opened, so the lines that would have belonged to it are dropped.
        #expect(section.diff == .text([]))
    }

    // MARK: - Line numbering

    @Test("Line numbers keep counting correctly across several hunks")
    func numberingAcrossHunks() throws {
        let patch = gitPatch(
            "diff --git a/a.swift b/a.swift",
            "--- a/a.swift",
            "+++ b/a.swift",
            "@@ -1,4 +1,5 @@",
            " one",
            "-two",
            "+TWO",
            "+two and a half",
            " three",
            " four",
            "@@ -20,3 +21,2 @@ func tail() {",
            " twenty",
            "-twenty-one",
            " twenty-two"
        )

        let hunks = try #require(UnifiedDiff.parse(patch).first?.diff.hunks)
        #expect(hunks.count == 2)

        let first = try #require(hunks.first)
        #expect(first.lines.map(\.id) == [0, 1, 2, 3, 4, 5])
        #expect(first.lines.map(\.oldNumber) == [1, 2, nil, nil, 3, 4])
        #expect(first.lines.map(\.newNumber) == [1, nil, 2, 3, 4, 5])

        let second = try #require(hunks.last)
        #expect(second.id == 1)
        #expect(second.heading == "func tail() {")
        #expect(second.lines.map(\.id) == [0, 1, 2])
        #expect(second.lines.map(\.oldNumber) == [20, 21, 22])
        #expect(second.lines.map(\.newNumber) == [21, nil, 22])
    }

    @Test("A marker with nothing behind it is an empty line, not a dropped one")
    func emptyAddedAndRemovedLines() throws {
        let patch = gitPatch(
            "diff --git a/a.txt b/a.txt",
            "--- a/a.txt",
            "+++ b/a.txt",
            "@@ -1,2 +1,2 @@",
            "-",
            "+"
        )

        let hunk = try #require(UnifiedDiff.parse(patch).first?.diff.hunks?.first)
        #expect(hunk.lines.map(\.kind) == [.removal, .addition])
        #expect(hunk.lines.map(\.text) == ["", ""])
        #expect(hunk.lines.map(\.oldNumber) == [1, nil])
        #expect(hunk.lines.map(\.newNumber) == [nil, 1])
    }

    @Test("A final empty context line survives the trailing-newline strip")
    func finalEmptyContextLine() throws {
        // Only the newline that terminates the last line is dropped; a genuinely empty
        // last line — a context line whose marker space was stripped — has to stay.
        let patch = gitPatch(
            "diff --git a/a.txt b/a.txt",
            "--- a/a.txt",
            "+++ b/a.txt",
            "@@ -1,2 +1,2 @@",
            "-old",
            "+new",
            ""
        )

        let hunk = try #require(UnifiedDiff.parse(patch).first?.diff.hunks?.first)
        #expect(hunk.lines.map(\.kind) == [.removal, .addition, .context])
        #expect(hunk.lines.map(\.text) == ["old", "new", ""])
        #expect(hunk.lines.map(\.oldNumber) == [1, nil, 2])
        #expect(hunk.lines.map(\.newNumber) == [nil, 1, 2])
    }

    // MARK: - The awkward shapes

    @Test("The no-newline marker interrupts neither side's numbering")
    func noNewlineOnBothSides() throws {
        let patch = gitPatch(
            "diff --git a/a.txt b/a.txt",
            "--- a/a.txt",
            "+++ b/a.txt",
            "@@ -1,2 +1,2 @@",
            " keep",
            "-old tail",
            "\\ No newline at end of file",
            "+new tail",
            "\\ No newline at end of file"
        )

        let hunk = try #require(UnifiedDiff.parse(patch).first?.diff.hunks?.first)
        #expect(hunk.lines.map(\.kind) == [.context, .removal, .noNewline, .addition, .noNewline])
        #expect(hunk.lines.map(\.oldNumber) == [1, 2, nil, nil, nil])
        #expect(hunk.lines.map(\.newNumber) == [1, nil, nil, 2, nil])
        #expect(hunk.lines.map(\.text) == [
            "keep", "old tail", " No newline at end of file", "new tail", " No newline at end of file"
        ])
    }

    @Test("A deleted file has no new side")
    func deletedFile() throws {
        let patch = gitPatch(
            "diff --git a/gone.swift b/gone.swift",
            "deleted file mode 100644",
            "index 1234567..0000000",
            "--- a/gone.swift",
            "+++ /dev/null",
            "@@ -1,3 +0,0 @@",
            "-import Foundation",
            "-",
            "-struct Gone {}"
        )

        let section = try #require(UnifiedDiff.parse(patch).first)
        #expect(section.oldPath == "gone.swift")
        #expect(section.newPath == nil)

        let hunk = try #require(section.diff.hunks?.first)
        #expect(hunk.newStart == 0)
        #expect(hunk.newCount == 0)
        #expect(hunk.lines.map(\.oldNumber) == [1, 2, 3])
        #expect(hunk.lines.allSatisfy { $0.newNumber == nil })
    }

    @Test("A new empty file is a section with no hunks rather than no section")
    func emptyNewFile() throws {
        let patch = gitPatch(
            "diff --git a/empty.txt b/empty.txt",
            "new file mode 100644",
            "index 0000000..e69de29"
        )

        let section = try #require(UnifiedDiff.parse(patch).first)
        #expect(section.oldPath == nil)
        #expect(section.newPath == nil)
        #expect(section.diff == .text([]))
    }

    @Test("A mode change on its own carries no hunks")
    func modeChangeOnly() throws {
        let patch = gitPatch(
            "diff --git a/run.sh b/run.sh",
            "old mode 100644",
            "new mode 100755"
        )

        #expect(try #require(UnifiedDiff.parse(patch).first).diff == .text([]))
    }

    @Test("A rename with edits keeps both paths and only the edits")
    func renameWithEdits() throws {
        let patch = gitPatch(
            "diff --git a/notes/client.md b/docs/client.md",
            "similarity index 87%",
            "rename from notes/client.md",
            "rename to docs/client.md",
            "index 1234567..89abcde 100644",
            "--- a/notes/client.md",
            "+++ b/docs/client.md",
            "@@ -1,3 +1,3 @@",
            " # Client",
            "-old sentence",
            "+new sentence"
        )

        let section = try #require(UnifiedDiff.parse(patch).first)
        #expect(section.oldPath == "notes/client.md")
        #expect(section.newPath == "docs/client.md")

        let hunk = try #require(section.diff.hunks?.first)
        #expect(hunk.lines.map(\.kind) == [.context, .removal, .addition])
        #expect(hunk.lines.map(\.text) == ["# Client", "old sentence", "new sentence"])
    }

    @Test("git's inline binary patch is binary too, and its payload is not read as text")
    func gitBinaryPatch() throws {
        let patch = gitPatch(
            "diff --git a/icon.png b/icon.png",
            "index 1111111..2222222 100644",
            "GIT binary patch",
            "literal 12",
            "zcmZ?wbhEHb",
            "",
            "literal 0",
            "HcmV?d00001"
        )

        #expect(try #require(UnifiedDiff.parse(patch).first).diff == .binary)
    }

    @Test("A section that starts straight at a hunk still parses that hunk")
    func sectionWithoutFileHeaders() throws {
        let patch = gitPatch(
            "diff --git a/a.txt b/a.txt",
            "@@ -1 +1 @@",
            "-a",
            "+A"
        )

        let section = try #require(UnifiedDiff.parse(patch).first)
        #expect(section.oldPath == nil)
        #expect(section.newPath == nil)
        #expect(section.diff.hunks?.count == 1)
    }

    @Test("A path with non-ASCII characters survives unquoted")
    func unicodePath() throws {
        let patch = gitPatch(
            "diff --git a/docs/Übersicht.md b/docs/Übersicht.md",
            "--- a/docs/Übersicht.md",
            "+++ b/docs/Übersicht.md",
            "@@ -1 +1 @@",
            "-alt",
            "+neu"
        )

        let section = try #require(UnifiedDiff.parse(patch).first)
        #expect(section.oldPath == "docs/Übersicht.md")
        #expect(section.newPath == "docs/Übersicht.md")
    }

    @Test("A C-quoted path is handed back verbatim, quotes, prefix and all")
    func quotedPath() throws {
        // git only quotes when `core.quotepath` is on; the client turns it off, so this
        // shape does not reach the app. Unquoting it here would be guesswork.
        let patch = gitPatch(
            "diff --git \"a/na\\303\\244me.txt\" \"b/na\\303\\244me.txt\"",
            "--- \"a/na\\303\\244me.txt\"",
            "+++ \"b/na\\303\\244me.txt\"",
            "@@ -1 +1 @@",
            "-alt",
            "+neu"
        )

        let section = try #require(UnifiedDiff.parse(patch).first)
        #expect(section.oldPath == "\"a/na\\303\\244me.txt\"")
        #expect(section.newPath == "\"b/na\\303\\244me.txt\"")
    }

    @Test("A file whose content is CRLF keeps its carriage returns and its line breaks")
    func crlfContent() throws {
        // git frames the patch with LF and leaves the file's own CRLF inside the line,
        // so every content line here ends in a carriage return.
        let patch = gitPatch(
            "diff --git a/a.txt b/a.txt",
            "--- a/a.txt",
            "+++ b/a.txt",
            "@@ -1,3 +1,3 @@",
            " context\r",
            "-old\r",
            "+new\r",
            " tail\r"
        )

        let hunk = try #require(UnifiedDiff.parse(patch).first?.diff.hunks?.first)
        #expect(hunk.lines.map(\.kind) == [.context, .removal, .addition, .context])
        #expect(hunk.lines.map(\.text) == ["context\r", "old\r", "new\r", "tail\r"])
        #expect(hunk.lines.map(\.oldNumber) == [1, 2, nil, 3])
        #expect(hunk.lines.map(\.newNumber) == [1, nil, 2, 3])
    }

    // MARK: - Content that looks like diff syntax

    @Test("Content that looks like git's own framing stays content")
    func contentThatLooksLikeFraming() throws {
        let patch = gitPatch(
            "diff --git a/patch.md b/patch.md",
            "--- a/patch.md",
            "+++ b/patch.md",
            "@@ -1,4 +1,4 @@",
            "+diff --git a/fake b/fake",
            "+@@ -1,1 +1,1 @@",
            "-@@ -9,9 +9,9 @@",
            " diff --git a/still b/content"
        )

        let sections = UnifiedDiff.parse(patch)
        #expect(sections.count == 1)

        let hunk = try #require(sections.first?.diff.hunks?.first)
        #expect(hunk.lines.map(\.kind) == [.addition, .addition, .removal, .context])
        #expect(hunk.lines.map(\.text) == [
            "diff --git a/fake b/fake",
            "@@ -1,1 +1,1 @@",
            "@@ -9,9 +9,9 @@",
            "diff --git a/still b/content"
        ])
        #expect(hunk.lines.map(\.oldNumber) == [nil, nil, 1, 2])
        #expect(hunk.lines.map(\.newNumber) == [1, 2, nil, 3])
    }

    // MARK: - Malformed input

    @Test("Anything before the first diff --git belongs to no section")
    func preambleIsIgnored() throws {
        let patch = gitPatch(
            "commit 0123456789abcdef0123456789abcdef01234567",
            "Author: A Reviewer <reviewer@example.com>",
            "",
            "    Subject line",
            "",
            "diff --git a/a.txt b/a.txt",
            "--- a/a.txt",
            "+++ b/a.txt",
            "@@ -1 +1 @@",
            "-a",
            "+A"
        )

        let sections = UnifiedDiff.parse(patch)
        #expect(sections.count == 1)
        #expect(sections.first?.newPath == "a.txt")
        #expect(sections.first?.diff.hunks?.count == 1)
    }

    @Test("A patch with no diff --git line yields no sections at all")
    func patchWithoutASectionHeader() {
        let patch = gitPatch(
            "--- a/a.txt",
            "+++ b/a.txt",
            "@@ -1 +1 @@",
            "-a",
            "+A"
        )

        #expect(UnifiedDiff.parse(patch).isEmpty)
    }

    @Test("A truncated hunk keeps the lines it has; the header counts are not checked")
    func truncatedHunk() throws {
        let patch = gitPatch(
            "diff --git a/a.txt b/a.txt",
            "--- a/a.txt",
            "+++ b/a.txt",
            "@@ -1,5 +1,6 @@",
            " one",
            "-two"
        )

        let hunk = try #require(UnifiedDiff.parse(patch).first?.diff.hunks?.first)
        // The header is recorded as written and the numbering follows the lines that are
        // actually there — the parser never reconciles the two.
        #expect(hunk.oldCount == 5)
        #expect(hunk.newCount == 6)
        #expect(hunk.lines.map(\.kind) == [.context, .removal])
        #expect(hunk.lines.map(\.oldNumber) == [1, 2])
    }

    @Test("A line that is no kind of diff line closes the hunk and is dropped")
    func garbageInsideAHunk() throws {
        let patch = gitPatch(
            "diff --git a/a.txt b/a.txt",
            "--- a/a.txt",
            "+++ b/a.txt",
            "@@ -1,3 +1,3 @@",
            " one",
            "-two",
            "*** truncated by something upstream ***",
            "+TWO"
        )

        let hunks = try #require(UnifiedDiff.parse(patch).first?.diff.hunks)
        #expect(hunks.count == 1)
        #expect(hunks.first?.lines.map(\.kind) == [.context, .removal])
    }

    // MARK: - Several files, and combining

    @Test("Files of every shape survive being split out of one patch")
    func mixedShapesInOnePatch() throws {
        let patch = gitPatch(
            "diff --git a/one.txt b/one.txt",
            "--- a/one.txt",
            "+++ b/one.txt",
            "@@ -1 +1 @@",
            "-one",
            "+ONE",
            "diff --git a/icon.png b/icon.png",
            "Binary files a/icon.png and b/icon.png differ",
            "diff --git a/notes.md b/docs/notes.md",
            "similarity index 100%",
            "rename from notes.md",
            "rename to docs/notes.md",
            "diff --git a/two.txt b/two.txt",
            "--- a/two.txt",
            "+++ b/two.txt",
            "@@ -5,2 +5,2 @@ context heading",
            "-two",
            "+TWO",
            " tail"
        )

        let sections = UnifiedDiff.parse(patch)
        try #require(sections.count == 4)
        #expect(sections.map(\.newPath) == ["one.txt", nil, nil, "two.txt"])
        #expect(sections[0].diff.hunks?.count == 1)
        #expect(sections[1].diff == .binary)
        #expect(sections[2].diff == .text([]))

        let last = try #require(sections[3].diff.hunks?.first)
        #expect(last.oldStart == 5)
        #expect(last.heading == "context heading")
        #expect(last.lines.map(\.oldNumber) == [5, nil, 6])
        #expect(last.lines.map(\.newNumber) == [nil, 5, 6])
    }

    @Test("Combining renumbers ids across sections and skips the ones with no hunks")
    func combineSkipsSectionsWithoutHunks() throws {
        let patch = gitPatch(
            "diff --git a/a.txt b/a.txt",
            "--- a/a.txt",
            "+++ b/a.txt",
            "@@ -1 +1 @@",
            "-a",
            "+A",
            "diff --git a/b.txt b/moved/b.txt",
            "similarity index 100%",
            "rename from b.txt",
            "rename to moved/b.txt",
            "diff --git a/c.txt b/c.txt",
            "--- a/c.txt",
            "+++ b/c.txt",
            "@@ -1 +1 @@",
            "-c",
            "+C",
            "@@ -9 +9 @@",
            "-i",
            "+I"
        )

        let hunks = try #require(UnifiedDiff.combine(UnifiedDiff.parse(patch)).hunks)
        #expect(hunks.map(\.id) == [0, 1, 2])
        #expect(hunks.map(\.oldStart) == [1, 1, 9])
        #expect(hunks.flatMap(\.lines).map(\.text) == ["a", "A", "c", "C", "i", "I"])
    }

    @Test("Combining a single section leaves its hunks exactly as they were")
    func combineOfOneSectionIsIdentity() throws {
        let sections = UnifiedDiff.parse(
            gitPatch(
                "diff --git a/a.txt b/a.txt",
                "--- a/a.txt",
                "+++ b/a.txt",
                "@@ -1 +1 @@",
                "-a",
                "+A"
            )
        )

        #expect(UnifiedDiff.combine(sections) == sections.first?.diff)
    }
}

/// A measuring device, not a regression gate — it answers the reviewer's performance
/// question with numbers instead of guesses, so it only runs when asked to:
/// `BENCHMARK=1 swift test -c release --filter UnifiedDiffBenchmark`.
@Suite("Unified diff parsing benchmark", .enabled(if: ProcessInfo.processInfo.environment["BENCHMARK"] == "1"))
struct UnifiedDiffBenchmark {
    @Test("Times parse on generated large patches")
    func parseThroughput() async {
        let singleFile = generatedPatch(files: 1, hunksPerFile: 500, linesPerHunk: 100)
        let manyFiles = generatedPatch(files: 50, hunksPerFile: 10, linesPerHunk: 100)
        let perFilePatches = (0..<50).map { _ in generatedPatch(files: 1, hunksPerFile: 10, linesPerHunk: 100) }

        measure("serial     1 file × 50k lines ", patch: singleFile)
        measure("serial    50 files × 1k lines ", patch: manyFiles)
        await measureSectionsInParallel("parallel  50 files × 1k lines ", patch: manyFiles)
        measureCalls("serial    50 parse calls      ", patches: perFilePatches)
        await measureCallsInParallel("parallel  50 parse calls      ", patches: perFilePatches)
    }

    /// The production shape: one `parse` call per `git diff` invocation.
    private func measure(_ label: String, patch: String) {
        report(label, bytes: patch.utf8.count) {
            UnifiedDiff.parse(patch).reduce(0) { $0 + lineCount(of: $1) }
        }
    }

    /// The hypothetical the reviewer asked about: sections of one large patch parsed
    /// concurrently. The chunking runs inside the timed region because a parallel
    /// `parse` would have to pay for it too.
    private func measureSectionsInParallel(_ label: String, patch: String) async {
        await reportAsync(label, bytes: patch.utf8.count) {
            var chunks: [Substring] = []
            var start = patch.startIndex
            var boundaries = patch.ranges(of: "\ndiff --git ").map { patch.index(after: $0.lowerBound) }
            boundaries.append(patch.endIndex)
            for boundary in boundaries {
                chunks.append(patch[start..<boundary])
                start = boundary
            }
            return await withTaskGroup(of: Int.self) { group in
                for chunk in chunks {
                    group.addTask { UnifiedDiff.parse(String(chunk)).reduce(0) { $0 + lineCount(of: $1) } }
                }
                return await group.reduce(0, +)
            }
        }
    }

    /// What the git layer actually does today: one small patch per file, sequentially…
    private func measureCalls(_ label: String, patches: [String]) {
        report(label, bytes: patches.reduce(0) { $0 + $1.utf8.count }) {
            patches.reduce(0) { total, patch in
                total + UnifiedDiff.parse(patch).reduce(0) { $0 + lineCount(of: $1) }
            }
        }
    }

    /// …and the same calls fanned out, the way a review parses one patch per changed file.
    private func measureCallsInParallel(_ label: String, patches: [String]) async {
        await reportAsync(label, bytes: patches.reduce(0) { $0 + $1.utf8.count }) {
            await withTaskGroup(of: Int.self) { group in
                for patch in patches {
                    group.addTask { UnifiedDiff.parse(patch).reduce(0) { $0 + lineCount(of: $1) } }
                }
                return await group.reduce(0, +)
            }
        }
    }

    private func report(_ label: String, bytes: Int, _ body: () -> Int) {
        var lines = 0
        var samples: [Duration] = []
        for _ in 0..<15 {
            samples.append(ContinuousClock().measure { lines = body() })
        }
        print(formatted(label, bytes: bytes, lines: lines, samples: samples))
        #expect(lines > 0)
    }

    private func reportAsync(_ label: String, bytes: Int, _ body: () async -> Int) async {
        var lines = 0
        var samples: [Duration] = []
        for _ in 0..<15 {
            let clock = ContinuousClock()
            let start = clock.now
            lines = await body()
            samples.append(clock.now - start)
        }
        print(formatted(label, bytes: bytes, lines: lines, samples: samples))
        #expect(lines > 0)
    }

    private func formatted(_ label: String, bytes: Int, lines: Int, samples: [Duration]) -> String {
        let median = samples.sorted()[samples.count / 2]
        let milliseconds = Double(median.components.attoseconds) / 1e15
            + Double(median.components.seconds) * 1e3
        let throughput = Double(bytes) / 1_048_576 / (milliseconds / 1e3)
        return String(
            format: "BENCH %@ %7d lines  median %8.3f ms  %7.1f MB/s",
            label,
            lines,
            milliseconds,
            throughput
        )
    }

    private func lineCount(of section: UnifiedDiff.FilePatch) -> Int {
        section.diff.hunks.map { $0.reduce(0) { $0 + $1.lines.count } } ?? 0
    }

    private func generatedPatch(files: Int, hunksPerFile: Int, linesPerHunk: Int) -> String {
        var lines: [String] = []
        for file in 0..<files {
            lines.append("diff --git a/Sources/File\(file).swift b/Sources/File\(file).swift")
            lines.append("index 1234567..89abcde 100644")
            lines.append("--- a/Sources/File\(file).swift")
            lines.append("+++ b/Sources/File\(file).swift")
            var oldLine = 1
            var newLine = 1
            for hunk in 0..<hunksPerFile {
                lines.append("@@ -\(oldLine),\(linesPerHunk) +\(newLine),\(linesPerHunk) @@ func case\(hunk)() {")
                for line in 0..<linesPerHunk {
                    switch line % 4 {
                    case 0: lines.append("     let value\(line) = compute(input: \(line), scale: 2)")
                    case 1: lines.append("-    let legacy\(line) = OldAPI.transform(value\(line))")
                    case 2: lines.append("+    let modern\(line) = NewAPI.transform(value\(line))")
                    default: lines.append(" }")
                    }
                }
                oldLine += linesPerHunk + 10
                newLine += linesPerHunk + 10
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

/// Joins a patch the way git writes one: LF between the lines and one terminating LF.
/// Built line by line rather than as a multiline literal because git writes a lone space
/// for an empty context line, and editors strip trailing whitespace.
private func gitPatch(_ lines: String...) -> String {
    lines.joined(separator: "\n") + "\n"
}

extension FileDiff {
    /// Reads the hunks out of a text diff, or `nil` for a diff that has none to read — a binary
    /// file, a patch the host withheld — so tests can assert on hunks without unwrapping the enum
    /// by hand every time.
    var hunks: [DiffHunk]? {
        switch self {
        case let .text(hunks): hunks
        case .binary, .unavailable: nil
        }
    }
}
