import CoreServices
import Foundation
import Models

/// When a working-tree review is re-read: FSEvents on the repository root, coalesced.
///
/// Not part of any git implementation — a file system event is not a git call — so it sits beside
/// the seam rather than below it (ADR-007).
enum WorkingTreeWatcher {
    /// Long enough that a `git checkout` or a formatter run over the whole tree settles
    /// into a single re-read, short enough that saving one file still feels immediate.
    private static let coalescingWindow = Duration.milliseconds(200)

    /// FSEvents does a first coalescing pass of its own before it ever wakes this
    /// process, which is cheaper than doing it all in `coalescingWindow`.
    private static let streamLatency: CFTimeInterval = 0.1

    /// The watching half, with the read it triggers handed in: what a change *is* belongs to the
    /// implementation of the seam, what makes it worth re-reading belongs here.
    static func watchedChanges(
        in repository: URL,
        reading read: @escaping @Sendable () async throws -> ChangeSet
    ) -> AsyncStream<Result<ChangeSet, any Error>> {
        let trigger = ChangeTrigger()
        let stopWatching = watch(repository, firing: trigger)
        return ChangeStream.changes(
            on: trigger,
            debounce: coalescingWindow,
            teardown: stopWatching,
            reading: read
        )
    }

    /// One recursive FSEvents stream on the repository root, which covers `.git` as
    /// well — so a commit, a stash, a branch switch or a rebase arrives exactly the way
    /// a one-line edit does, and there is deliberately no second watcher for `.git`.
    ///
    /// Returns the teardown, which the sequence runs when its consumer goes away.
    /// Internal rather than private so a test can prove the retained trigger is
    /// released again.
    static func watch(_ repository: URL, firing trigger: ChangeTrigger) -> @Sendable () -> Void {
        let callback: FSEventStreamCallback = { _, info, _, _, _, _ in
            guard let info else { return }
            Unmanaged<ChangeTrigger>.fromOpaque(info).takeUnretainedValue().fire()
        }
        // Handed to C, so ARC cannot see the reference: balanced by the `release()` in
        // the teardown below. `nonisolated(unsafe)` because the two pointers here are a
        // C API's handles — only the teardown reads them, and it runs exactly once.
        nonisolated(unsafe) let info = Unmanaged.passRetained(trigger).toOpaque()
        var context = FSEventStreamContext(
            version: 0,
            info: info,
            retain: nil,
            release: nil,
            copyDescription: nil
        )
        // FSEvents reports resolved paths, and a root reached through a symlink —
        // `/tmp`, an automounted volume — would never match what it delivers.
        let root = repository.resolvingSymlinksInPath().path(percentEncoded: false)

        guard let created = FSEventStreamCreate(
            kCFAllocatorDefault,
            callback,
            &context,
            [root] as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            streamLatency,
            // `WatchRoot` so the repository being moved or deleted is reported too;
            // `NoDefer` so the first event after an idle spell arrives at once.
            FSEventStreamCreateFlags(kFSEventStreamCreateFlagWatchRoot | kFSEventStreamCreateFlagNoDefer)
        ) else {
            Unmanaged<ChangeTrigger>.fromOpaque(info).release()
            return {}
        }

        nonisolated(unsafe) let stream = created
        let queue = DispatchQueue(label: "de.JulianKahnert.CodeReview.repository-watcher")
        FSEventStreamSetDispatchQueue(stream, queue)
        FSEventStreamStart(stream)

        return {
            // Invalidating before the release is what makes the release safe: no
            // callback can run afterwards, so none can reach a freed trigger.
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            Unmanaged<ChangeTrigger>.fromOpaque(info).release()
        }
    }
}
