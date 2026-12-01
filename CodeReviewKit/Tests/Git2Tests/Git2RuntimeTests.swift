import Foundation
import Testing

@testable import Git2

/// The library's one-time setup, which is where the review is made independent of the machine it
/// runs on. Everything else in this target reads a repository; this reads what libgit2 would go
/// looking for *beside* one (ADR-007).
@Suite("Git2 runtime")
struct Git2RuntimeTests {
    @Test("Nothing outside the repository is searched for configuration, ignore or attributes")
    func searchPathsArePinned() throws {
        // Touching the library at all is what runs the pin.
        _ = try TemporaryRepository()

        // Empty, not "the machine's directories": `git_sysdir_find_*_file` walks the list it is
        // given, so an empty one answers "absent" for `~/.gitconfig`, `~/.config/git/ignore`,
        // `~/.config/git/attributes` and the system `gitattributes` alike — the four files that
        // would otherwise make two reviewers disagree about the same repository, and that a
        // sandboxed app is denied outright.
        #expect(Git2Runtime.externalSearchPaths == ["", "", ""])
    }

    @Test("A file only a global ignore would have hidden is part of the review")
    func globallyIgnoredFilesAreListed() throws {
        let repository = try TemporaryRepository()
        try repository.write(".gitignore", "build/\n")
        try repository.commitAll("first")
        try repository.write("build/artifact.txt", "noise\n")
        try repository.write(".DS_Store", "noise\n")

        // The accepted cost of the pin: `.DS_Store` is in nearly every global ignore file and in
        // almost no repository's own, so it arrives as the untracked addition it technically is.
        // The repository's own `.gitignore` is untouched — that one is read from the repository.
        #expect(try repository.opened.status().map(\.path) == [".DS_Store"])
    }
}
