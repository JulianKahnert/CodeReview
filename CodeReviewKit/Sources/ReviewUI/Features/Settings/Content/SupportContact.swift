import Foundation

/// The address Settings ▸ General shows, and the mail its link composes.
enum SupportContact {
    static let address = "support@kahnert.me"

    /// Composed rather than hand-encoded, so the space in the subject is escaped by `URL` itself.
    static var mailURL: URL? {
        var components = URLComponents()
        components.scheme = "mailto"
        components.path = address
        components.queryItems = [URLQueryItem(name: "subject", value: "CodeReview Support")]
        return components.url
    }
}
