import Dependencies
import Foundation
import Models
import Sharing
import Testing
import TestSupport

@testable import ReviewAdapterLocal

/// The live grant flow: what one more panel has to grant before a review can open, the store
/// behind a `GrantID`, and the sweep that gives up on one.
///
/// Nothing here runs sandboxed — `swift test` has no container — so `startAccessingSecurityScopedResource`
/// answers `false` throughout, which leaves the start/stop pairing itself with no witness. What is
/// testable is the part that has to be right either way: the walk, the store round trip, and the
/// counting the pairing rides on.
@Suite("Working tree grants")
struct WorkingTreeGrantsTests {
    private let grants = WorkingTreeGrants.liveValue

    // MARK: - The grant flow (issue #48 §4)

    @Test("A folder that carries its own review needs nothing more", .tags(.repositoryGrant))
    func aPlainFolderGrantsDirectly() async throws {
        let folder = try makeRepository()
        defer { try? FileManager.default.removeItem(at: folder) }

        guard case let .granted(grant) = await grants.grant(folder, nil) else {
            Issue.record("expected a direct grant")
            return
        }

        #expect(grants.label(grant) == folderPath(folder))
    }

    @Test("A folder chosen inside a repository asks for the toplevel above it", .tags(.repositoryGrant))
    func aSubdirectoryNeedsTheRootAbove() async throws {
        let root = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        try Data().write(to: root.appending(path: ".git"))
        let nested = root.appending(path: "Sources/CodeReview", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)

        guard case let .needsRootAbove(at: folder) = await grants.grant(nested, nil) else {
            Issue.record("expected a root-above ask")
            return
        }
        #expect(folderPath(folder) == folderPath(root))

        // The second call, once the panel granted the root, closes the flow.
        guard case let .granted(grant) = await grants.grant(folder, nil) else {
            Issue.record("expected the second ask to grant")
            return
        }
        #expect(grants.label(grant) == folderPath(folder))
    }

    @Test("A worktree names the repository its git data lives in, and grants both together", .tags(.linkedWorktree))
    func aWorktreeNeedsItsMainRepository() async throws {
        let worktree = try makeFolder()
        defer { try? FileManager.default.removeItem(at: worktree) }
        let main = try makeFolder()
        defer { try? FileManager.default.removeItem(at: main) }
        let gitdir = main.appending(path: ".git/worktrees/side").path(percentEncoded: false)
        try Data("gitdir: \(gitdir)\n".utf8).write(to: worktree.appending(path: ".git"))

        guard case let .needsMainRepository(at: folder) = await grants.grant(worktree, nil) else {
            Issue.record("expected a main-repository ask")
            return
        }
        #expect(folderPath(folder) == folderPath(main))

        // The second call carries both folders — the review opens where the reviewer chose, the
        // main repository only supports it.
        guard case let .granted(grant) = await grants.grant(worktree, folder) else {
            Issue.record("expected the second ask to grant both")
            return
        }
        #expect(grants.label(grant) == folderPath(worktree))
    }

    // MARK: - Reusing a grant already held (issue #123)

    @Test("A worktree granted once opens again without asking", .tags(.linkedWorktree))
    func aGrantedWorktreeOpensAgainWithoutAsking() async throws {
        let worktree = try makeFolder()
        defer { try? FileManager.default.removeItem(at: worktree) }
        let main = try makeFolder()
        defer { try? FileManager.default.removeItem(at: main) }
        let gitdir = main.appending(path: ".git/worktrees/side").path(percentEncoded: false)
        try Data("gitdir: \(gitdir)\n".utf8).write(to: worktree.appending(path: ".git"))

        guard case let .granted(first) = await grants.grant(worktree, main) else {
            Issue.record("expected the two-step grant to succeed")
            return
        }
        guard case let .granted(second) = await grants.grant(worktree, nil) else {
            Issue.record("expected the worktree to resume its own grant without asking")
            return
        }
        #expect(first == second)
    }

