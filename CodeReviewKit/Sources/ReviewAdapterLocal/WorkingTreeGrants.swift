import Dependencies
import Foundation
import Models
import OSLog
import Synchronization

private let logger = Logger(subsystem: "de.JulianKahnert.CodeReview", category: "WorkingTreeGrants")

extension WorkingTreeGrants: DependencyKey {
    /// The live one: an app-scoped bookmark per grant, a security scope held for as long as the
    /// review that needs it is open, and the grant store behind both.
    public static let liveValue = Self(
        grant: { chosen, supporting in
            guard chosen.isFileURL else { return .refused }
            // The walk already ran once; this is its answer, both folders granted together so
            // the entity is never half-written.
            if let supporting {
                return Self.grantTogether(chosen, supporting)
            }
            // The pointer first: a worktree carries a `.git` of its own, so a toplevel walk above
            // it would stop there and answer "nothing needed" for the one case that needs most.
            if let main = SecurityScope.mainRepository(of: chosen) {
                // Asked once, then remembered: a grant is what the app keeps, so a panel that was
                // already answered on an earlier launch is not opened again (ADR-011).
                if let resumed = Self.resumeGranted(chosen, main: main) { return .granted(resumed) }
                return .needsMainRepository(at: main)
            }
            if let root = SecurityScope.rootAbove(chosen) {
                // The root's own entry answers this, once its bookmark is confirmed still to
                // resolve there — the same stale-path guard as `resumeGranted`'s first lookup.
                if let entry = GrantStore.entry(forPath: root.canonicalPath),
                   SecurityScope.resolve(entry.bookmark)?.canonicalPath == root.canonicalPath,
                   Self.holdGrant(entry.id) {
                    return .granted(entry.id)
                }
                return .needsRootAbove(at: root)
            }
            return Self.grantTogether(chosen, nil)
        },
        grantDirectly: { chosen in
            guard chosen.isFileURL, case let .granted(grant) = Self.grantTogether(chosen, nil) else {
                return nil
            }
            return grant
        },
        label: { grant in
            GrantStore.entry(for: grant)?.path
        },
        hold: Self.holdGrant,
        release: Self.releaseGrant,
        sweep: { grants in
            var stale: Set<GrantID> = []
            for (index, grant) in grants.enumerated() {
                guard !Task.isCancelled else { break }
                guard let entry = GrantStore.entry(for: grant) else {
                    // Swept already, or never granted — either way nothing above the seam should
                    // keep pointing at it.
                    stale.insert(grant)
                    continue
                }
                // An unplugged drive is not a deleted repository, and probing one would mount it.
                guard Self.volumeIsMounted(entry.path) else { continue }
                // Resumed and given back, not just resolved: a bookmark can resolve while the
                // sandbox still refuses to start the scope behind it (issue #118 re-check).
                guard Self.holdGrant(grant) else {
                    stale.insert(grant)
                    GrantStore.remove(grant)
                    await Task.yield()
                    continue
                }
                Self.releaseGrant(grant)
                if index.isMultiple(of: 50) { await Task.yield() }
            }
            return stale
        },
        allStoredGrants: {
            GrantStore.allIDs()
        },
        nameTarget: { grant, chosen in
            guard let entry = GrantStore.entry(for: grant) else { return }
            let target = chosen.canonicalPath
            // Naming the repository itself is how a reviewer goes back to the default.
            GrantStore.nameTarget(grant, project: target == entry.path ? nil : target)
        },
        xcodeProject: { grant in
            GrantStore.entry(for: grant)?.xcodeProject.map { URL(filePath: $0) }
        },
        gitHubOwner: { grant in
            guard let entry = GrantStore.entry(for: grant), Self.volumeIsMounted(entry.path),
                  Self.holdGrant(grant)
            else { return nil }
            defer { Self.releaseGrant(grant) }
            let directory = URL(filePath: entry.path, directoryHint: .isDirectory)
            do {
                let remote = try await LibGit2.remoteURL(named: "origin", in: directory)
                return remote.flatMap(PullRequestLocator.repository(ofRemote:))?.owner
            } catch {
                logger.warning("Reading origin failed, the row has no owner: \(String(describing: error), privacy: .public)")
                return nil
            }
        }
    )

