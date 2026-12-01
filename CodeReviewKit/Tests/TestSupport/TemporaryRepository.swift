import Foundation

/// A throwaway repository on disk, removed when the test body returns — scripted through the
/// real `git` binary, shared by every test target that needs one.
public struct TemporaryRepository: Sendable {
    public let root: URL

    public init(root: URL) {
        self.root = root
    }

    public func git(_ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["-C", root.path(percentEncoded: false)] + arguments
        process.environment = Self.environment
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw FixtureError.gitFailed(arguments: arguments, status: process.terminationStatus)
        }
    }

    /// The output-returning shape, for a case that reads back what it just committed — `git(_:)`
    /// discards stdout, and `conclude` moves `HEAD` on disk, so a case that reads it back
    /// afterward needs a root argument rather than an instance already pointed the old direction.
    @discardableResult
    public static func git(_ arguments: [String], in root: URL) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["-C", root.path(percentEncoded: false)] + arguments
        process.environment = environment
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw FixtureError.gitFailed(arguments: arguments, status: process.terminationStatus)
        }
        return String(bytes: data, encoding: .utf8) ?? ""
    }

    /// Every repository a fixture makes — a submodule's clone included, which no `git config` on
    /// the parent reaches — commits as the same author, even on a runner with no identity at all.
    /// The `GIT_CONFIG_*` pairs outrank any config file, so the host's signing or default branch
    /// cannot leak in either.
    static let environment: [String: String] = ProcessInfo.processInfo.environment.merging([
        "GIT_AUTHOR_NAME": "CodeReview Tests",
        "GIT_AUTHOR_EMAIL": "tests@example.com",
        "GIT_COMMITTER_NAME": "CodeReview Tests",
        "GIT_COMMITTER_EMAIL": "tests@example.com",
        "GIT_CONFIG_COUNT": "3",
        "GIT_CONFIG_KEY_0": "commit.gpgsign",
        "GIT_CONFIG_VALUE_0": "false",
        "GIT_CONFIG_KEY_1": "tag.gpgsign",
        "GIT_CONFIG_VALUE_1": "false",
        "GIT_CONFIG_KEY_2": "init.defaultBranch",
        "GIT_CONFIG_VALUE_2": "main"
    ]) { _, fixed in fixed }

    public func write(_ contents: String, to path: String) throws {
        let file = root.appending(path: path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try contents.write(to: file, atomically: true, encoding: .utf8)
    }

    /// Writes the files and commits them, so the working tree starts clean.
    public func commit(_ files: [String: String]) throws {
        for (path, contents) in files {
            try write(contents, to: path)
        }
        try git(["add", "--all"])
        try git(["commit", "--message", "fixture"])
    }

    public enum FixtureError: Error {
        case gitFailed(arguments: [String], status: Int32)
    }
}

public func withTemporaryRepository(_ body: (TemporaryRepository) async throws -> Void) async throws {
    let root = URL.temporaryDirectory.appending(path: "CodeReviewTests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }

    let repository = TemporaryRepository(root: root)
    try repository.git(["-c", "init.templateDir=", "init", "--initial-branch", "main"])
    // Pinned locally so the fixture never depends on — or is broken by — the machine's
    // own git configuration. `core.excludesFile` matters as much as the identity:
    // several tests assert that untracked files DO appear, and a developer whose global
    // ignore list holds `*.bin` or `*.txt` would see them fail against correct code.
    try repository.git(["config", "user.name", "CodeReview Tests"])
    try repository.git(["config", "user.email", "tests@example.com"])
    try repository.git(["config", "commit.gpgsign", "false"])
    try repository.git(["config", "core.excludesFile", "/dev/null"])
    try await body(repository)
}