    @Test("A second worktree of a granted repository asks nothing", .tags(.linkedWorktree))
    func aSecondWorktreeOfAGrantedRepositoryAsksNothing() async throws {
        let worktreeA = try makeFolder()
        defer { try? FileManager.default.removeItem(at: worktreeA) }
        let main = try makeFolder()
        defer { try? FileManager.default.removeItem(at: main) }
        try Data("gitdir: \(main.appending(path: ".git/worktrees/side-a").path(percentEncoded: false))\n".utf8)
            .write(to: worktreeA.appending(path: ".git"))
        guard case .granted = await grants.grant(worktreeA, main) else {
            Issue.record("expected the first worktree to grant")
            return
        }

        let worktreeB = try makeFolder()
        defer { try? FileManager.default.removeItem(at: worktreeB) }
        try Data("gitdir: \(main.appending(path: ".git/worktrees/side-b").path(percentEncoded: false))\n".utf8)
            .write(to: worktreeB.appending(path: ".git"))

        guard case let .granted(grantB) = await grants.grant(worktreeB, nil) else {
            Issue.record("expected the second worktree to resume the repository's grant")
            return
        }
        #expect(grants.label(grantB) == folderPath(worktreeB))

        // The supporting half was really written, not merely resolved once — removing `main` from
        // disk sweeps worktree B's grant exactly as it would one granted the long way.
        try FileManager.default.removeItem(at: main)
        let stale = await grants.sweep([grantB])
        #expect(stale.contains(grantB))
    }

    @Test("A repository granted in its own right supports a worktree of it", .tags(.linkedWorktree))
    func aRepositoryGrantedInItsOwnRightSupportsItsWorktree() async throws {
        let main = try makeRepository()
        defer { try? FileManager.default.removeItem(at: main) }
        guard case .granted = await grants.grant(main, nil) else {
            Issue.record("expected the repository to grant directly")
            return
        }

        let worktree = try makeFolder()
        defer { try? FileManager.default.removeItem(at: worktree) }
        try Data("gitdir: \(main.appending(path: ".git/worktrees/side").path(percentEncoded: false))\n".utf8)
            .write(to: worktree.appending(path: ".git"))

        guard case .granted = await grants.grant(worktree, nil) else {
            Issue.record("expected the worktree to resume the repository's own grant")
            return
        }
    }

    @Test("A worktree whose repository has gone asks again", .tags(.linkedWorktree))
    func aWorktreeWhoseRepositoryHasGoneAsksAgain() async throws {
        let worktree = try makeFolder()
        defer { try? FileManager.default.removeItem(at: worktree) }
        let main = try makeFolder()
        let gitdir = main.appending(path: ".git/worktrees/side").path(percentEncoded: false)
        try Data("gitdir: \(gitdir)\n".utf8).write(to: worktree.appending(path: ".git"))
        guard case .granted = await grants.grant(worktree, main) else {
            Issue.record("expected the two-step grant to succeed")
            return
        }
        try FileManager.default.removeItem(at: main)

        guard case let .needsMainRepository(at: needed) = await grants.grant(worktree, nil) else {
            Issue.record("expected the ask again, now that the repository is gone")
            return
        }
        #expect(folderPath(needed) == folderPath(main))
    }

    @Test("A subdirectory of a granted repository opens without asking", .tags(.repositoryGrant))
    func aSubdirectoryOfAGrantedRepositoryOpensWithoutAsking() async throws {
        let root = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        try Data().write(to: root.appending(path: ".git"))
        guard case let .granted(rootGrant) = await grants.grant(root, nil) else {
            Issue.record("expected the root to grant directly")
            return
        }

        let nested = root.appending(path: "Sources/CodeReview", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)

        guard case let .granted(grant) = await grants.grant(nested, nil) else {
            Issue.record("expected the subdirectory to resume the root's grant")
            return
        }
        #expect(grant == rootGrant)
    }

    @Test("A stale root-above entry whose bookmark now resolves elsewhere asks again", .tags(.repositoryGrant))
    func aStaleRootAboveEntryAsksAgain() async throws {
        // A different, real folder stands in for "the stored bookmark resolves elsewhere" — the
        // shape a rename-then-reclone leaves behind — minted directly so the test does not depend
        // on how this unsandboxed process happens to track a bookmark across a rename.
        let elsewhere = try makeFolder()
        defer { try? FileManager.default.removeItem(at: elsewhere) }
        guard let staleBookmark = SecurityScope.bookmark(for: elsewhere) else {
            Issue.record("expected a bookmark to mint for a real folder")
            return
        }

        let root = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        try Data().write(to: root.appending(path: ".git"))
        _ = GrantStore.upsert(path: root.canonicalPath, bookmark: staleBookmark, supporting: nil)

        let nested = root.appending(path: "Sources", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)

        guard case let .needsRootAbove(at: needed) = await grants.grant(nested, nil) else {
            Issue.record("expected the ask again, since the stored entry now resolves elsewhere")
            return
        }
        #expect(folderPath(needed) == folderPath(root))
    }