    /// Re-takes an already-granted folder's scope, both halves if it has two — the one place
    /// `hold` and the sweep's own probe (which needs the same resume-then-release, not a bare
    /// resolve) share the logic.
    private static func holdGrant(_ grant: GrantID) -> Bool {
        guard let entry = GrantStore.entry(for: grant), let url = SecurityScope.resolve(entry.bookmark)
        else { return false }
        SecurityScope.take(url)
        guard let supportingBookmark = entry.supporting else { return true }
        guard let supportingURL = SecurityScope.resolve(supportingBookmark) else {
            SecurityScope.give(url)
            return false
        }
        SecurityScope.take(supportingURL)
        return true
    }

    /// The grant that already covers `chosen` *and* the repository behind it, resumed — or `nil`
    /// where nothing stored reaches both. Only bookmarks the reviewer minted by choosing a folder
    /// are consulted, so this can reach nothing that was not granted through a panel once.
    private static func resumeGranted(_ chosen: URL, main: URL) -> GrantID? {
        let mainPath = main.canonicalPath

        // 1. This worktree, opened before: its own entry already carries both halves. `path` is
        // never refreshed on its own, so both bookmarks are confirmed, not just matched by it.
        if let entry = GrantStore.entry(forPath: chosen.canonicalPath),
           SecurityScope.resolve(entry.bookmark)?.canonicalPath == chosen.canonicalPath,
           let supporting = entry.supporting,
           SecurityScope.resolve(supporting)?.canonicalPath == mainPath,
           holdGrant(entry.id) {
            return entry.id
        }

        // 2. The repository granted once, found again however it was filed, re-minted fresh so
        // this worktree's own entry is whole on its own (ADR-011).
        guard let held = holdMainRepository(at: mainPath) else { return nil }
        defer { SecurityScope.give(held) }
        guard case let .granted(id) = grantTogether(chosen, held) else { return nil }
        return id
    }

    /// A stored bookmark resolving to `path`, its scope taken for the caller to give back — a
    /// bounded scan, since only a worktree or submodule ever carries a supporting bookmark.
    private static func holdMainRepository(at path: String) -> URL? {
        // An entry on an unmounted volume is skipped whole, own bookmark and supporting alike:
        // resolving either is what would mount the drive back (the same guard as `sweep`).
        let entries = GrantStore.allEntries().filter { Self.volumeIsMounted($0.path) }
        let ownBookmark = entries.first { $0.path == path }.map(\.bookmark)
        let supporting = entries.compactMap(\.supporting)
        for bookmark in ([ownBookmark].compactMap(\.self) + supporting) {
            guard let url = SecurityScope.resolve(bookmark), url.canonicalPath == path else { continue }
            SecurityScope.take(url)
            return url
        }
        return nil
    }

    /// Gives back what `holdGrant` took.
    private static func releaseGrant(_ grant: GrantID) {
        guard let entry = GrantStore.entry(for: grant) else { return }
        if let url = SecurityScope.resolve(entry.bookmark) {
            SecurityScope.give(url)
        }
        if let supportingBookmark = entry.supporting, let supportingURL = SecurityScope.resolve(supportingBookmark) {
            SecurityScope.give(supportingURL)
        }
    }

    /// Takes the scope for `chosen` (and `supporting`, if there is one), mints their bookmarks,
    /// and persists the entity — the one place a grant is actually written to the store.
    private static func grantTogether(_ chosen: URL, _ supporting: URL?) -> GrantOutcome {
        SecurityScope.take(chosen)
        let resolvedChosen = chosen.resolvingSymlinksInPath()
        guard let chosenBookmark = SecurityScope.bookmark(for: resolvedChosen) else {
            SecurityScope.give(chosen)
            return .refused
        }
        guard let supporting else {
            let id = GrantStore.upsert(path: resolvedChosen.canonicalPath, bookmark: chosenBookmark, supporting: nil)
            return .granted(id)
        }
        SecurityScope.take(supporting)
        let resolvedSupporting = supporting.resolvingSymlinksInPath()
        guard let supportingBookmark = SecurityScope.bookmark(for: resolvedSupporting) else {
            SecurityScope.give(chosen)
            SecurityScope.give(supporting)
            return .refused
        }
        let id = GrantStore.upsert(
            path: resolvedChosen.canonicalPath,
            bookmark: chosenBookmark,
            supporting: supportingBookmark
        )
        return .granted(id)
    }

