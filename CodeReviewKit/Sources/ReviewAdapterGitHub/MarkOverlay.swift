import Foundation
import Models

/// The part of a pull request's marks GitHub cannot hold, for the length of a session.
///
/// GitHub's Viewed state is per *file*, and a mark here reaches down to a single change line
/// (ADR-009). The seam persists what its store can hold — the index held regions, GitHub holds files
/// — so every mark finer than a file lives here, and the file flips on GitHub the moment its last
/// change line is credited (ADR-009).
///
/// Stamped with the head commit *and* the resolution the marks were recorded against, which is what
/// makes a stale mark impossible rather than merely unlikely: a tick on a line that no longer holds
/// that position must not survive into the diff that replaced it.
actor MarkOverlay {
    static let shared = MarkOverlay()

    private struct Key: Hashable {
        let pullRequest: URL
        let path: String
    }

    private struct Entry {
        var head: String
        var resolution: Resolution
        var lines: [DiffHunk.ID: Set<DiffLine.ID>]
    }

    /// The hunk boundaries a file resolved into — what its positional ids are positions *in*. A hunk
    /// id, and a line id inside it, renumbers whenever the diff is re-cut, which a range flip and a
    /// context step both do at an unchanged head (ADR-003): the head alone cannot see either.
    struct Resolution: Hashable, Sendable {
        private let boundaries: [Boundary]

        private struct Boundary: Hashable, Sendable {
            let oldStart: Int
            let oldCount: Int
            let newStart: Int
            let newCount: Int
        }

        init(of file: ChangedFile) {
            boundaries = file.hunks.map {
                Boundary(oldStart: $0.oldStart, oldCount: $0.oldCount, newStart: $0.newStart, newCount: $0.newCount)
            }
        }
    }

    private var entries: [Key: Entry] = [:]

    /// What is marked in this session, and nothing that was marked against another head or another
    /// resolution: either drops the entry as it is read, so nothing has to remember to clean up after
    /// a push, a range flip or a context change. Losing an in-session mark is the honest degradation —
    /// attaching it to whatever line now holds that position is not.
    func marks(
        of path: String,
        in pullRequest: URL,
        at head: String,
        resolution: Resolution
    ) -> [DiffHunk.ID: Set<DiffLine.ID>] {
        let key = Key(pullRequest: pullRequest, path: path)
        guard let entry = entries[key] else { return [:] }
        guard entry.head == head, entry.resolution == resolution else {
            entries[key] = nil
            return [:]
        }
        return entry.lines
    }

    /// Records the whole set for a path and answers with what it replaced — which is what a refused
    /// mutation is rolled back to, so a checkbox never claims what the host did not take
    /// (ADR-009).
    @discardableResult
    func record(
        _ lines: [DiffHunk.ID: Set<DiffLine.ID>],
        of path: String,
        in pullRequest: URL,
        at head: String,
        resolution: Resolution
    ) -> [DiffHunk.ID: Set<DiffLine.ID>] {
        let key = Key(pullRequest: pullRequest, path: path)
        let previous = marks(of: path, in: pullRequest, at: head, resolution: resolution)
        // A hunk credited with nothing is not a mark, and an entry of those would read as one.
        let credited = lines.filter { !$0.value.isEmpty }
        if credited.isEmpty {
            entries[key] = nil
        } else {
            entries[key] = Entry(head: head, resolution: resolution, lines: credited)
        }
        return previous
    }

    /// Drops a path's credit where the host's word outranks the session's: the whole file credited
    /// here while GitHub does not hold it ticked (ADR-009).
    func clear(_ path: String, in pullRequest: URL) {
        entries[Key(pullRequest: pullRequest, path: path)] = nil
    }

    /// Only the tests need this: a session's overlay is per process and outlives every read.
    func removeAll() {
        entries.removeAll()
    }
}
