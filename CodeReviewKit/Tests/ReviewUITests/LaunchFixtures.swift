import ComposableArchitecture
import Foundation
import Models
import ReviewAdapterDemo

@testable import ReviewAdapterLocal
@testable import ReviewUI

/// The instant every recording test across the launch and app-composition suites pins its clock
/// to, so a row's date is an assertion rather than a race.
let openedAt = Date(timeIntervalSince1970: 1_770_000_000)

/// Runs `body` under `dependencies` (a `TestStore`'s own `store.dependencies`, captured once, not
/// re-read from inside a trailing closure) so a grant-deriving fixture call agrees with the
/// reducer's own — empirically load-bearing; the exact mechanism is unverified.
func matchingGrants<Result>(_ dependencies: DependencyValues, _ body: () -> Result) -> Result {
    withDependencies({ $0 = dependencies }, operation: { body() })
}

/// Registers every `DemoRepository` case's synthetic `GrantID` with the real grant store, so a
/// test that drives one through `.libGit2` — rather than a demo/preview client, which never
/// touches this store — still resolves a path for it. Idempotent, so a test can call this itself
/// rather than relying on some other test having run first.
///
/// Also clears any Xcode project a *different* test named against the same fixture: the id is a
/// fixed, shared identity every suite using `DemoRepository` registers against, so a choice one
/// left behind would otherwise leak into the next test that reads it, in this suite or another —
/// unlike the registration itself, which only ever refreshes a path already equal to what it is
/// setting it to, this is the one write here with something to race, so a caller wanting the
/// choice cleared reliably still needs `$0.workingTreeGrants = .liveValue` of its own.
func registerDemoRepositoriesForTesting() {
    for repository in DemoRepository.allCases {
        guard case let .workingTree(grant) = repository.ref else { continue }
        WorkingTreeGrants.registerForTesting(grant, at: repository.url)
        WorkingTreeGrants.liveValue.nameTarget(grant, repository.url)
    }
}

/// The supporting folder a scripted or recorded worktree grant carries. `GrantStore`'s own
/// `supporting` field is a bookmark, and a fixture's folder — `/demo/CodeReview` and its like —
/// is never real enough on disk to mint one for, so the launch and app-composition suites track
/// it here instead, by the same `GrantID` the store already keys on (ADR-011).
let scriptedSupportingFolders = LockIsolated<[GrantID: URL]>([:])

/// The row that opening `repository` records — built through the same factory the reducer uses,
/// so a test cannot disagree with it about how a path is resolved.
func recorded(_ repository: URL, supporting: URL? = nil) -> RecentReview {
    let grant = WorkingTreeGrants.grantForTesting(repository, supporting: supporting)
    if let supporting {
        scriptedSupportingFolders.withValue { $0[grant] = supporting }
    }
    return .workingTree(
        grant: grant,
        label: repository.canonicalPath,
        at: openedAt
    )
}

extension RecentReview {
    /// A pull request row, from the bare `URL` a fixture already has to hand rather than a
    /// `PullRequestLocator` of its own. Every one of these is a well-formed `github.com` pull
    /// request address, so failing to parse it is a fixture bug worth crashing on, not a case to
    /// thread `throws` through every test that opens one.
    static func pullRequest(_ url: URL, at instant: Date) -> Self {
        guard let locator = PullRequestLocator(url: url) else {
            preconditionFailure("Fixture URL is not a well-formed pull request address: \(url)")
        }
        return .pullRequest(locator, at: instant)
    }
}

extension ReviewRequests {
    /// Every row answered with nothing — no token, and the preview's own answer.
    static func unanswered(_ url: URL) -> PullRequestFacts? { nil }
}

extension GitHubTokenStore {
    /// The premise of every chooser case that is not about the credential: nothing stored. Stated
    /// rather than left unimplemented, because the chooser now reads the store to decide whether it
    /// has something to say about it — and `save` stays unimplemented, so a write still fails loudly.
    static var noToken: Self {
        var store = Self()
        store.read = { nil }
        return store
    }
}

