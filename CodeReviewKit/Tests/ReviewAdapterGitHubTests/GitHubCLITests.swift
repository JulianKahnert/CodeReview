import ConcurrencyExtras
import Foundation
import Models
import Testing

@testable import ReviewAdapterGitHub

/// Where `gh` is looked for and what it is asked. Every run arrives as a scripted closure: no test
/// here may reach a real `gh`, and none of them needs a credential.
@Suite("GitHub CLI", .tags(.ghTokenHandover))
struct GitHubCLITests {
    @Test("The known locations are tried before $PATH")
    func knownLocationsWinOverPath() {
        // A GUI app inherits `launchd`'s minimal environment, so `$PATH` alone would miss a
        // Homebrew `gh` on exactly the machines that have one.
        let found = GitHubCLI.location(
            isExecutable: { ["/opt/homebrew/bin/gh", "/usr/local/bin/gh", "/Users/octo/bin/gh"].contains($0) },
            path: "/Users/octo/bin:/usr/bin"
        )

        #expect(found?.path(percentEncoded: false) == "/opt/homebrew/bin/gh")
    }

    @Test("$PATH is still read, for an install that is somewhere else entirely")
    func pathIsSearchedLast() {
        let found = GitHubCLI.location(
            isExecutable: { $0 == "/Users/octo/.local/bin/gh" },
            path: "/nowhere:/Users/octo/.local/bin"
        )

        #expect(found?.path(percentEncoded: false) == "/Users/octo/.local/bin/gh")
    }

    @Test("No gh anywhere is no gh")
    func nothingInstalled() {
        #expect(GitHubCLI.location(isExecutable: { _ in false }, path: "/usr/bin") == nil)
        #expect(GitHubCLI.location(isExecutable: { _ in false }, path: nil) == nil)
    }

    @Test("A usable gh is one that runs, not one that merely exists")
    func theProbeRunsIt() async {
        let ran = LockIsolated<[[String]]>([])
        let usable = await GitHubCLI.isUsable(
            running: { _, arguments in
                ran.withValue { $0.append(arguments) }
                return GitHubCLI.Output(status: 0, standardOutput: "gh version 2.62.0\n")
            },
            locating: { URL(filePath: "/opt/homebrew/bin/gh") }
        )

        #expect(usable)
        #expect(ran.value == [["--version"]])
    }

    @Test("A gh that cannot run is not offered")
    func theProbeRefusesABrokenInstall() async {
        // A binary for the other architecture, or a symlink into a cellar that was upgraded away.
        let broken = await GitHubCLI.isUsable(
            running: { _, _ in GitHubCLI.Output(status: 72) },
            locating: { URL(filePath: "/opt/homebrew/bin/gh") }
        )
        #expect(broken == false)

        let refused = await GitHubCLI.isUsable(
            running: { _, _ in throw ReviewError.commandFailed(command: "gh", status: -1, message: "no") },
            locating: { URL(filePath: "/opt/homebrew/bin/gh") }
        )
        #expect(refused == false)

        let missing = await GitHubCLI.isUsable(
            running: { _, _ in GitHubCLI.Output(status: 0) },
            locating: { nil }
        )
        #expect(missing == false)
    }

    @Test("The token is what gh printed, trimmed")
    func readsTheToken() async throws {
        let token = try await GitHubCLI.token(
            running: { _, arguments in
                #expect(arguments == ["auth", "token"])
                // Trailing newline and all, as a command's output arrives.
                return GitHubCLI.Output(status: 0, standardOutput: "gho_scripted\n")
            },
            locating: { URL(filePath: "/opt/homebrew/bin/gh") }
        )

        #expect(token == "gho_scripted")
    }

    @Test("A gh that is logged out throws its own sentence")
    func reportsWhatGhSaid() async {
        let expected = ReviewError.commandFailed(
            command: "gh auth token",
            status: 1,
            message: "You are not logged into any GitHub hosts. Run gh auth login to authenticate."
        )

        await #expect(throws: expected) {
            try await GitHubCLI.token(
                running: { _, _ in
                    GitHubCLI.Output(
                        status: 1,
                        standardError: "You are not logged into any GitHub hosts. Run gh auth login to authenticate.\n"
                    )
                },
                locating: { URL(filePath: "/opt/homebrew/bin/gh") }
            )
        }
    }

    @Test("A gh that prints nothing is a failure, not an empty credential")
    func refusesAnEmptyToken() async {
        let expected = ReviewError.commandFailed(command: "gh auth token", status: 0, message: "It printed no token.")
        await #expect(throws: expected) {
            try await GitHubCLI.token(
                running: { _, _ in GitHubCLI.Output(status: 0, standardOutput: "  \n") },
                locating: { URL(filePath: "/opt/homebrew/bin/gh") }
            )
        }
    }

    @Test("No gh at all is refused before anything is run")
    func refusesWithoutAnInstall() async {
        let expected = ReviewError.commandFailed(command: "gh auth token", status: -1, message: "The GitHub CLI is not installed.")
        await #expect(throws: expected) {
            try await GitHubCLI.token(
                running: { _, _ in
                    Issue.record("Nothing may be run when there is no gh to run")
                    return GitHubCLI.Output(status: 0)
                },
                locating: { nil }
            )
        }
    }
}
