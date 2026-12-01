import Foundation
import Testing

/// Fails a snapshot suite with the one line that fixes it, before `SnapshotTesting` gets to
/// abort the whole run.
///
/// Every reference image is a Git LFS object, so a checkout without `git lfs pull` holds a
/// 131-byte pointer file where the PNG should be. The library loads one as an image, gets
/// `nil` and force-unwraps — a `Fatal error` in *its* source that names nothing of this repo.
struct FetchedReferences: SuiteTrait, TestTrait {
    var isRecursive: Bool { true }

    func prepare(for test: Test) throws {
        guard let unfetched = Self.unfetchedReferences.first else { return }
        throw Unfetched(count: Self.unfetchedReferences.count, first: unfetched)
    }

    struct Unfetched: Error, CustomStringConvertible {
        let count: Int
        let first: URL

        var description: String {
            """
            \(count) snapshot reference image(s) are Git LFS pointers rather than images, \
            starting with \(first.lastPathComponent). Run `git lfs install && git lfs pull` in the \
            repository root, then run the tests again — `pull` alone is a no-op where the filter \
            was never installed for this clone.
            """
        }
    }

    /// Scanned once per run: every suite carrying this trait asks per test case.
    private static let unfetchedReferences = unfetched(
        in: URL(filePath: #filePath).deletingLastPathComponent().appending(path: "__Snapshots__")
    )

    static func unfetched(in directory: URL) -> [URL] {
        let contents = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil)
        return (contents?.compactMap { $0 as? URL } ?? [])
            .filter { $0.pathExtension == "png" && !isImage($0) }
            .sorted { $0.path < $1.path }
    }

    private static func isImage(_ url: URL) -> Bool {
        let signature = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        return (try? handle.read(upToCount: signature.count)) == signature
    }
}

extension Trait where Self == FetchedReferences {
    static var fetchedReferences: Self { Self() }
}
