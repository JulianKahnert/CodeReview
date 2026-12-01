import Foundation
import Testing

@testable import Models

/// The splice is the only code that turns display text back into file bytes, so every
/// case here is one the diff's lenient decode cannot express or would get wrong.
@Suite("File edit splice")
struct FileEditTests {
    @Test("The splice replaces exactly the addressed lines and nothing around them")
    func replacesExactlyTheRange() throws {
        let edit = FileEdit(
            path: "a.txt",
            lines: 2..<4,
            replacement: ["TWO", "THREE"],
            expecting: ["two", "three"],
            hasTrailingNewline: true
        )

        let edited = try edit.applying(to: Data("one\ntwo\nthree\nfour\nfive\n".utf8))

        #expect(edited == Data("one\nTWO\nTHREE\nfour\nfive\n".utf8))
    }

    @Test("The range is 1-based: lines 1..<2 is exactly the first line")
    func theRangeIsOneBased() throws {
        // The fixture pins the off-by-one: a 0-based reading would hit "second".
        let edit = FileEdit(
            path: "a.txt",
            lines: 1..<2,
            replacement: ["FIRST"],
            expecting: ["first"],
            hasTrailingNewline: true
        )

        let edited = try edit.applying(to: Data("first\nsecond\nthird\n".utf8))

        #expect(edited == Data("FIRST\nsecond\nthird\n".utf8))
    }

