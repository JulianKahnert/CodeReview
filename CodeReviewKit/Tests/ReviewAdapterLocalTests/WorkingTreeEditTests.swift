import Foundation
import Models
import Testing
import TestSupport

@testable import ReviewAdapterLocal

/// The write path below the seam. Addressed through `WorkingTreeEdit.apply(_:in:)`, which takes
/// the repository *root* — the seam's own entry point resolves that first, and the last case here
/// pins that resolution against a real repository. No git is needed for the rest: the write
/// touches file content only, never the index, which is why it was never part of an implementation
/// of git at all.
@Suite("Working tree edit", .tags(.editSession))
struct WorkingTreeEditTests {
    @Test("The edit lands in the file, and only in the addressed lines")
    func writesLand() async throws {
        try await withTemporaryDirectory { root in
            let file = root.appending(path: "notes.txt")
            try Data("one\ntwo\nthree\n".utf8).write(to: file)
            let edit = FileEdit(
                path: "notes.txt",
                lines: 2..<3,
                replacement: ["TWO"],
                expecting: ["two"],
                hasTrailingNewline: true
            )

            try await WorkingTreeEdit.apply(edit, in: root)

            #expect(try Data(contentsOf: file) == Data("one\nTWO\nthree\n".utf8))
        }
    }

    @Test("POSIX permissions survive the replace")
    func permissionsSurvive() async throws {
        try await withTemporaryDirectory { root in
            let file = root.appending(path: "run.sh")
            try Data("#!/bin/sh\necho hi\n".utf8).write(to: file)
            let path = file.path(percentEncoded: false)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
            let edit = FileEdit(
                path: "run.sh",
                lines: 2..<3,
                replacement: ["echo bye"],
                expecting: ["echo hi"],
                hasTrailingNewline: true
            )

            try await WorkingTreeEdit.apply(edit, in: root)

            let attributes = try FileManager.default.attributesOfItem(atPath: path)
            #expect(attributes[.posixPermissions] as? Int == 0o755)
            #expect(try Data(contentsOf: file) == Data("#!/bin/sh\necho bye\n".utf8))
        }
    }

