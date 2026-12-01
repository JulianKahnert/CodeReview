import ComposableArchitecture
import Foundation
import Models

/// What Claude Code proposed on a pull request, kept until the reviewer judges it or submits the review. Only the
/// words and the anchor are stored: whether it still fits the diff is derived on every read (ADR-014).
struct StoredProposal: Codable, Equatable, Identifiable, Sendable {
    enum Anchor: Codable, Equatable, Sendable {
        case line(Int)
        case file
        case reply(threadID: String)
    }

    let id: String
    let path: String
    var anchor: Anchor
    /// The text of the anchored line as Claude Code read it, which is what keeps the proposal off a
    /// line that now says something else.
    let lineText: String?
    /// How many lines from the anchor a suggestion replaces; `1` for a remark.
    let lineCount: Int
    /// The rows a suggestion replaces, as the review showed them when it was proposed.
    let original: [String]?
    var body: String
    let suggestion: [String]?
    let audience: ReviewThread.Proposal.Audience
    let priority: ReviewThread.Proposal.Priority
    var state: ReviewThread.Proposal.State
    let createdAt: Date
    let head: String?
}

extension SharedKey where Self == FileStorageKey<[String: [StoredProposal]]> {
    /// One file for every review, keyed by the pull request's address: the key writes its file as soon as anything
    /// subscribes to it, so one per review would leave an empty file for each pull request ever opened.
    static var proposals: Self {
        fileStorage(.applicationSupportDirectory.appending(path: "CodeReview/proposals.json"))
    }
}

extension SharedKey where Self == InMemoryKey<Set<String>> {
    /// The proposals whose words are on their way to the host, in every window at once.
    static var postingProposals: Self {
        inMemory("postingProposals")
    }
}

// MARK: - Where a proposal hangs

extension StoredProposal {
    /// The only comparison that decides whether a proposal is still on the line it was written for.
    enum Resolution: Equatable {
        case at(Int)
        /// The same text, found once within `searchRadius` lines of where Claude Code named it.
        case moved(to: Int)
        /// The review shows no row for that line.
        case notShown
        case mismatch(actual: String)
    }

    private static let searchRadius = 20

    /// `file` is the one the proposal is about; `nil` where it has left the review. Surrounding
    /// whitespace is ignored on both sides, because the diff and the checkout may indent alike.
    static func resolve(line: Int, text: String, in file: ChangedFile?) -> Resolution {
        resolve(line: line, text: text, rows: file.map(newSideRows) ?? [:])
    }

    /// `resolve` over rows already built, for a caller that reads them again afterwards.
    static func resolve(line: Int, text: String, rows: [Int: String]) -> Resolution {
        let wanted = text.trimmingCharacters(in: .whitespaces)
        if let actual = rows[line], actual.trimmingCharacters(in: .whitespaces) == wanted {
            return .at(line)
        }
        let nearby = rows.filter { row in
            row.key != line && abs(row.key - line) <= searchRadius
                && row.value.trimmingCharacters(in: .whitespaces) == wanted
        }
        if nearby.count == 1, let moved = nearby.keys.first {
            return .moved(to: moved)
        }
        if let actual = rows[line] {
            return .mismatch(actual: actual)
        }
        return .notShown
    }

    /// `resolve` for a proposal already stored: a row the review does not show is not searched around,
    /// because a narrower read hides the line without moving it.
    static func resolveStored(line: Int, text: String, in file: ChangedFile?) -> Resolution {
        guard let file else { return .notShown }
        return resolveStored(line: line, text: text, rows: newSideRows(of: file))
    }

    private static func resolveStored(line: Int, text: String, rows: [Int: String]) -> Resolution {
        guard rows[line] != nil else { return .notShown }
        return resolve(line: line, text: text, rows: rows)
    }

    /// Every line of the new side the diff shows, by number.
    static func newSideRows(of file: ChangedFile) -> [Int: String] {
        var rows: [Int: String] = [:]
        for hunk in file.hunks {
            for line in hunk.lines {
                if let number = line.newNumber {
                    rows[number] = line.text
                }
            }
        }
        return rows
    }