/// The chooser's list, set to a known state. A `.dependencies`-quarantined test already starts
/// with an empty one; `with:` is how a test seeds the rows it needs already there.
func emptyTheChooser(with rows: [RecentReview] = []) {
    @Shared(.recentReviews) var recentReviews: [RecentReview] = []
    $recentReviews.withLock { $0 = rows }
}

/// What the process-wide count holds while `repositories` are the reviews on screen — the
/// assertion every case that installs a review has to make (issue #101).
func onScreen(_ repositories: URL...) -> ReviewsOnScreen {
    var reviews = ReviewsOnScreen()
    for repository in repositories {
        reviews.hold(review(for: repository))
    }
    return reviews
}

/// The same working-tree-or-pull-request classification the seam itself makes, so a fixture
/// built from a bare `URL` names the same `ReviewRef` the reducer would have (ADR-005).
private func review(for repository: URL) -> ReviewRef {
    if let locator = PullRequestLocator(url: repository) { return .pullRequest(locator) }
    return .workingTree(WorkingTreeGrants.grantForTesting(repository))
}

/// A real folder on disk, because the resume path checks it exists before trusting the stored
/// value.
func makeTemporaryFolder() throws -> URL {
    let folder = URL.temporaryDirectory
        .appending(path: "CodeReviewTests-last-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
}

/// Whether the volume a grant lives on is there at all, mirroring `WorkingTreeGrants.liveValue`'s
/// own check (`ReviewAdapterLocal`'s own copy is `private`, so this one is not a reader of it, only
/// alike): an unplugged drive is not a deleted folder, and the default sweep must not treat it as
/// one.
private func volumeIsMountedForTesting(_ path: String) -> Bool {
    let components = URL(filePath: path).pathComponents
    guard components.count > 2, components[1] == "Volumes" else { return true }
    let volume = URL(filePath: "/Volumes/\(components[2])", directoryHint: .isDirectory).standardizedFileURL
    let mounted = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil) ?? []
    return mounted.contains { $0.standardizedFileURL == volume }
}

extension WorkingTreeGrants {
    /// A grant scripted for the launch and app-composition suites, over the *real* `GrantStore` —
    /// a `grantForTesting`/`perRepository` row and a `.scripted` one address the same store, so a
    /// row recorded before the store is overridden is still there once it is (ADR-011).
    ///
    /// `resolves: false` is the stale one — a repository that was moved or deleted — and
    /// `unresolvable` is one folder of the two going stale on its own; both are scripted rather
    /// than probed on disk, since a fixture's folder is never actually deleted to prove it, and
    /// read back on `hold` and on the default sweep alike. `walk` scripts what a *fresh* `grant`
    /// (no `supporting` yet) answers before taking it; the default takes it straight away —
    /// bypassing the real walk, which asks of an ordinary temporary folder exactly what an
    /// untracked one would — matching what every case not testing the two-step flow wants.
    /// `sweeps` overrides the default sweep outright, for the one shape it cannot script — a
    /// worktree's *supporting* folder going stale on its own, which no plain path names.
    static func scripted(
        resolves: Bool = true,
        unresolvable: URL? = nil,
        walk: @escaping @Sendable (URL) -> GrantOutcome? = { _ in nil },
        held: @escaping @Sendable (URL) -> Void = { _ in },
        released: @escaping @Sendable (URL) -> Void = { _ in },
        sweeps: @escaping @Sendable ([GrantID]) -> Set<GrantID>? = { _ in nil }
    ) -> Self {
        let live = WorkingTreeGrants.liveValue

        @Sendable
        func stillResolves(_ path: URL) -> Bool {
            resolves && path != unresolvable
        }

        return Self(
            grant: { chosen, supporting in
                guard chosen.isFileURL else { return .refused }
                if let supporting {
                    // Both taken together, in the order the reviewer named them: the choice, then
                    // what supports it — the shape a two-step worktree grant always lands in.
                    held(chosen)
                    held(supporting)
                    let grant = WorkingTreeGrants.grantForTesting(chosen, supporting: supporting)
                    scriptedSupportingFolders.withValue { $0[grant] = supporting }
                    return .granted(grant)
                }
                if let scripted = walk(chosen) {
                    return scripted
                }
                held(chosen)
                return .granted(WorkingTreeGrants.grantForTesting(chosen))
            },
            grantDirectly: { chosen in WorkingTreeGrants.grantForTesting(chosen) },
            label: live.label,
            hold: { grant in
                guard let label = live.label(grant) else { return false }
                let url = URL(filePath: label, directoryHint: .isDirectory)
                guard stillResolves(url) else { return false }
                // Half a worktree's grant is no grant: the supporting folder, tracked beside the
                // store rather than in it, has an equal vote — and the primary, taken first, goes
                // back the way the real hold's own partial failure gives it back too.
                if let supporting = scriptedSupportingFolders.value[grant], !stillResolves(supporting) {
                    released(url)
                    return false
                }
                held(url)
                return true
            },
            release: { grant in
                if let label = live.label(grant) {
                    released(URL(filePath: label, directoryHint: .isDirectory))
                }
                // Half a worktree's grant is no grant (ADR-011): the real release gives both
                // scopes back in the one call, and the scripted double reports both too.
                if let supporting = scriptedSupportingFolders.value[grant] {
                    released(supporting)
                }
                live.release(grant)
            },
            sweep: { grants in
                if let scripted = sweeps(grants) { return scripted }
                return Set(grants.filter { grant in
                    // Swept already, or never granted — either way nothing above the seam should
                    // keep pointing at it, matching the real sweep.
                    guard let label = live.label(grant) else { return true }
                    // An unplugged drive is not a deleted repository, and probing one would mount
                    // it — the one thing the real sweep checks first that `resolves`/`unresolvable`
                    // cannot express, so it is checked here too rather than only below the seam.
                    guard volumeIsMountedForTesting(label) else { return false }
                    guard stillResolves(URL(filePath: label, directoryHint: .isDirectory)) else { return true }
                    guard let supporting = scriptedSupportingFolders.value[grant] else { return false }
                    return !stillResolves(supporting)
                })
            },
            allStoredGrants: live.allStoredGrants,
            nameTarget: live.nameTarget,
            xcodeProject: live.xcodeProject,
            gitHubOwner: { _ in nil }
        )
    }
}

