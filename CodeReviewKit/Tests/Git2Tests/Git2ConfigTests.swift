import Foundation
import Testing

@testable import Git2

/// Reading `user.name`/`user.email` from one gitconfig file in isolation, matching what `git
/// config --file` itself reports for it — the fixture is built by the tool whose answer this
/// has to reproduce.
@Suite("Git2 config")
struct Git2ConfigTests {
    @Test("An identity round-trips exactly as git config --file reports it")
    func readsIdentityMatchingGit() throws {
        let file = try Self.makeConfigFile()
        defer { try? FileManager.default.removeItem(at: file) }
        try Self.git(["config", "--file", file.path(percentEncoded: false), "user.name", "Ada Lovelace"])
        try Self.git(["config", "--file", file.path(percentEncoded: false), "user.email", "ada@example.com"])

        let identity = try #require(try Git2Config.identity(fromFileAt: file))

        #expect(identity.name == "Ada Lovelace")
        #expect(identity.email == "ada@example.com")
    }

    @Test("A file missing either key answers nil rather than a half-built identity")
    func missingKeyAnswersNil() throws {
        let file = try Self.makeConfigFile()
        defer { try? FileManager.default.removeItem(at: file) }
        try Self.git(["config", "--file", file.path(percentEncoded: false), "user.name", "Ada Lovelace"])

        #expect(try Git2Config.identity(fromFileAt: file) == nil)
    }

    @Test("A file that does not exist yet answers nil, the same as one present but empty")
    func aMissingFileAnswersNil() throws {
        let file = URL.temporaryDirectory.appending(path: "Git2Tests-gone-\(UUID().uuidString).gitconfig")
        #expect(try Git2Config.identity(fromFileAt: file) == nil)
    }

    @Test("A repository's own local identity matches git config --local, and only that layer")
    func repositoryLocalIdentityMatchesGit() throws {
        let repository = try TemporaryRepository()
        try TemporaryRepository.git(["config", "user.name", "Ada Lovelace"], in: repository.url)
        try TemporaryRepository.git(["config", "user.email", "ada@example.com"], in: repository.url)

        let identity = try #require(try repository.opened.localIdentity())

        let name = try TemporaryRepository.git(["config", "--local", "user.name"], in: repository.url)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let email = try TemporaryRepository.git(["config", "--local", "user.email"], in: repository.url)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(identity.name == name)
        #expect(identity.email == email)
    }

    @Test("A repository with no local identity of its own answers nil, not the machine's")
    func repositoryWithNoLocalIdentityAnswersNil() throws {
        let repository = try TemporaryRepository()
        try TemporaryRepository.git(["config", "--unset", "user.name"], in: repository.url)
        try TemporaryRepository.git(["config", "--unset", "user.email"], in: repository.url)

        #expect(try repository.opened.localIdentity() == nil)
    }

    private static func makeConfigFile() throws -> URL {
        let file = URL.temporaryDirectory.appending(path: "Git2Tests-config-\(UUID().uuidString).gitconfig")
        try Data().write(to: file)
        return file
    }

    @discardableResult
    private static func git(_ arguments: [String]) throws -> String {
        try TemporaryRepository.git(arguments, in: URL.temporaryDirectory)
    }
}