    @Test("A symlinked target is refused, and its destination stays untouched")
    func symlinkedTargetIsRefused() async throws {
        try await withTemporaryDirectory { outside in
            try await withTemporaryDirectory { root in
                let destination = outside.appending(path: "secret.txt")
                let original = Data("do not touch\n".utf8)
                try original.write(to: destination)
                try FileManager.default.createSymbolicLink(
                    at: root.appending(path: "link.txt"),
                    withDestinationURL: destination
                )
                let edit = FileEdit(
                    path: "link.txt",
                    lines: 1..<2,
                    replacement: ["touched"],
                    expecting: ["do not touch"],
                    hasTrailingNewline: true
                )

                let error = await #expect(throws: ReviewError.self) {
                    try await WorkingTreeEdit.apply(edit, in: root)
                }

                guard case .writeFailed = try #require(error) else {
                    Issue.record("expected .writeFailed, got \(String(describing: error))")
                    return
                }
                #expect(try Data(contentsOf: destination) == original)
            }
        }
    }

    @Test("A path escaping the repository root is refused")
    func escapingPathIsRefused() async throws {
        try await withTemporaryDirectory { stage in
            let root = stage.appending(path: "repo", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let victim = stage.appending(path: "victim.txt")
            let original = Data("outside\n".utf8)
            try original.write(to: victim)
            let edit = FileEdit(
                path: "../victim.txt",
                lines: 1..<2,
                replacement: ["clobbered"],
                expecting: ["outside"],
                hasTrailingNewline: true
            )

            let error = await #expect(throws: ReviewError.self) {
                try await WorkingTreeEdit.apply(edit, in: root)
            }

            guard case .writeFailed = try #require(error) else {
                Issue.record("expected .writeFailed, got \(String(describing: error))")
                return
            }
            #expect(try Data(contentsOf: victim) == original)
        }
    }

    @Test("A file deleted on disk surfaces .writeFailed, not a crash")
    func deletedFileSurfacesWriteFailed() async throws {
        try await withTemporaryDirectory { root in
            let edit = FileEdit(
                path: "gone.txt",
                lines: 1..<2,
                replacement: ["x"],
                expecting: ["y"],
                hasTrailingNewline: true
            )

            let error = await #expect(throws: ReviewError.self) {
                try await WorkingTreeEdit.apply(edit, in: root)
            }

            guard case .writeFailed = try #require(error) else {
                Issue.record("expected .writeFailed, got \(String(describing: error))")
                return
            }
        }
    }

    @Test("A stale precondition is refused below the seam, and the file is untouched")
    func staleEditIsRefused() async throws {
        try await withTemporaryDirectory { root in
            let file = root.appending(path: "notes.txt")
            let original = Data("one\nCHANGED\nthree\n".utf8)
            try original.write(to: file)
            let edit = FileEdit(
                path: "notes.txt",
                lines: 2..<3,
                replacement: ["edited"],
                expecting: ["two"],
                hasTrailingNewline: true
            )

            await #expect(throws: ReviewError.editConflicted(path: "notes.txt")) {
                try await WorkingTreeEdit.apply(edit, in: root)
            }
            #expect(try Data(contentsOf: file) == original)
        }
    }

    @Test("A review opened on a subdirectory still writes at the repository root")
    func aSubdirectoryReviewWritesAtTheRoot() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit(["Kit/Sources/notes.txt": "one\ntwo\nthree\n"])
            // What `changedFiles` reports for this file, whatever folder was opened: it reads the
            // repository that contains the folder, so its paths are root-relative.
            let edit = FileEdit(
                path: "Kit/Sources/notes.txt",
                lines: 2..<3,
                replacement: ["TWO"],
                expecting: ["two"],
                hasTrailingNewline: true
            )

            // The reviewer opened the sub-package, not the repository.
            let opened = repository.root.appending(path: "Kit", directoryHint: .isDirectory)
            _ = try await ReviewAdapter.libGit2.write(.workingTree(WorkingTreeGrants.grantForTesting(opened)), .text(TextContribution(edit)))

            let file = repository.root.appending(path: "Kit/Sources/notes.txt")
            #expect(try Data(contentsOf: file) == Data("one\nTWO\nthree\n".utf8))
        }
    }

    // MARK: - Reading the whole file (ADR-010)

    @Test("A file with a trailing newline reads as lines, with no trailing empty one")
    func readFileWithTrailingNewline() async throws {
        try await withTemporaryDirectory { root in
            try Data("one\ntwo\nthree\n".utf8).write(to: root.appending(path: "notes.txt"))

            let content = try await WorkingTreeEdit.read("notes.txt", in: root)

            #expect(content.lines == ["one", "two", "three"])
            #expect(content.hasTrailingNewline)
        }
    }

    @Test("A file with no trailing newline reads its last line as content, not as absent")
    func readFileWithoutTrailingNewline() async throws {
        try await withTemporaryDirectory { root in
            try Data("one\ntwo".utf8).write(to: root.appending(path: "notes.txt"))

            let content = try await WorkingTreeEdit.read("notes.txt", in: root)

            #expect(content.lines == ["one", "two"])
            #expect(content.hasTrailingNewline == false)
        }
    }

    @Test("A CRLF file keeps the \\r as content on every line, and round-trips untouched")
    func readCRLFFileKeepsCarriageReturns() async throws {
        try await withTemporaryDirectory { root in
            try Data("one\r\ntwo\r\n".utf8).write(to: root.appending(path: "notes.txt"))

            let content = try await WorkingTreeEdit.read("notes.txt", in: root)

            #expect(content.lines == ["one\r", "two\r"])
            #expect(content.hasTrailingNewline)
        }
    }

    @Test("A symlinked target is refused, exactly as a write would be")
    func readOfSymlinkIsRefused() async throws {
        try await withTemporaryDirectory { outside in
            try await withTemporaryDirectory { root in
                let destination = outside.appending(path: "secret.txt")
                try Data("do not touch\n".utf8).write(to: destination)
                try FileManager.default.createSymbolicLink(
                    at: root.appending(path: "link.txt"),
                    withDestinationURL: destination
                )

                let error = await #expect(throws: ReviewError.self) {
                    try await WorkingTreeEdit.read("link.txt", in: root)
                }
                guard case .editRefused = try #require(error) else {
                    Issue.record("expected .editRefused, got \(String(describing: error))")
                    return
                }
            }
        }
    }

    @Test("A path resolving outside the repository is refused")
    func readOfEscapingPathIsRefused() async throws {
        try await withTemporaryDirectory { stage in
            let root = stage.appending(path: "repo", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try Data("outside\n".utf8).write(to: stage.appending(path: "victim.txt"))

            let error = await #expect(throws: ReviewError.self) {
                try await WorkingTreeEdit.read("../victim.txt", in: root)
            }
            guard case .editRefused = try #require(error) else {
                Issue.record("expected .editRefused, got \(String(describing: error))")
                return
            }
        }
    }

    @Test("A missing file is refused, not a crash")
    func readOfMissingFileIsRefused() async throws {
        try await withTemporaryDirectory { root in
            let error = await #expect(throws: ReviewError.self) {
                try await WorkingTreeEdit.read("gone.txt", in: root)
            }
            guard case .editRefused = try #require(error) else {
                Issue.record("expected .editRefused, got \(String(describing: error))")
                return
            }
        }
    }

    private func withTemporaryDirectory(_ body: (URL) async throws -> Void) async throws {
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "CodeReview-edit-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try await body(directory)
    }
}
