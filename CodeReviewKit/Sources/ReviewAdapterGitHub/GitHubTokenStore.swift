import Dependencies
import Foundation
import Models
import Security

extension GitHubTokenStore: DependencyKey {
    public static let liveValue = Self(
        read: { try token(environment: { ProcessInfo.processInfo.environment[$0] }, keychain: Keychain.read) },
        save: Keychain.save,
        delete: Keychain.delete
    )
}

extension GitHubTokenStore {
    /// The environment first, in this order, then the Keychain. A variable is how a test run or a
    /// CI job hands a token to one process, so it has to win over the item the app saved.
    ///
    /// `CODEREVIEW_GITHUB_TOKEN` before `GITHUB_TOKEN` because the second one is shared with every
    /// other tool in the shell, and this app has to be steerable on its own.
    static let environmentKeys = ["CODEREVIEW_GITHUB_TOKEN", "GITHUB_TOKEN"]

    /// The precedence on its own, so it can be tested without a Keychain — which is also why the
    /// two lookups arrive as closures rather than being called from inside.
    static func token(
        environment: (String) -> String?,
        keychain: () throws -> String?
    ) rethrows -> String? {
        for key in environmentKeys {
            // Trimmed because a token is routinely exported from a file, and a trailing newline
            // would be sent as part of the credential and refused.
            let value = environment(key)?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let value, !value.isEmpty { return value }
        }
        return try keychain()
    }

    /// One generic password, keyed by the app and the host it belongs to.
    enum Keychain {
        static let account = PullRequestLocator.host

        /// The literal tracks `PRODUCT_BUNDLE_IDENTIFIER` byte for byte, because a keychain service
        /// is matched byte for byte (ADR-011, ADR-012).
        static var service: String {
            "\(Bundle.main.bundleIdentifier ?? "de.JulianKahnert.CodeReview").github-token"
        }

        static func read() throws -> String? {
            var query = baseQuery
            query[kSecReturnData as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitOne

            var item: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &item)
            switch status {
            case errSecSuccess:
                guard let data = item as? Data else { return nil }
                // swiftlint:disable:next optional_data_string_conversion
                let token = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                return token.isEmpty ? nil : token

            case errSecItemNotFound:
                return nil

            default:
                throw failure("read", status)
            }
        }

        static func save(_ token: String) throws {
            let data = Data(token.trimmingCharacters(in: .whitespacesAndNewlines).utf8)
            let updated = SecItemUpdate(
                baseQuery as CFDictionary,
                [kSecValueData as String: data] as CFDictionary
            )
            guard updated == errSecItemNotFound else {
                guard updated == errSecSuccess else { throw failure("update", updated) }
                return
            }

            var item = baseQuery
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlocked
            let added = SecItemAdd(item as CFDictionary, nil)
            guard added == errSecSuccess else { throw failure("save", added) }
        }

        static func delete() throws {
            let status = SecItemDelete(baseQuery as CFDictionary)
            // Already gone is the state `delete` was asked for.
            guard status == errSecSuccess || status == errSecItemNotFound else {
                throw failure("delete", status)
            }
        }

        private static var baseQuery: [String: Any] {
            [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: account
            ]
        }

        private static func failure(_ operation: String, _ status: OSStatus) -> ReviewError {
            .commandFailed(
                command: "keychain \(operation)",
                status: status,
                message: SecCopyErrorMessageString(status, nil) as String? ?? ""
            )
        }
    }
}