    /// Whether the volume a grant lives on is there at all. An unplugged drive is not a deleted
    /// folder, and probing one would mount it.
    private static func volumeIsMounted(_ path: String) -> Bool {
        let components = URL(filePath: path).pathComponents
        guard components.count > 2, components[1] == "Volumes" else { return true }
        let volume = URL(filePath: "/Volumes/\(components[2])", directoryHint: .isDirectory).standardizedFileURL
        let mounted = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil) ?? []
        return mounted.contains { $0.standardizedFileURL == volume }
    }

    #if DEBUG
    /// How many grants to `repository` have been taken and not yet given back.
    ///
    /// The count's only witness, and why it exists: a process without a container is refused the
    /// scope itself, so the start and the stop are both no-ops and the counting is all that is
    /// left to hold the registry to (ADR-011).
    static func outstandingHolds(on repository: URL) -> Int {
        SecurityScope.holds(on: repository)
    }

    /// Grants `repository` straight into the store, skipping the walk and the panel — for a
    /// fixture that already knows its own shape and wants a working `GrantID` without the
    /// two-step flow `grant(_:_:)` exists for. A read, not a write, on a path already granted: a
    /// fixture calling this a second time (dozens of call sites do) must get back the same id
    /// without refreshing the bookmark or resetting `supporting` to `nil` under it — `upsert`,
    /// which does both, is reached only to mint the entry the first time.
    public static func grantForTesting(_ repository: URL, supporting: URL? = nil) -> GrantID {
        let resolved = repository.resolvingSymlinksInPath()
        if let existing = GrantStore.id(forPath: resolved.canonicalPath) {
            return existing
        }
        let bookmark = SecurityScope.bookmark(for: resolved) ?? Data()
        let supportingBookmark = supporting.flatMap { SecurityScope.bookmark(for: $0.resolvingSymlinksInPath()) }
        return GrantStore.upsert(path: resolved.canonicalPath, bookmark: bookmark, supporting: supportingBookmark)
    }

    /// Registers `repository` under the specific `grant` given, rather than minting or looking one
    /// up by path — for a fixture like `DemoRepository` that already names its review by a
    /// synthetic, deterministic `GrantID` of its own (it cannot depend on this target to mint a
    /// real one) and needs the store to answer to that id wherever a test drives it through the
    /// real seam, `.libGit2` included.
    public static func registerForTesting(_ grant: GrantID, at repository: URL) {
        GrantStore.register(grant, path: repository.resolvingSymlinksInPath().canonicalPath)
    }
    #endif
}

/// Where `startAccessingSecurityScopedResource` is balanced against its stop, and the only place
/// either is called.
enum SecurityScope {
    /// One held grant. The URL is kept because the stop has to run on the instance the start ran
    /// on, and `isScoped` because a grant the powerbox already gave this process — or an
    /// unsandboxed run — has no extension to stop, and Foundation only balances the starts that
    /// answered `true`.
    private struct Held {
        let url: URL
        let isScoped: Bool
        var holds: Int
    }

    /// Counted, and keyed by the resolved path so the same repository named two ways is one entry:
    /// opening a repository takes the next grant before it gives the last one back, so re-opening
    /// the one already under review must not drop it for the moment in between.
    private static let held = Mutex<[String: Held]>([:])

    static func take(_ url: URL) {
        let key = self.key(for: url)
        held.withLock { held in
            guard held[key] == nil else {
                held[key]?.holds += 1
                return
            }
            held[key] = Held(url: url, isScoped: url.startAccessingSecurityScopedResource(), holds: 1)
        }
    }

    static func give(_ url: URL) {
        let key = self.key(for: url)
        held.withLock { held in
            guard var entry = held[key] else { return }
            entry.holds -= 1
            guard entry.holds <= 0 else {
                held[key] = entry
                return
            }
            held[key] = nil
            if entry.isScoped {
                entry.url.stopAccessingSecurityScopedResource()
            }
        }
    }

    #if DEBUG
    static func holds(on url: URL) -> Int {
        held.withLock { $0[key(for: url)]?.holds ?? 0 }
    }
    #endif

    /// App-scoped, which is the only kind that outlives the process that minted it. The plain
    /// bookmark is the fallback for a run that is not sandboxed: the option needs an entitlement
    /// the sandbox brings with it, and the app has to remember its repository on either side of
    /// that switch.
    static func bookmark(for url: URL) -> Data? {
        if let appScoped = try? url.bookmarkData(options: .withSecurityScope) {
            return appScoped
        }
        return try? url.bookmarkData()
    }

