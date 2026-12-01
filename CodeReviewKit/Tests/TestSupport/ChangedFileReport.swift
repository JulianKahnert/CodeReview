import Foundation
import Models

public extension ChangedFile {
    /// The report `ChangedFileCodableTests` pins and `WorkingTreeFixtureTests` round-trips every
    /// fixture through — the JSON shape the test suite holds itself to now that nothing ships it.
    ///
    /// - Parameter files: What the seam answered with.
    /// - Returns: Pretty-printed JSON with sorted keys and unescaped slashes.
    /// - Throws: Whatever `JSONEncoder` throws.
    static func report(of files: [ChangedFile]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(files)
    }
}

/// Hand-written so the JSON reads like the change itself — `"modified"`, or
/// `{"renamed":{"from":…}}` — instead of synthesis noise like `{"modified":{}}`. Pinned by
/// `ChangedFileCodableTests` (ADR-011).
extension ChangedFile: Codable {
    private enum CodingKeys: String, CodingKey {
        case path, change, diff, isViewed
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            path: container.decode(String.self, forKey: .path),
            change: container.decode(FileChange.self, forKey: .change),
            diff: container.decode(FileDiff.self, forKey: .diff),
            isViewed: container.decode(Bool.self, forKey: .isViewed)
        )
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(path, forKey: .path)
        try container.encode(change, forKey: .change)
        try container.encode(diff, forKey: .diff)
        try container.encode(isViewed, forKey: .isViewed)
    }
}

extension DiffHunk: Codable {
    private enum CodingKeys: String, CodingKey {
        case id, oldStart, oldCount, newStart, newCount, heading, lines, viewedLines, hasIndexResidue,
             isIndexResidue
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try container.decode(Int.self, forKey: .id),
            oldStart: try container.decode(Int.self, forKey: .oldStart),
            oldCount: try container.decode(Int.self, forKey: .oldCount),
            newStart: try container.decode(Int.self, forKey: .newStart),
            newCount: try container.decode(Int.self, forKey: .newCount),
            heading: try container.decode(String.self, forKey: .heading),
            lines: try container.decode([DiffLine].self, forKey: .lines),
            viewedLines: try container.decode([Int].self, forKey: .viewedLines),
            hasIndexResidue: try container.decode(Bool.self, forKey: .hasIndexResidue),
            // Older persisted JSON predates this flag, so a missing key means an ordinary hunk.
            isIndexResidue: try container.decodeIfPresent(Bool.self, forKey: .isIndexResidue) ?? false
        )
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(oldStart, forKey: .oldStart)
        try container.encode(oldCount, forKey: .oldCount)
        try container.encode(newStart, forKey: .newStart)
        try container.encode(newCount, forKey: .newCount)
        try container.encode(heading, forKey: .heading)
        try container.encode(lines, forKey: .lines)
        try container.encode(viewedLines, forKey: .viewedLines)
        try container.encode(hasIndexResidue, forKey: .hasIndexResidue)
        try container.encode(isIndexResidue, forKey: .isIndexResidue)
    }
}

extension DiffLine: Codable {
    private enum CodingKeys: String, CodingKey {
        case id, kind, oldNumber, newNumber, text
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try container.decode(Int.self, forKey: .id),
            kind: try container.decode(Kind.self, forKey: .kind),
            oldNumber: try container.decodeIfPresent(Int.self, forKey: .oldNumber),
            newNumber: try container.decodeIfPresent(Int.self, forKey: .newNumber),
            text: try container.decode(String.self, forKey: .text)
        )
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(kind, forKey: .kind)
        try container.encodeIfPresent(oldNumber, forKey: .oldNumber)
        try container.encodeIfPresent(newNumber, forKey: .newNumber)
        try container.encode(text, forKey: .text)
    }
}

/// The stdlib supplies `init(from:)`/`encode(to:)` for any `RawRepresentable` whose `RawValue` is
/// itself `Codable` — no members needed here.
extension DiffLine.Kind: Codable {}

/// The output is meant to be compared by eye and by `diff`, which makes this encoding an
/// interface, pinned by a unit test.
extension FileChange: Codable {
    private enum PayloadKey: String, CodingKey {
        case renamed
        case copied
    }

    private enum SourceKey: String, CodingKey {
        case from
    }

    public func encode(to encoder: any Encoder) throws {
        switch self {
        case .added, .modified, .deleted:
            var container = encoder.singleValueContainer()
            try container.encode(simpleName)

        case let .renamed(from):
            var container = encoder.container(keyedBy: PayloadKey.self)
            var source = container.nestedContainer(keyedBy: SourceKey.self, forKey: .renamed)
            try source.encode(from, forKey: .from)

        case let .copied(from):
            var container = encoder.container(keyedBy: PayloadKey.self)
            var source = container.nestedContainer(keyedBy: SourceKey.self, forKey: .copied)
            try source.encode(from, forKey: .from)
        }
    }

    public init(from decoder: any Decoder) throws {
        if let name = try? decoder.singleValueContainer().decode(String.self) {
            switch name {
            case "added":
                self = .added

            case "modified":
                self = .modified

            case "deleted":
                self = .deleted

            default:
                throw DecodingError.dataCorrupted(DecodingError.Context(
                    codingPath: decoder.codingPath,
                    debugDescription: "Unknown change ‘\(name)’."
                ))
            }
            return
        }
        let container = try decoder.container(keyedBy: PayloadKey.self)
        if container.contains(.renamed) {
            let source = try container.nestedContainer(keyedBy: SourceKey.self, forKey: .renamed)
            self = .renamed(from: try source.decode(String.self, forKey: .from))
        } else {
            let source = try container.nestedContainer(keyedBy: SourceKey.self, forKey: .copied)
            self = .copied(from: try source.decode(String.self, forKey: .from))
        }
    }

    private var simpleName: String {
        switch self {
        case .added: "added"
        case .modified: "modified"
        case .deleted: "deleted"
        case .renamed, .copied: ""
        }
    }
}

/// `"binary"`, `"unavailable"`, or `{"hunks":[…]}` — same reasoning as `FileChange`.
extension FileDiff: Codable {
    private enum PayloadKey: String, CodingKey {
        case hunks
    }

    public func encode(to encoder: any Encoder) throws {
        switch self {
        case .binary, .unavailable:
            var container = encoder.singleValueContainer()
            try container.encode(name)

        case let .text(hunks):
            var container = encoder.container(keyedBy: PayloadKey.self)
            try container.encode(hunks, forKey: .hunks)
        }
    }

    public init(from decoder: any Decoder) throws {
        if let name = try? decoder.singleValueContainer().decode(String.self) {
            switch name {
            case "binary":
                self = .binary

            case "unavailable":
                self = .unavailable

            default:
                throw DecodingError.dataCorrupted(DecodingError.Context(
                    codingPath: decoder.codingPath,
                    debugDescription: "Unknown diff ‘\(name)’."
                ))
            }
            return
        }
        let container = try decoder.container(keyedBy: PayloadKey.self)
        self = .text(try container.decode([DiffHunk].self, forKey: .hunks))
    }

    private var name: String {
        switch self {
        case .binary: "binary"
        case .unavailable: "unavailable"
        case .text: ""
        }
    }
}
