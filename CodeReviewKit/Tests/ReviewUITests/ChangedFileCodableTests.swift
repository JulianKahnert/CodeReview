import Foundation
import Models
import Testing
import TestSupport

@testable import ReviewUI

/// Pins the JSON `ChangedFile.report(of:)` produces. That output is compared by eye and by `diff`,
/// which makes the encoding an interface — a silent shape change would break every stored
/// comparison baseline. It carries the file's `isViewed`, because whole-entry equality is a fact
/// of its own (ADR-009), and the hunk's two stored mark facts: which lines the index holds and
/// whether residue poisons the family. The run and hunk verdicts are deliberately *not* here —
/// they are derived, and the output prints what is stored (ADR-009).
@Suite("Changed file JSON")
struct ChangedFileCodableTests {
    @Test("A rename with hunks encodes readably, and decodes back to the same value")
    func renameRoundTrip() throws {
        let file = ChangedFile(
            path: "docs/meeting.md",
            change: .renamed(from: "notes/meeting.md"),
            diff: .text([
                DiffHunk(
                    id: 0,
                    oldStart: 1,
                    oldCount: 1,
                    newStart: 1,
                    newCount: 1,
                    heading: "",
                    lines: [.addition(0, new: 1, "hello")],
                    viewedLines: []
                )
            ])
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        // swiftlint:disable:next optional_data_string_conversion
        let json = String(decoding: try encoder.encode(file), as: UTF8.self)

        #expect(json == """
        {
          "change" : {
            "renamed" : {
              "from" : "notes/meeting.md"
            }
          },
          "diff" : {
            "hunks" : [
              {
                "hasIndexResidue" : false,
                "heading" : "",
                "id" : 0,
                "isIndexResidue" : false,
                "lines" : [
                  {
                    "id" : 0,
                    "kind" : "addition",
                    "newNumber" : 1,
                    "text" : "hello"
                  }
                ],
                "newCount" : 1,
                "newStart" : 1,
                "oldCount" : 1,
                "oldStart" : 1,
                "viewedLines" : [

                ]
              }
            ]
          },
          "isViewed" : false,
          "path" : "docs/meeting.md"
        }
        """)

        let decoded = try JSONDecoder().decode(ChangedFile.self, from: Data(json.utf8))
        #expect(decoded == file)
    }

    @Test("Simple changes and binary diffs encode as plain strings")
    func simpleCasesRoundTrip() throws {
        let file = ChangedFile(path: "icon.png", change: .modified, diff: .binary)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        // swiftlint:disable:next optional_data_string_conversion
        let json = String(decoding: try encoder.encode(file), as: UTF8.self)

        #expect(json == #"{"change":"modified","diff":"binary","isViewed":false,"path":"icon.png"}"#)

        let decoded = try JSONDecoder().decode(ChangedFile.self, from: Data(json.utf8))
        #expect(decoded == file)
    }

    @Test("A withheld patch encodes as its own plain string, distinct from a binary one")
    func withheldPatchRoundTrips() throws {
        let file = ChangedFile(path: "Sources/Huge.swift", change: .modified, diff: .unavailable)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        // swiftlint:disable:next optional_data_string_conversion
        let json = String(decoding: try encoder.encode(file), as: UTF8.self)

        #expect(
            json == #"{"change":"modified","diff":"unavailable","isViewed":false,"path":"Sources/Huge.swift"}"#
        )

        let decoded = try JSONDecoder().decode(ChangedFile.self, from: Data(json.utf8))
        #expect(decoded == file)
        // Hunkless like a binary, which is what puts marking on the whole-file path.
        #expect(decoded.hunks.isEmpty)
    }
}
