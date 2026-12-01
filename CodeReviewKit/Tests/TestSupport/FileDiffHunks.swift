import Models

/// Duplicated from `ModelsTests/UnifiedDiffTests.swift` — that copy stays private to its own
/// target's tests; this one is `TestSupport`'s for everything else (ADR-001).
public extension FileDiff {
    /// Reads the hunks out of a text diff, or `nil` for a diff that has none to read — a binary
    /// file, a patch the host withheld — so tests can assert on hunks without unwrapping the enum
    /// by hand every time.
    var hunks: [DiffHunk]? {
        switch self {
        case let .text(hunks): hunks
        case .binary, .unavailable: nil
        }
    }
}
