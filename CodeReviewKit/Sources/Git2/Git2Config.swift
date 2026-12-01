import CGit2
import Foundation

/// One `git_signature`'s worth of identity — who a commit is attributed to.
public struct Git2Signature: Equatable, Sendable {
    public let name: String
    public let email: String

    public init(name: String, email: String) {
        self.name = name
        self.email = email
    }
}

/// A gitconfig file, opened on its own rather than through the search-path chain ADR-007
/// pin shut — `user.name`/`user.email` are the only two keys ever asked for. Not the same claim as
/// "nothing else is read": an `include.path`/`includeif` the file itself carries is still followed,
/// the same as any config file libgit2 opens (`config_file.c:826-828`, ADR-009).
public enum Git2Config {
    /// `user.name` and `user.email` from exactly the file at `url` — `nil` when either key, or
    /// the file itself, is absent, which is the identity fallback chain's own signal to ask
    /// elsewhere (a moved or unreadable gitconfig grant looks the same as a bare one).
    public static func identity(fromFileAt url: URL) throws -> Git2Signature? {
        guard Git2Runtime.isReady else { throw Git2Error.unavailable }
        var config: OpaquePointer?
        try check(git_config_open_ondisk(&config, url.path(percentEncoded: false)))
        defer { git_config_free(config) }
        return try Self.identity(reading: config)
    }

    /// `user.name` and `user.email` read from an already-open `git_config*`, through an
    /// immutable snapshot — `git_config_get_string` refuses a "live" config, one that could
    /// still be reloaded out from under the pointer it hands back.
    static func identity(reading config: OpaquePointer?) throws -> Git2Signature? {
        var snapshot: OpaquePointer?
        try check(git_config_snapshot(&snapshot, config))
        defer { git_config_free(snapshot) }
        guard let name = Self.string(snapshot, "user.name"), let email = Self.string(snapshot, "user.email") else {
            return nil
        }
        return Git2Signature(name: name, email: email)
    }

    /// `nil` for a key the file does not set — absence, not a failure worth propagating: every
    /// caller of this reads it the same way, as "try the next source in the chain."
    private static func string(_ config: OpaquePointer?, _ key: String) -> String? {
        var value: UnsafePointer<CChar>?
        guard git_config_get_string(&value, config, key) >= 0, let value else { return nil }
        return String(cString: value)
    }
}