extension ReviewAdapter {
    /// One state per repository, through both halves of the seam — for the cases that
    /// turn on *which* repository is being read.
    static func perRepository(_ files: @escaping @Sendable (URL) -> [ChangedFile]) -> Self {
        var client = Self()
        client.changedFiles = { review, _, _ in ChangeSet(files: files(try resolvedURL(review))) }
        client.changes = { review, _, _ in
            AsyncStream { continuation in
                do {
                    let url = try resolvedURL(review)
                    continuation.yield(.success(ChangeSet(files: files(url))))
                } catch {
                    continuation.yield(.failure(error))
                }
                continuation.finish()
            }
        }
        return client
    }

    private static func resolvedURL(_ review: ReviewRef) throws -> URL {
        // Resolved through the same store `WorkingTreeGrants.grantForTesting` writes to, so the
        // fixture reaches the same URL the reducer opened. Directory-hinted to match: the store's
        // own `path` is a plain string with no trailing slash, but every fixture URL a test
        // compares this against is built `directoryHint: .isDirectory`, which spells the same
        // folder differently — an ordinary `URL(filePath:)` here would never equal one of those.
        guard case let .workingTree(grant) = review, let entry = GrantStore.entry(for: grant) else {
            throw ReviewError.unsupported(operation: "perRepository fixture", review: review)
        }
        return URL(filePath: entry.path, directoryHint: .isDirectory)
    }
}

extension LaunchFeature.State {
    /// The rows *Your Turn* lists for review requests, after the reviewer's own pull requests.
    var reviewRequestRows: [ChooserGroupRow] {
        yourTurn.filter { if case .request = $0.selection { true } else { false } }
    }
}

extension ReviewRequest {
    /// As the chooser holds it once the host has answered; today's, unless told otherwise.
    func dated(_ ageInDays: Int = 0) -> DatedReviewRequest {
        DatedReviewRequest(request: self, ageInDays: ageInDays)
    }
}

extension DependencyValues {
    /// The clock a review request is dated by, stopped on the day `request` last changed, so it
    /// reads as today in any time zone.
    mutating func answerOnTheDay(of request: ReviewRequest) {
        date = .constant(request.updated)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        self.calendar = calendar
    }
}
