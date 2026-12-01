import CryptoKit
import Foundation

/// The owner, repository and number behind a pull request — parsed out of the one thing a
/// reviewer has to hand, its web URL.
///
/// This is what a pull request's own case of `ReviewRef` carries: the URL its page has *is* the
/// identity, so `.pullRequest(_:)` names the shape rather than something above the seam sniffing
/// a URL to tell it apart from a working tree (ADR-005).
public struct PullRequestLocator: Equatable, Hashable, Sendable, Codable {
    /// Only `github.com` in v1. An enterprise host has an API base and a credential of its own,
    /// and guessing either would send a token somewhere it does not belong.
    public static let host = "github.com"
    public static let apiHost = "api.github.com"

    public let owner: String
    public let repository: String
    public let number: Int
    /// The canonical URL of the pull request, which is also how the review above the seam is
    /// addressed. Kept rather than recomputed because building a `URL` from parts can only be
    /// done failably, and a locator that exists has already proved its parts make one.
    public let webURL: URL
    /// Where every REST call about this pull request starts. Kept for the same reason.
    public let apiBase: URL

    /// `owner/repo #123` — how this app names a pull request wherever it has room for a line of
    /// text: the window's subtitle, the card's address.
    public var label: String { "\(owner)/\(repository) #\(number)" }

    /// The parts, as a terminal hands them over: a number and an `owner/name`. Failable for the
    /// same reasons `init?(url:)` is — a blank owner or a number that is not one addresses
    /// nothing at all.
    public init?(owner: String, repository: String, number: Int) {
        guard !owner.isEmpty, !repository.isEmpty, number > 0,
              !owner.contains("/"), !repository.contains("/"),
              let webURL = URL(string: "https://\(Self.host)/\(owner)/\(repository)/pull/\(number)"),
              let apiBase = URL(string: "https://\(Self.apiHost)/repos/\(owner)/\(repository)")
        else { return nil }
        self.owner = owner
        self.repository = repository
        self.number = number
        self.webURL = webURL
        self.apiBase = apiBase
    }

    /// `owner/name#123`, the way a pull request is written down in prose — the second form the
    /// ⇧⌘O dialog takes (*Open a pull request*).
    ///
    /// Deliberately the only shorthand: `owner/name 123` and a bare number would each need a rule
    /// about what the missing part defaults to, and a dialog that guesses the repository is a
    /// dialog that can open the wrong review.
    public init?(shorthand: String) {
        let text = shorthand.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let hash = text.firstIndex(of: "#") else { return nil }
        let path = text[..<hash].split(separator: "/", omittingEmptySubsequences: false)
        let digits = text[text.index(after: hash)...]
        // ASCII digits only: `Int` also accepts `+7` and other scripts' numerals, and a locator
        // built from one would name a pull request nobody typed.
        guard path.count == 2, !digits.isEmpty, digits.allSatisfy({ $0.isASCII && $0.isNumber }),
              path.allSatisfy(Self.isName), let number = Int(digits)
        else { return nil }
        self.init(owner: String(path[0]), repository: String(path[1]), number: number)
    }

    /// GitHub's own charset for an owner or a repository. Checked here because since macOS 14
    /// `URL(string:)` percent-encodes a space instead of refusing it, so without this a sentence
    /// the shorthand happened to sit in — "Fix in owner/repo#123" — would parse and open a review
    /// that could only 404.
    private static func isName(_ segment: Substring) -> Bool {
        !segment.isEmpty && segment.allSatisfy { character in
            character.isASCII && (character.isLetter || character.isNumber || "._-".contains(character))
        }
    }

    /// `nil` for anything that is not `https://github.com/{owner}/{repo}/pull/{number}`, which is
    /// what the seam turns into `ReviewError.notAPullRequest`.
    public init?(url: URL) {
        guard let host = url.host()?.lowercased(), host == Self.host || host == "www.\(Self.host)" else {
            return nil
        }
        // Anything past the number is deliberately not part of the identity: `/files` and
        // `/commits` are GitHub's own tabs, so they are what a reviewer's copied URL usually
        // says, and they address the same review.
        let segments = url.pathComponents.filter { $0 != "/" }
        guard segments.count >= 4, segments[2] == "pull", let number = Int(segments[3]) else { return nil }
        self.init(owner: segments[0], repository: segments[1], number: number)
    }

    /// The pull request's diff, anchored at one file. GitHub's anchor is the SHA-256 of the
    /// repository-relative path — measured against github.com rather than assumed.
    public func fileURL(for path: String) -> URL {
        let anchor = SHA256.hash(data: Data(path.utf8)).truncatedHex(bytes: SHA256.Digest.byteCount)
        var components = URLComponents(url: webURL.appending(path: "files"), resolvingAgainstBaseURL: false)
        components?.fragment = "diff-\(anchor)"
        return components?.url ?? webURL
    }
}

extension PullRequestLocator {
    /// `owner/name` out of any remote spelling git accepts, credential and port included. `nil` for
    /// another host: guessing an enterprise host's API base would send a token where it does not belong.
    public static func repository(ofRemote remote: String) -> (owner: String, repository: String)? {
        var text = remote.trimmingCharacters(in: .whitespacesAndNewlines)
        if let scheme = text.range(of: "://") {
            text = String(text[scheme.upperBound...])
        }
        // A credential in the remote is nobody's business here, least of all this parser's.
        if let credential = text.firstIndex(of: "@") {
            text = String(text[text.index(after: credential)...])
        }
        guard let separator = text.firstIndex(where: { $0 == ":" || $0 == "/" }) else { return nil }
        let remoteHost = text[..<separator].lowercased()
        guard remoteHost == host || remoteHost == "www.\(host)" else { return nil }

        var path = String(text[text.index(after: separator)...])
        if path.hasSuffix("/") {
            path.removeLast()
        }
        if path.hasSuffix(".git") {
            path.removeLast(4)
        }
        var segments = path.split(separator: "/").map(String.init)
        // `ssh://git@github.com:22/owner/name` — the port belongs to the host, not to the path.
        if segments.count == 3, segments[0].allSatisfy(\.isNumber) {
            segments.removeFirst()
        }
        guard segments.count == 2, !segments[0].isEmpty, !segments[1].isEmpty else { return nil }
        return (segments[0], segments[1])
    }
}