    /// Where the proposal hangs against the diff as it is now.
    enum Placement: Equatable {
        case line(Int)
        case file
        /// The parent's anchor, because a reply hangs wherever the thread it answers does.
        case reply(ReviewThread.Anchor)
        /// The file left the review, the line no longer fits, or the thread it answers is gone.
        case outdated
    }

    func placement(in files: [ChangedFile], hostThreads: [ReviewThread]) -> Placement {
        guard let file = files.first(where: { $0.path == path }) else { return .outdated }
        switch anchor {
        case let .line(line):
            let rows = Self.newSideRows(of: file)
            switch Self.resolveStored(line: line, text: lineText ?? "", rows: rows) {
            case let .at(resolved), let .moved(to: resolved):
                return stillReplacesOriginal(from: resolved, rows: rows) ? .line(resolved) : .outdated

            case .notShown, .mismatch:
                return .outdated
            }

        case .file:
            return .file

        case let .reply(threadID):
            guard let parent = hostThreads.first(where: { $0.id == threadID }) else { return .outdated }
            return .reply(parent.anchor)
        }
    }

    /// Every row a suggestion replaces still reads as it did when it was proposed; the anchor alone
    /// would let it overwrite lines rewritten since.
    private func stillReplacesOriginal(from line: Int, rows: [Int: String]) -> Bool {
        guard let original else { return true }
        return original.enumerated().allSatisfy { offset, text in
            rows[line + offset]?.trimmingCharacters(in: .whitespaces) == text.trimmingCharacters(in: .whitespaces)
        }
    }

    /// The thread the popover lists for this proposal, and the line it moved to when it no longer
    /// sits where it was stored.
    func thread(in files: [ChangedFile], hostThreads: [ReviewThread]) -> (ReviewThread, movedTo: Int?) {
        let placement = placement(in: files, hostThreads: hostThreads)
        let threadAnchor: ReviewThread.Anchor
        var movedTo: Int?
        switch placement {
        case let .line(line):
            threadAnchor = .line(line, side: .new)
            if case let .line(stored) = anchor, stored != line {
                movedTo = line
            }

        case let .reply(parentAnchor):
            threadAnchor = parentAnchor

        case .file, .outdated:
            // An outdated line keeps its number, so the popover can still say where it was meant.
            if case let .line(stored) = anchor {
                threadAnchor = .line(stored, side: .new)
            } else {
                threadAnchor = .file
            }
        }
        let comment = ReviewThread.Comment(
            id: id,
            author: "Claude",
            body: displayBody,
            createdAt: createdAt,
            proposal: ReviewThread.Proposal(
                audience: audience,
                priority: priority,
                state: state,
                anchorText: lineText,
                original: original
            )
        )
        let thread = ReviewThread(
            id: id,
            path: path,
            anchor: threadAnchor,
            isOutdated: placement == .outdated,
            comments: [comment]
        )
        return (thread, movedTo)
    }

    /// The words, with the replacement under them in the fence GitHub would show it in.
    var displayBody: String {
        guard let suggestion else { return body }
        let block = "```suggestion\n" + suggestion.map { $0 + "\n" }.joined() + "```"
        return body.isEmpty ? block : "\(body)\n\n\(block)"
    }

    /// What posting this proposal writes to the pending review, or `nil` where it no longer fits
    /// the diff it would be posted against.
    func annotation(at placement: Placement) -> Annotation? {
        switch (anchor, placement) {
        case let (.line, .line(line)):
            let replacement = suggestion.map { replacement in
                Annotation.Suggestion(lines: line..<line + lineCount, original: original ?? [], replacement: replacement)
            }
            return Annotation(path: path, target: .newThread(line: line), text: body, suggestion: replacement)

        case (.file, .file):
            return Annotation(path: path, target: .wholeFile, text: body)

        case let (.reply(threadID), .reply):
            return Annotation(path: path, target: .reply(threadID: threadID), text: body)

        default:
            return nil
        }
    }
}