    @Test("A byte-precondition mismatch is a conflict, and nothing is spliced")
    func staleBytesConflict() {
        let edit = FileEdit(
            path: "a.txt",
            lines: 2..<3,
            replacement: ["edited"],
            expecting: ["two"],
            hasTrailingNewline: true
        )

        #expect(throws: ReviewError.editConflicted(path: "a.txt")) {
            try edit.applying(to: Data("one\nTWO\nthree\n".utf8))
        }
    }

    @Test("A range beyond the file is a conflict, not a crash")
    func rangeBeyondTheFileConflicts() {
        let edit = FileEdit(
            path: "a.txt",
            lines: 5..<6,
            replacement: ["x"],
            expecting: ["five"],
            hasTrailingNewline: true
        )

        #expect(throws: ReviewError.editConflicted(path: "a.txt")) {
            try edit.applying(to: Data("one\ntwo\n".utf8))
        }
    }

    @Test("Bytes that differ but decode to the expected text are unrepresentable, not stale")
    func encodingArtifactIsUnrepresentable() {
        // 0xE9 is latin-1 "é": the lenient decode the diff displays is U+FFFD, which
        // round-trips to different bytes — nobody edited anything.
        var data = Data("one\n".utf8)
        data.append(contentsOf: [0xE9])
        data.append(contentsOf: Data("\nthree\n".utf8))
        let edit = FileEdit(
            path: "a.txt",
            lines: 2..<3,
            replacement: ["edited"],
            expecting: ["\u{FFFD}"],
            hasTrailingNewline: true
        )

        #expect(throws: ReviewError.editUnrepresentable(path: "a.txt")) {
            try edit.applying(to: data)
        }
    }

    @Test("A file without a trailing newline keeps not having one")
    func missingTrailingNewlineSurvives() throws {
        let edit = FileEdit(
            path: "a.txt",
            lines: 2..<3,
            replacement: ["B"],
            expecting: ["b"],
            hasTrailingNewline: false
        )

        let edited = try edit.applying(to: Data("a\nb".utf8))

        #expect(edited == Data("a\nB".utf8))
    }

    @Test("A file with a trailing newline keeps it")
    func trailingNewlineSurvives() throws {
        let edit = FileEdit(
            path: "a.txt",
            lines: 2..<3,
            replacement: ["B"],
            expecting: ["b"],
            hasTrailingNewline: true
        )

        let edited = try edit.applying(to: Data("a\nb\n".utf8))

        #expect(edited == Data("a\nB\n".utf8))
    }

    @Test("A trailing-newline state the edit did not expect is a conflict")
    func trailingNewlineMismatchConflicts() {
        // The final newline is content at EOF: gaining or losing it is an external
        // change the precondition has to catch like any other.
        let edit = FileEdit(
            path: "a.txt",
            lines: 2..<3,
            replacement: ["B"],
            expecting: ["b"],
            hasTrailingNewline: true
        )

        #expect(throws: ReviewError.editConflicted(path: "a.txt")) {
            try edit.applying(to: Data("a\nb".utf8))
        }
    }

    @Test("Insertion at EOF appends after the last line")
    func insertionAtEOF() throws {
        let edit = FileEdit(
            path: "a.txt",
            lines: 3..<3,
            replacement: ["c"],
            expecting: [],
            hasTrailingNewline: true
        )

        let edited = try edit.applying(to: Data("a\nb\n".utf8))

        #expect(edited == Data("a\nb\nc\n".utf8))
    }

    @Test("Insertion at the EOF of an unterminated file adopts the edit's newline state")
    func insertionAtUnterminatedEOF() throws {
        // An empty region expects no lines, so the file's newline state is not part of the
        // precondition; appending after an unterminated line necessarily terminates it.
        let edit = FileEdit(
            path: "a.txt",
            lines: 3..<3,
            replacement: ["c"],
            expecting: [],
            hasTrailingNewline: false
        )

        let edited = try edit.applying(to: Data("a\nb".utf8))

        #expect(edited == Data("a\nb\nc".utf8))
    }

    @Test("Insertion at an unterminated EOF can also newline-terminate the file")
    func insertionAtUnterminatedEOFWithTerminator() throws {
        let edit = FileEdit(
            path: "a.txt",
            lines: 3..<3,
            replacement: ["c"],
            expecting: [],
            hasTrailingNewline: true
        )

        let edited = try edit.applying(to: Data("a\nb".utf8))

        #expect(edited == Data("a\nb\nc\n".utf8))
    }

    @Test("An empty replacement deletes the lines, terminators included")
    func emptyReplacementDeletes() throws {
        let edit = FileEdit(
            path: "a.txt",
            lines: 2..<3,
            replacement: [],
            expecting: ["two"],
            hasTrailingNewline: true
        )

        let edited = try edit.applying(to: Data("one\ntwo\nthree\n".utf8))

        #expect(edited == Data("one\nthree\n".utf8))
    }

    @Test("Deleting the tail leaves the surviving last line terminated")
    func deletingTheTail() throws {
        let edit = FileEdit(
            path: "a.txt",
            lines: 2..<4,
            replacement: [],
            expecting: ["two", "three"],
            hasTrailingNewline: true
        )

        let edited = try edit.applying(to: Data("one\ntwo\nthree\n".utf8))

        #expect(edited == Data("one\n".utf8))
    }

    @Test("An insertion at line 1 replaces nothing and verifies nothing", .tags(.wholeFileNote))
    func insertionAtTheTopOfAFile() throws {
        // The whole-file session's own edit (ADR-010): an empty precondition, so it cannot conflict.
        let edit = FileEdit(
            path: "a.txt",
            lines: 1..<1,
            replacement: ["// TODO(review): split this"],
            expecting: [],
            hasTrailingNewline: true
        )

        let edited = try edit.applying(to: Data("one\ntwo\n".utf8))

        #expect(edited == Data("// TODO(review): split this\none\ntwo\n".utf8))
    }

    @Test("An empty file accepts an insertion at line 1", arguments: [true, false])
    func emptyFile(hasTrailingNewline: Bool) throws {
        let edit = FileEdit(
            path: "a.txt",
            lines: 1..<1,
            replacement: ["hello"],
            expecting: [],
            hasTrailingNewline: hasTrailingNewline
        )

        let edited = try edit.applying(to: Data())

        #expect(edited == Data(hasTrailingNewline ? "hello\n".utf8 : "hello".utf8))
    }

    @Test("CRLF lines survive byte-identical, and the carriage return is content")
    func crlfSurvives() throws {
        // The splice splits on 0x0A only, so `\r` belongs to the line and must be part
        // of both the precondition and the replacement.
        let edit = FileEdit(
            path: "a.txt",
            lines: 1..<2,
            replacement: ["A\r"],
            expecting: ["a\r"],
            hasTrailingNewline: true
        )

        let edited = try edit.applying(to: Data("a\r\nb\r\n".utf8))

        #expect(edited == Data("A\r\nb\r\n".utf8))
    }

    @Test("An untouched buffer splices back byte-identical")
    func identityRoundTrip() throws {
        let data = Data("one\ntwo\nthree".utf8)
        let edit = FileEdit(
            path: "a.txt",
            lines: 1..<4,
            replacement: ["one", "two", "three"],
            expecting: ["one", "two", "three"],
            hasTrailingNewline: false
        )

        #expect(try edit.applying(to: data) == data)
    }
}