    /// The two forms in the order they were minted in. Staleness is deliberately not acted on: a
    /// bookmark that still resolves still addresses the repository, and one that does not resolve
    /// is the "nothing to resume" a launch already answers to.
    static func resolve(_ bookmark: Data) -> URL? {
        var isStale = false
        if let appScoped = try? URL(
            resolvingBookmarkData: bookmark,
            options: [.withSecurityScope, .withoutUI],
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        ) {
            return appScoped
        }
        return try? URL(
            resolvingBookmarkData: bookmark,
            options: [.withoutUI],
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        )
    }

    /// Walks up from `chosen` looking for a `.git` entry — a *file* for a worktree or a submodule,
    /// a directory otherwise, so the probe asks only whether something is there.
    ///
    /// Metadata and never content, because content above the grant is refused and a review must
    /// not depend on being allowed to read what it has not been given. A walk that reaches the
    /// volume root having found nothing answers with `chosen` rather than with `nil`: absence and
    /// refusal look the same from here, and asking the reviewer once beats opening a review on a
    /// grant that covers nothing.
    static func rootAbove(_ chosen: URL) -> URL? {
        let start = chosen.standardizedFileURL
        var directory = start
        while true {
            let git = directory.appending(path: ".git")
            if FileManager.default.fileExists(atPath: git.path(percentEncoded: false)) {
                return directory.path(percentEncoded: false) == start.path(percentEncoded: false)
                    ? nil
                    : directory
            }
            let parent = directory.deletingLastPathComponent().standardizedFileURL
            guard parent.path(percentEncoded: false) != directory.path(percentEncoded: false) else {
                return start
            }
            directory = parent
        }
    }

    /// The repository a linked worktree or a submodule keeps its git data in, named by the `.git`
    /// **file** at `chosen`; `nil` where the folder carries its own git data, which is every
    /// ordinary repository.
    ///
    /// That file is the only thing this can be read from: it lies *inside* the grant, while
    /// everything it points at — the `commondir` beside it included — is on the far side of the
    /// very refusal this exists to avoid. So the pointer is parsed rather than followed, and the
    /// repository is everything before the last `.git` component of it, which is the shape of both
    /// `<main>/.git/worktrees/<name>` and `<super>/.git/modules/<name>`.
    static func mainRepository(of chosen: URL) -> URL? {
        // Read under the grant: a resumed folder carries its access in an extension, and a file
        // inside it is unreadable until that extension is started.
        take(chosen)
        defer { give(chosen) }

        let start = chosen.standardizedFileURL
        let marker = "gitdir:"
        guard let pointer = try? String(contentsOf: start.appending(path: ".git"), encoding: .utf8),
              let line = pointer.split(whereSeparator: \.isNewline).first,
              line.hasPrefix(marker)
        else { return nil }
        let path = line.dropFirst(marker.count).trimmingCharacters(in: .whitespaces)
        guard !path.isEmpty else { return nil }

        // Relative is what `git submodule add` writes, absolute what `git worktree add` does.
        var directory = (path.hasPrefix("/")
            ? URL(filePath: path, directoryHint: .isDirectory)
            : start.appending(path: path, directoryHint: .isDirectory)).standardizedFileURL
        while directory.lastPathComponent != ".git" {
            let parent = directory.deletingLastPathComponent().standardizedFileURL
            guard parent.path(percentEncoded: false) != directory.path(percentEncoded: false) else { return nil }
            directory = parent
        }
        let main = directory.deletingLastPathComponent()
        // A pointer that stays inside the choice is already covered by the grant to it.
        return isInside(main, chosen) ? nil : main
    }

    private static func isInside(_ url: URL, _ container: URL) -> Bool {
        let inner = path(of: url)
        let outer = path(of: container)
        return inner == outer || inner.hasPrefix(outer + "/")
    }

    /// Comparable spellings: a directory URL keeps a trailing slash that the same folder reached
    /// by deleting a path component does not.
    private static func path(of url: URL) -> String {
        let path = url.standardizedFileURL.path(percentEncoded: false)
        return path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }

    private static func key(for url: URL) -> String {
        url.resolvingSymlinksInPath().path(percentEncoded: false)
    }
}