    @Test("A stale worktree entry is refreshed rather than silently reused", .tags(.linkedWorktree))
    func aStaleWorktreeEntryIsRefreshedRatherThanReused() async throws {
        let worktree = try makeFolder()
        defer { try? FileManager.default.removeItem(at: worktree) }
        let main = try makeFolder()
        defer { try? FileManager.default.removeItem(at: main) }
        let gitdir = main.appending(path: ".git/worktrees/side").path(percentEncoded: false)
        try Data("gitdir: \(gitdir)\n".utf8).write(to: worktree.appending(path: ".git"))

        // A different, real folder stands in for "the worktree's own bookmark resolves
        // elsewhere" — the entry's path says `worktree`, but what it addresses is not.
        let elsewhere = try makeFolder()
        defer { try? FileManager.default.removeItem(at: elsewhere) }
        guard let staleBookmark = SecurityScope.bookmark(for: elsewhere),
              let mainBookmark = SecurityScope.bookmark(for: main) else {
            Issue.record("expected bookmarks to mint for real folders")
            return
        }
        let originalID = GrantStore.upsert(path: worktree.canonicalPath, bookmark: staleBookmark, supporting: mainBookmark)

        guard case let .granted(grant) = await grants.grant(worktree, nil) else {
            Issue.record("expected the worktree to grant fresh, since the repository is still valid")
            return
        }
        #expect(grant == originalID)

        // Refreshed in place, not silently reused: the bookmark resolves to `worktree` now, not
        // to the unrelated folder the stale entry pointed at.
        guard let entry = GrantStore.entry(for: grant) else {
            Issue.record("expected an entry for the resumed grant")
            return
        }
        #expect(SecurityScope.resolve(entry.bookmark)?.canonicalPath == worktree.canonicalPath)
    }

    @Test("An entry on an unmounted volume is skipped whole while resuming a worktree", .tags(.linkedWorktree))
    func anUnmountedVolumeEntryIsSkippedWhileResuming() async throws {
        let staleMain = try makeFolder()
        defer { try? FileManager.default.removeItem(at: staleMain) }
        guard let realBookmark = SecurityScope.bookmark(for: staleMain) else {
            Issue.record("expected a bookmark to mint for a real folder")
            return
        }
        // A worktree entry whose own path sits on a volume this machine never mounts, but whose
        // supporting half is a genuine, resolvable bookmark to a real repository.
        _ = GrantStore.upsert(
            path: "/Volumes/NoSuchVolumeForTests/worktree",
            bookmark: Data(),
            supporting: realBookmark
        )

        let worktree = try makeFolder()
        defer { try? FileManager.default.removeItem(at: worktree) }
        try Data("gitdir: \(staleMain.appending(path: ".git/worktrees/side").path(percentEncoded: false))\n".utf8)
            .write(to: worktree.appending(path: ".git"))

        // Without the volume guard this would resolve the unmounted entry's supporting bookmark —
        // real, and it does resolve — and grant straight through instead of asking.
        guard case let .needsMainRepository(at: needed) = await grants.grant(worktree, nil) else {
            Issue.record("expected the ask, since the only matching bookmark sits behind an unmounted entry")
            return
        }
        #expect(folderPath(needed) == folderPath(staleMain))
    }

