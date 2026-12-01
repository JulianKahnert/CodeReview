import Foundation
import Testing

@testable import Models

/// The one place a URL becomes a review. Everything above the seam addresses a pull request by the
/// URL of its page, so what this accepts and refuses is what the app can and cannot open.
@Suite("Pull request locator")
struct PullRequestLocatorTests {
    @Test("A pull request URL yields its owner, repository and number", .tags(.pullRequestReview))
    func parsesAPullRequestURL() throws {
        let locator = try #require(PullRequestLocator(url: url("https://github.com/JulianKahnert/CodeReview/pull/40")))

        #expect(locator.owner == "JulianKahnert")
        #expect(locator.repository == "CodeReview")
        #expect(locator.number == 40)
        #expect(locator.apiBase.absoluteString == "https://api.github.com/repos/JulianKahnert/CodeReview")
    }

    @Test("The tabs GitHub's own links carry address the same review")
    func acceptsTheTabsOfTheSameReview() throws {
        let files = try #require(PullRequestLocator(url: url("https://github.com/o/r/pull/7/files")))
        let plain = try #require(PullRequestLocator(url: url("https://github.com/o/r/pull/7")))

        // The URL a reviewer copies is usually a tab of the pull request, not its root.
        #expect(files == plain)
        #expect(files.webURL == url("https://github.com/o/r/pull/7"))
    }

    @Test("www is the same host, and the number's spelling is not part of the identity")
    func normalisesHostAndNumber() throws {
        #expect(PullRequestLocator(url: url("https://www.github.com/o/r/pull/7"))?.number == 7)
        #expect(PullRequestLocator(url: url("https://GitHub.com/o/r/pull/7"))?.owner == "o")
        #expect(
            PullRequestLocator(url: url("https://github.com/o/r/pull/007"))?.webURL
                == url("https://github.com/o/r/pull/7")
        )
    }

    @Test(
        "Anything that is not a github.com pull request is refused",
        arguments: [
            // Another host: an enterprise install has its own API base and its own credential, and
            // guessing either would send a token somewhere it does not belong.
            "https://github.example.com/o/r/pull/7",
            "https://gitlab.com/o/r/pull/7",
            // A github.com URL that addresses something else.
            "https://github.com/o/r",
            "https://github.com/o/r/issues/7",
            "https://github.com/o/r/pull",
            "https://github.com/o/r/pull/none",
            "https://github.com/o/r/pull/0",
            "https://github.com/o/r/pull/-1",
            // A working tree is the other implementation's, and it must not parse as this one.
            "file:///Users/someone/Code/CodeReview"
        ]
    )
    func refusesEverythingElse(_ candidate: String) {
        #expect(PullRequestLocator(url: url(candidate)) == nil)
    }

    // MARK: - The file GitHub's Files-changed tab anchors (issue #78)

    @Test("The anchor is the SHA-256 of the repository-relative path, GitHub's own scheme")
    func anchorsAtTheFilesHash() throws {
        let locator = try #require(PullRequestLocator(owner: "o", repository: "r", number: 7))

        // Pinned as a literal hex string — pasted from `sha256sum`, not computed by the
        // implementation under test — so this holds GitHub's measured scheme rather than
        // restating `fileURL(for:)`'s own arithmetic back at itself.
        #expect(
            locator.fileURL(for: "README.md")
                == url("https://github.com/o/r/pull/7/files#diff-b335630551682c19a781afebcf4d07bf978fb1f8ac04c6bf87428ed5106870f5")
        )
        #expect(
            locator.fileURL(for: "docs/user-stories.md")
                == url("https://github.com/o/r/pull/7/files#diff-917ec1d14d90648291a3238ef36a488347a6c8257d483fc2a1f8631da54c5e45")
        )
    }

    @Test("The parts a terminal hands over make the same locator as the URL does")
    func buildsFromParts() throws {
        let fromParts = try #require(PullRequestLocator(owner: "o", repository: "r", number: 7))

        #expect(fromParts == PullRequestLocator(url: url("https://github.com/o/r/pull/7")))
        // A blank or path-shaped part would silently address another repository.
        #expect(PullRequestLocator(owner: "", repository: "r", number: 7) == nil)
        #expect(PullRequestLocator(owner: "o", repository: "", number: 7) == nil)
        #expect(PullRequestLocator(owner: "o/other", repository: "r", number: 7) == nil)
        #expect(PullRequestLocator(owner: "o", repository: "r", number: 0) == nil)
    }

    // MARK: - The shorthand the ⇧⌘O dialog takes

    @Test("owner/name#123 addresses the same review its URL does")
    func parsesTheShorthand() throws {
        let shorthand = try #require(PullRequestLocator(shorthand: "JulianKahnert/CodeReview#40"))

        #expect(shorthand == PullRequestLocator(url: url("https://github.com/JulianKahnert/CodeReview/pull/40")))
        // Pasted out of a chat message, trailing newline and all.
        #expect(PullRequestLocator(shorthand: "  o/r#7\n") == PullRequestLocator(owner: "o", repository: "r", number: 7))
        // The rest of what GitHub lets an owner and a repository be spelled with.
        #expect(PullRequestLocator(shorthand: "my-org/some_repo.js#7")?.repository == "some_repo.js")
    }

    @Test(
        "One shorthand and no guessing",
        arguments: [
            // The forms deliberately not taken: each would need a rule about what the missing
            // part defaults to, and a dialog that guesses can open the wrong review.
            "o/r 7",
            "7",
            "o/r",
            "o#7",
            "o/r/x#7",
            "/r#7",
            "o/#7",
            "o/r#",
            "o/r#seven",
            // `Int` would take both of these; a pull request number is ASCII digits.
            "o/r#+7",
            "o/r#٧",
            "o/r#7#8",
            // Since macOS 14 `URL(string:)` percent-encodes a space rather than refusing it, so
            // without a charset the prose a shorthand was quoted in would parse — and open a
            // review that could only 404.
            "Fix in owner/repo#123",
            "owner/re po#123",
            "own er/repo#123",
            // GitHub's charset is ASCII: a name that looks the same and is not addresses nothing.
            "öwner/repo#123",
            "owner/repö#123",
            ""
        ]
    )
    func refusesEveryOtherShorthand(_ candidate: String) {
        #expect(PullRequestLocator(shorthand: candidate) == nil)
    }
}

/// Every literal above is a valid URL, so the fallback is unreachable — it is there because a
/// force unwrap is not, and it deliberately lands on something no case can match.
private func url(_ string: String) -> URL {
    URL(string: string) ?? URL(filePath: "/not-a-url")
}
