import Foundation
import Testing

@testable import ReviewAdapterLocal

/// What the one-time clean-up of the pre-registry stores may touch, and what it must leave alone.
@Suite("Grant store migration", .serialized)
struct GrantStoreMigrationTests {
    private static let keys = ["derivedDataBookmark", "derivedDataPath"]
    private static let unrelatedKey = "grantStoreMigrationTests.unrelated"

    private func withContainer(_ body: (URL, UserDefaults) throws -> Void) throws {
        let container = FileManager.default.temporaryDirectory
            .appending(path: "grant-store-migration-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: container, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: container) }
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        try body(container, defaults)
    }

    private func exists(_ name: String, in container: URL) -> Bool {
        FileManager.default.fileExists(atPath: container.appending(path: name).path(percentEncoded: false))
    }

    @Test("Without grants.json only the legacy files and the two defaults keys go")
    func deletesOnlyTheLegacyStores() throws {
        try withContainer { container, defaults in
            for name in ["recent-reviews.json", "xcode-projects.json", "proposals.json", "notes.txt"] {
                try Data("x".utf8).write(to: container.appending(path: name))
            }
            for key in Self.keys { defaults.set("x", forKey: key) }
            defaults.set("keep", forKey: Self.unrelatedKey)

            GrantStore.cleanUpOldStores(in: container, defaults: defaults)

            #expect(exists("recent-reviews.json", in: container) == false)
            #expect(exists("xcode-projects.json", in: container) == false)
            #expect(exists("proposals.json", in: container))
            #expect(exists("notes.txt", in: container))
            for key in Self.keys { #expect(defaults.object(forKey: key) == nil) }
            #expect(defaults.string(forKey: Self.unrelatedKey) == "keep")
        }
    }

    @Test("With grants.json present nothing is deleted")
    func leavesEverythingOnceTheRegistryExists() throws {
        try withContainer { container, defaults in
            for name in ["grants.json", "recent-reviews.json", "xcode-projects.json"] {
                try Data("x".utf8).write(to: container.appending(path: name))
            }
            for key in Self.keys { defaults.set("x", forKey: key) }

            GrantStore.cleanUpOldStores(in: container, defaults: defaults)

            #expect(exists("recent-reviews.json", in: container))
            #expect(exists("xcode-projects.json", in: container))
            for key in Self.keys { #expect(defaults.string(forKey: key) == "x") }
        }
    }
}
