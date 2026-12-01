import Dependencies
import Foundation
import Models
import Sharing

/// One granted folder — a review's own, or DerivedData's — persisted so a relaunch can resume it
/// without asking again. `path` and `bookmark` travel together: a path without a bookmark grants
/// nothing under the sandbox, and a bookmark without a path cannot be labelled or found again
/// (ADR-011). `supporting` rides inside the entity rather than as a grant of its own: half a
/// worktree's grant is no grant.
struct GrantedFolder: Codable, Sendable, Equatable {
    let id: GrantID
    var path: String
    var bookmark: Data
    var supporting: Data?
    /// The Xcode project this repository's files open in — named explicitly (`nameTarget`) or
    /// found by the DerivedData scan below the seam. `nil` until named.
    var xcodeProject: String?
}

/// The store's own backing, behind a dependency so `GrantStore` never branches on `context`
/// itself (ADR-011) — cross-scope agreement in a test still needs `matchingGrants` at the call site.
private enum GrantStoreBackingKey: DependencyKey {
    static var liveValue: Shared<[GrantedFolder]> {
        _ = cleanedUpOldStores
        @Shared(.fileStorage(.applicationSupportDirectory.appending(path: "CodeReview/grants.json")))
        var entries: [GrantedFolder] = []
        return $entries
    }

    static var testValue: Shared<[GrantedFolder]> {
        Shared(value: [])
    }

    /// A `static let`, not a function, so this runs exactly once per process (never under
    /// `testValue`). `GrantStore.cleanUpOldStores(in:)` carries the testable logic.
    private static let cleanedUpOldStores: Bool = {
        GrantStore.cleanUpOldStores(in: URL.applicationSupportDirectory.appending(path: "CodeReview"))
        return true
    }()
}

/// The persisted grant registry — one file next to the stores it replaces
/// (`.applicationSupportDirectory/CodeReview/grants.json`), keyed by canonical path so
/// **re-granting a path keeps its `GrantID` and only refreshes the bookmark in place**: a
/// recents row, a Settings role, an Xcode-project choice, all keyed by the id, survive a
/// re-grant untouched.
enum GrantStore {
    private static var entries: Shared<[GrantedFolder]> {
        Dependency(GrantStoreBackingKey.self).wrappedValue
    }

    /// Deletes the three stores this one replaces — `recent-reviews.json`, `xcode-projects.json`,
    /// the `derivedDataBookmark`/`derivedDataPath` UserDefaults keys — the one time `grants.json`
    /// does not exist yet in `container`: a genuine first launch, or an upgrade past this point.
    /// Unread rather than migrated (ADR-011's precedent): container files, no grant needed either
    /// way.
    static func cleanUpOldStores(in container: URL, defaults: UserDefaults = .standard) {
        let grantsFile = container.appending(path: "grants.json")
        guard !FileManager.default.fileExists(atPath: grantsFile.path(percentEncoded: false)) else {
            return
        }
        try? FileManager.default.removeItem(at: container.appending(path: "recent-reviews.json"))
        try? FileManager.default.removeItem(at: container.appending(path: "xcode-projects.json"))
        defaults.removeObject(forKey: "derivedDataBookmark")
        defaults.removeObject(forKey: "derivedDataPath")
    }

    /// Mints the entry for `path`, or refreshes an existing one's bookmark (and `supporting`) in
    /// place, keeping its id.
    static func upsert(path: String, bookmark: Data, supporting: Data?) -> GrantID {
        entries.withLock { entries in
            if let index = entries.firstIndex(where: { $0.path == path }) {
                entries[index].bookmark = bookmark
                entries[index].supporting = supporting
                return entries[index].id
            }
            let entry = GrantedFolder(id: GrantID(), path: path, bookmark: bookmark, supporting: supporting)
            entries.append(entry)
            return entry.id
        }
    }

    static func entry(for id: GrantID) -> GrantedFolder? {
        entries.wrappedValue.first { $0.id == id }
    }

    /// The entry already granted to `path`, read-only — a bare lookup never refreshes a bookmark
    /// or resets `supporting` the way `upsert` deliberately does for a real re-grant.
    static func entry(forPath path: String) -> GrantedFolder? {
        entries.wrappedValue.first { $0.path == path }
    }

    /// Every entry the store holds — for the reuse lookup, which has to find a bookmark by what it
    /// resolves to rather than by the path it was filed under.
    static func allEntries() -> [GrantedFolder] {
        entries.wrappedValue
    }

    /// Every id the store currently holds — the full-store sweep's own source (ADR-011), so a
    /// grant with no recents row of its own, DerivedData's, is reached too.
    static func allIDs() -> [GrantID] {
        allEntries().map(\.id)
    }

    static func remove(_ id: GrantID) {
        entries.withLock { entries in entries.removeAll { $0.id == id } }
    }

    static func nameTarget(_ id: GrantID, project: String?) {
        entries.withLock { entries in
            guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
            entries[index].xcodeProject = project
        }
    }

    #if DEBUG
    /// Registers `path` under the specific `id` given, rather than minting or looking one up by
    /// path — for a fixture like `DemoRepository` that already names its review by a synthetic,
    /// deterministic `GrantID` of its own (it cannot depend on this target to mint a real one) and
    /// needs the store to answer to that id wherever a test drives it through the real seam.
    ///
    /// Only refreshes the path on an existing entry, the way a real re-grant (`upsert`) does: `id`
    /// is a fixed, shared identity every test using the fixture registers against, concurrently
    /// with every other suite doing the same, so wiping what an *unrelated* test named on it here
    /// would be its own race. A suite that needs a clean slate for a name it takes back over the
    /// course of one test already does — `nameTarget` on the repository itself clears it.
    static func register(_ id: GrantID, path: String) {
        entries.withLock { entries in
            if let index = entries.firstIndex(where: { $0.id == id }) {
                entries[index].path = path
                return
            }
            entries.append(GrantedFolder(id: id, path: path, bookmark: Data(), supporting: nil))
        }
    }

    /// The id already granted to `path`, read-only — so `grantForTesting` can answer a repeated
    /// read without writing (issue #118 re-check).
    static func id(forPath path: String) -> GrantID? {
        entry(forPath: path)?.id
    }
    #endif
}