    @Test("A folder that is in no repository is asked about rather than guessed at", .tags(.repositoryGrant))
    func aFolderWithNoRepositoryAsksAgain() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }

        // Above the grant, absent and refused look the same — so a walk that found nothing is not
        // an answer, and the reviewer is asked at the folder they chose.
        guard case let .needsRootAbove(at: needed) = await grants.grant(folder, nil) else {
            Issue.record("expected a root-above ask")
            return
        }
        #expect(needed == folder.standardizedFileURL)
    }

    @Test("A relative gitdir is resolved against the folder that holds it", .tags(.linkedWorktree))
    func aRelativePointerIsResolvedAgainstTheChoice() async throws {
        let superproject = try makeFolder()
        defer { try? FileManager.default.removeItem(at: superproject) }
        let submodule = superproject.appending(path: "vendor/lib", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: submodule, withIntermediateDirectories: true)
        // What `git submodule add` writes — relative, and one `.git` deeper than a worktree's.
        try Data("gitdir: ../../.git/modules/vendor/lib\n".utf8).write(to: submodule.appending(path: ".git"))

        guard case let .needsMainRepository(at: needed) = await grants.grant(submodule, nil) else {
            Issue.record("expected a main-repository ask")
            return
        }
        #expect(folderPath(needed) == folderPath(superproject))
    }

    @Test("A pointer that stays inside the chosen folder needs no second grant", .tags(.linkedWorktree))
    func aPointerInsideTheChoiceAsksNothing() async throws {
        let root = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("gitdir: ./inner/.git/worktrees/side\n".utf8).write(to: root.appending(path: ".git"))

        // The grant to the choice already covers it, so asking would be a panel that changes
        // nothing.
        guard case .granted = await grants.grant(root, nil) else {
            Issue.record("expected a direct grant")
            return
        }
    }

    @Test("A `.git` file that points nowhere falls back to the walk", .tags(.linkedWorktree))
    func anUnreadablePointerFallsBackToTheWalk() async throws {
        let root = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("not a pointer\n".utf8).write(to: root.appending(path: ".git"))

        // Something is at `.git`, so the walk stops here and asks nothing — exactly as it did
        // before the pointer was ever read.
        guard case .granted = await grants.grant(root, nil) else {
            Issue.record("expected a direct grant")
            return
        }
    }

    @Test("A pull request's page has nothing to grant", .tags(.repositoryGrant))
    func aNonFileURLIsRefused() async throws {
        let outcome = await grants.grant(try #require(URL(string: "https://github.com/octo/review/pull/41")), nil)
        #expect(outcome == .refused)
    }

    // MARK: - The store (ADR-011)

    @Test("Re-granting a path keeps its id and only refreshes the bookmark", .tags(.repositoryGrant))
    func reGrantingKeepsTheID() async throws {
        let folder = try makeRepository()
        defer { try? FileManager.default.removeItem(at: folder) }

        guard case let .granted(first) = await grants.grant(folder, nil) else {
            Issue.record("expected the first grant to succeed")
            return
        }
        guard case let .granted(second) = await grants.grant(folder, nil) else {
            Issue.record("expected the re-grant to succeed")
            return
        }

        #expect(first == second)
    }

    @Test("The same folder spelled two ways is one grant, not two", .tags(.repositoryGrant))
    func twoSpellingsAreOneGrant() async throws {
        let folder = try makeRepository()
        defer { try? FileManager.default.removeItem(at: folder) }
        // The registry keys on the resolved path, so the volume's own spelling and Foundation's
        // shorthand for it must not each hold a grant of their own.
        let spelledAgain = folder.resolvingSymlinksInPath()

        guard case let .granted(first) = await grants.grant(folder, nil) else {
            Issue.record("expected the first grant to succeed")
            return
        }
        guard case let .granted(second) = await grants.grant(spelledAgain, nil) else {
            Issue.record("expected the second spelling to grant too")
            return
        }
        #expect(first == second)
        #expect(WorkingTreeGrants.outstandingHolds(on: spelledAgain) == 2)

        grants.release(first)
        grants.release(first)
        #expect(WorkingTreeGrants.outstandingHolds(on: folder) == 0)
    }

    // MARK: - The owner filter

    @Test("A working tree is filed under the owner its GitHub origin names, and nobody's without one", .tags(.ownerFilter))
    func aWorkingTreesOwnerIsItsOrigins() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit(["a.txt": "one\n"])
            let grant = WorkingTreeGrants.grantForTesting(repository.root)

            #expect(await grants.gitHubOwner(grant) == nil)

            try repository.git(["remote", "add", "origin", "git@github.com:JulianKahnert/CodeReview.git"])
            #expect(await grants.gitHubOwner(grant) == "JulianKahnert")
            // Read under the grant and given back again.
            #expect(WorkingTreeGrants.outstandingHolds(on: repository.root) == 0)

            try repository.git(["remote", "set-url", "origin", "https://gitlab.com/octo/review.git"])
            #expect(await grants.gitHubOwner(grant) == nil)
        }
    }

    @Test("A repository held twice is given back twice before its grant goes", .tags(.repositoryGrant))
    func theGrantIsCountedRatherThanFlagged() async throws {
        let folder = try makeRepository()
        defer { try? FileManager.default.removeItem(at: folder) }

        // Reopening the repository already under review takes the new grant *before* giving the
        // old one back — the whole reason this is a count and not a boolean (ADR-011).
        guard case let .granted(grant) = await grants.grant(folder, nil) else {
            Issue.record("expected the first grant to succeed")
            return
        }
        #expect(grants.hold(grant))
        #expect(WorkingTreeGrants.outstandingHolds(on: folder) == 2)

        grants.release(grant)
        #expect(WorkingTreeGrants.outstandingHolds(on: folder) == 1)

        grants.release(grant)
        #expect(WorkingTreeGrants.outstandingHolds(on: folder) == 0)

        // And a give back with nothing left to give is not an underflow the next hold inherits.
        grants.release(grant)
        #expect(WorkingTreeGrants.outstandingHolds(on: folder) == 0)
    }

    @Test("A grant round-trips through hold and release", .tags(.repositoryGrant))
    func holdAndReleaseRoundTrip() async throws {
        let folder = try makeRepository()
        defer { try? FileManager.default.removeItem(at: folder) }
        guard case let .granted(grant) = await grants.grant(folder, nil) else {
            Issue.record("expected a grant")
            return
        }

        #expect(grants.hold(grant))
        grants.release(grant)

        // Held once more, from the store alone — nothing above the seam handed a bookmark back.
        #expect(grants.hold(grant))
        grants.release(grant)
    }

    @Test("An id nothing granted answers false to hold and nil to label", .tags(.repositoryGrant))
    func anUnknownIDAnswersNothing() {
        let unknown = GrantID()
        #expect(grants.hold(unknown) == false)
        #expect(grants.label(unknown) == nil)
    }

    @Test("A GrantedFolder round-trips through the file the live store actually writes", .tags(.repositoryGrant))
    func grantedFolderRoundTripsThroughRealStorage() throws {
        // A real `.fileStorage`, not the in-memory double every other test in this file goes
        // through: this is the one place proving what lands *on disk* — `grants.json` itself,
        // across what a relaunch would be a fresh process reading it back — round-trips, rather
        // than only what a `Shared` instance still warm in memory hands back to itself.
        let directory = URL.temporaryDirectory
            .appending(path: "CodeReviewTests-persistence-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appending(path: "grants.json")

        let original = GrantedFolder(
            id: GrantID(),
            path: "/demo/CodeReview",
            bookmark: Data([0x01, 0x02, 0x03]),
            supporting: Data([0x04, 0x05]),
            xcodeProject: "/demo/CodeReview/App.xcworkspace"
        )
        // `.fileStorage` redirects to an in-memory double under `context == .test`, the way
        // every other test in this file wants it to — this one deliberately opts back into the
        // real file I/O it is proving, for its own scope only.
        withDependencies {
            $0.context = .live
        } operation: {
            @Shared(.fileStorage(file)) var written: [GrantedFolder] = []
            $written.withLock { $0 = [original] }
        }

        // Read the bytes back independently of `@Shared`'s own in-memory cache for this URL, the
        // way a fresh process's first access would.
        let decoded = try JSONDecoder().decode([GrantedFolder].self, from: Data(contentsOf: file))
        #expect(decoded == [original])
    }

    // MARK: - First-launch cleanup (ADR-011)

    @Test("Cleaning up the old stores is safe to run twice", .tags(.repositoryGrant))
    func cleaningUpOldStoresIsIdempotent() throws {
        let container = URL.temporaryDirectory
            .appending(path: "CodeReviewTests-cleanup-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: container, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: container) }
        let recentReviewsFile = container.appending(path: "recent-reviews.json")
        let xcodeProjectsFile = container.appending(path: "xcode-projects.json")
        try Data("[]".utf8).write(to: recentReviewsFile)
        try Data("{}".utf8).write(to: xcodeProjectsFile)
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(Data("stale bookmark".utf8), forKey: "derivedDataBookmark")
        defaults.set("/demo/DerivedData", forKey: "derivedDataPath")

        // The first run: `grants.json` is not there yet, so the three old stores go.
        GrantStore.cleanUpOldStores(in: container, defaults: defaults)
        #expect(FileManager.default.fileExists(atPath: recentReviewsFile.path(percentEncoded: false)) == false)
        #expect(FileManager.default.fileExists(atPath: xcodeProjectsFile.path(percentEncoded: false)) == false)
        #expect(defaults.object(forKey: "derivedDataBookmark") == nil)
        #expect(defaults.object(forKey: "derivedDataPath") == nil)

        // The second run, the way an app relaunched after its own first-launch migration reaches
        // this again: `grants.json` is there now, so nothing further happens — no crash over
        // files already gone, and nothing left to clear a second time.
        try Data("[]".utf8).write(to: container.appending(path: "grants.json"))
        GrantStore.cleanUpOldStores(in: container, defaults: defaults)
        #expect(FileManager.default.fileExists(atPath: recentReviewsFile.path(percentEncoded: false)) == false)
        #expect(FileManager.default.fileExists(atPath: xcodeProjectsFile.path(percentEncoded: false)) == false)
    }

    // MARK: - The Xcode-project choice

    @Test("Naming a project round-trips, and naming the repository itself clears it", .tags(.xcodeProjectDiscovery))
    func namingRoundTrips() async throws {
        let folder = try makeRepository()
        defer { try? FileManager.default.removeItem(at: folder) }
        let project = folder.appending(path: "App.xcworkspace", directoryHint: .isDirectory)
        guard case let .granted(grant) = await grants.grant(folder, nil) else {
            Issue.record("expected a grant")
            return
        }

        #expect(grants.xcodeProject(grant) == nil)

        grants.nameTarget(grant, project)
        #expect(grants.xcodeProject(grant)?.canonicalPath == project.canonicalPath)

        grants.nameTarget(grant, folder)
        #expect(grants.xcodeProject(grant) == nil)
    }

    // MARK: - The sweep

    @Test("A grant whose bookmark still resolves survives the sweep", .tags(.staleRecentRows))
    func aResolvingGrantSurvivesTheSweep() async throws {
        let folder = try makeRepository()
        defer { try? FileManager.default.removeItem(at: folder) }
        guard case let .granted(grant) = await grants.grant(folder, nil) else {
            Issue.record("expected a grant")
            return
        }

        let stale = await grants.sweep([grant])

        #expect(stale.isEmpty)
        #expect(grants.label(grant) != nil)
    }

    @Test("A grant whose folder is gone is swept, and dropped from the store", .tags(.staleRecentRows))
    func aDeletedFoldersGrantIsSwept() async throws {
        let folder = try makeRepository()
        guard case let .granted(grant) = await grants.grant(folder, nil) else {
            Issue.record("expected a grant")
            return
        }
        try FileManager.default.removeItem(at: folder)

        let stale = await grants.sweep([grant])

        #expect(stale == [grant])
        #expect(grants.label(grant) == nil)
    }

    @Test("An id the store never granted is stale, not silently skipped", .tags(.staleRecentRows))
    func anUnknownGrantIsStale() async {
        let unknown = GrantID()

        let stale = await grants.sweep([unknown])

        #expect(stale == [unknown])
    }

    @Test("A worktree's grant is swept if its main repository is gone, though its own folder stays", .tags(.staleRecentRows))
    func aStaleSupportingFolderSweepsTheWholeGrant() async throws {
        let worktree = try makeFolder()
        defer { try? FileManager.default.removeItem(at: worktree) }
        let main = try makeFolder()
        try Data("gitdir: \(main.appending(path: ".git/worktrees/side").path(percentEncoded: false))\n".utf8)
            .write(to: worktree.appending(path: ".git"))
        guard case let .granted(grant) = await grants.grant(worktree, main) else {
            Issue.record("expected a grant")
            return
        }
        try FileManager.default.removeItem(at: main)

        let stale = await grants.sweep([grant])

        #expect(stale == [grant])
    }

    @Test("A grant on a volume that is not mounted survives the sweep, unprobed", .tags(.staleRecentRows))
    func anUnmountedVolumeSurvivesTheSweepUnprobed() async throws {
        // A volume nothing on this machine mounts — the sweep must never resolve its bookmark,
        // which is what would mount it back.
        let unplugged = URL(filePath: "/Volumes/NoSuchVolumeForTests/repo", directoryHint: .isDirectory)
        let grant = WorkingTreeGrants.grantForTesting(unplugged)

        let stale = await grants.sweep([grant])

        #expect(stale.isEmpty)
        #expect(grants.label(grant) != nil)
    }

    // MARK: - Fixtures

    /// A real folder, because the walk and the bookmark both ask the file system.
    private func makeFolder() throws -> URL {
        let folder = URL.temporaryDirectory
            .appending(path: "CodeReviewTests-grants-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// A folder that carries its own `.git` — what makes a grant to it direct, with nothing above
    /// it still needed.
    private func makeRepository() throws -> URL {
        let folder = try makeFolder()
        try FileManager.default.createDirectory(at: folder.appending(path: ".git"), withIntermediateDirectories: true)
        return folder
    }

    /// One folder, however it is spelled: `/var` and `/private/var` name the same place, and so do a
    /// directory URL and the same folder reached by deleting a path component.
    private func folderPath(_ url: URL) -> String {
        let path = url.resolvingSymlinksInPath().standardizedFileURL.path(percentEncoded: false)
        return path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }
}
