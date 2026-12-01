import Models
import Testing

@testable import ReviewAdapterGitHub

/// The read order, and only the read order: the Keychain half is the platform's, and a test that
/// wrote to it would leave an item behind on whoever's machine ran it. Both lookups arrive as
/// closures for exactly that reason.
@Suite("GitHub token store")
struct GitHubTokenStoreTests {
    @Test(
        "The app's own variable wins over the shared one, and both win over the Keychain",
        .tags(.gitHubToken)
    )
    func environmentBeatsTheKeychain() {
        let environment = [
            "CODEREVIEW_GITHUB_TOKEN": "mine",
            "GITHUB_TOKEN": "everyone's"
        ]

        #expect(
            GitHubTokenStore.token(environment: { environment[$0] }, keychain: { "saved" }) == "mine"
        )
        // `GITHUB_TOKEN` is shared with every other tool in the shell, so this app has to be
        // steerable on its own.
        #expect(
            GitHubTokenStore.token(environment: { ["GITHUB_TOKEN": "everyone's"][$0] }, keychain: { "saved" })
                == "everyone's"
        )
    }

    @Test("With nothing in the environment the Keychain answers")
    func fallsBackToTheKeychain() {
        #expect(GitHubTokenStore.token(environment: { _ in nil }, keychain: { "saved" }) == "saved")
        // Nothing anywhere is a state, not a failure: the seam turns it into `.unauthorized` and
        // the app into the prompt.
        #expect(GitHubTokenStore.token(environment: { _ in nil }, keychain: { nil }) == nil)
    }

    @Test("A variable that holds nothing but whitespace is not a token")
    func blankValuesAreSkipped() {
        // `export GITHUB_TOKEN=$(cat token)` brings a trailing newline with it, and a credential
        // sent with one is refused by the host.
        #expect(
            GitHubTokenStore.token(environment: { ["CODEREVIEW_GITHUB_TOKEN": "ghp_x\n"][$0] }, keychain: { nil })
                == "ghp_x"
        )
        #expect(
            GitHubTokenStore.token(environment: { ["CODEREVIEW_GITHUB_TOKEN": "  "][$0] }, keychain: { "saved" })
                == "saved"
        )
    }

    @Test("A Keychain that refuses is reported, not swallowed")
    func aRefusingKeychainThrows() {
        let refusal = ReviewError.commandFailed(command: "keychain read", status: -25300, message: "")

        #expect(throws: refusal) {
            try GitHubTokenStore.token(environment: { _ in nil }, keychain: { throw refusal })
        }
    }
}
