import ComposableArchitecture
import Foundation

/// The offer under the jump bar for a file no lexer claims: the extension it is about, and the
/// mail its button composes. The same value over a working tree and a pull request — colour comes
/// from the file's name, and the name is the same in either.
public struct LanguageRequestContent: Equatable, Sendable {
    /// Lowercased and with its dot, as `SourceLanguage.unlexedExtension(of:)` answers.
    public let fileExtension: String

    public init(fileExtension: String) {
        self.fileExtension = fileExtension
    }

    static let address = "support@kahnert.me"

    /// Composed rather than hand-encoded, so the spaces in the subject are escaped by `URL` itself.
    public var mailURL: URL? {
        var components = URLComponents()
        components.scheme = "mailto"
        components.path = Self.address
        components.queryItems = [URLQueryItem(name: "subject", value: "CodeReview \(fileExtension) file Support")]
        return components.url
    }
}

extension SharedKey where Self == FileStorageKey<[String]> {
    /// Which extensions have already been offered — kept beside the chooser's list and in the app's
    /// own container for its reason (see `.recentReviews`): a collection, which `appStorage` would
    /// take only as an opaque blob.
    static var askedExtensions: Self {
        fileStorage(.applicationSupportDirectory.appending(path: "CodeReview/language-requests.json"))
    }
}
