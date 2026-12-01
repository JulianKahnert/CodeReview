import Foundation

@testable import Git2

/// A real repository in a temporary folder, built with the `git` binary and read back with
/// libgit2 — which is the point: the fixture is made by the tool whose answers the wrapper has to
/// reproduce, so a test cannot pass by agreeing with itself.
final class TemporaryRepository {
    let url: URL
    /// Implicitly unwrapped so `deinit` can release the handle before the folder it points at
    /// goes: it is set for the whole of a test's life and cleared nowhere else.
    private(set) var opened: Git2Repository!

    init() throws {
        url = try Self.makeEmptyFolder()
        // Nothing of the machine's git comes in: a template directory would install hooks, and a
        // global `commit.gpgsign` would make `commitAll` ask for a key that is not there — either
        // one fails the whole suite for a reason that has nothing to do with what it tests.
        try Self.git(["-c", "init.templateDir=", "init", "--initial-branch=main"], in: url)
        // Commits need an author, and a test must not depend on whoever runs it having one.
        try Self.git(["config", "user.name", "Test"], in: url)
        try Self.git(["config", "user.email", "test@example.com"], in: url)
        try Self.git(["config", "commit.gpgsign", "false"], in: url)
        opened = try Git2Repository.open(at: url)
    }

    deinit {
        opened = nil
        try? FileManager.default.removeItem(at: url)
    }

    func write(_ path: String, _ contents: String) throws {
        let file = url.appending(path: path)
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try contents.write(to: file, atomically: true, encoding: .utf8)
    }

    /// Stages everything and commits it, answering with the new commit's full object id.
    @discardableResult
    func commitAll(_ message: String) throws -> String {
        try Self.git(["add", "-A"], in: url)
        try Self.git(["commit", "-m", message], in: url)
        return try Self.git(["rev-parse", "HEAD"], in: url)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func makeEmptyFolder() throws -> URL {
        let folder = URL(filePath: NSTemporaryDirectory(), directoryHint: .isDirectory)
            .appending(path: "Git2Tests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    @discardableResult
    static func git(_ arguments: [String], in directory: URL) throws -> String {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/git")
        process.arguments = arguments
        process.currentDirectoryURL = directory
        let output = Pipe()
        process.standardOutput = output
        process.standardError = Pipe()
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw FixtureError.gitFailed(arguments.joined(separator: " "), process.terminationStatus)
        }
        return String(bytes: data, encoding: .utf8) ?? ""
    }

    enum FixtureError: Error {
        case gitFailed(String, Int32)
    }
}
