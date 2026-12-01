import Foundation
import Testing

@Suite("Fetched references")
struct FetchedReferencesTests {
    @Test("An image is fetched")
    func imageIsFetched() throws {
        let directory = try makeDirectory(["fetched.png": Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00])])

        #expect(FetchedReferences.unfetched(in: directory).isEmpty)
    }

    @Test("A Git LFS pointer is not")
    func pointerIsNotFetched() throws {
        let pointer = """
            version https://git-lfs.github.com/spec/v1
            oid sha256:8a1f4e1b2c3d4e5f60718293a4b5c6d7e8f9012345678
            size 131
            """
        let directory = try makeDirectory(["unfetched.png": Data(pointer.utf8)])

        #expect(FetchedReferences.unfetched(in: directory).map(\.lastPathComponent) == ["unfetched.png"])
    }

    @Test("A nested pointer is found too")
    func nestedPointerIsFound() throws {
        let directory = try makeDirectory(["Suite/unfetched.png": Data("version https://git-lfs.github.com/spec/v1\n".utf8)])

        #expect(FetchedReferences.unfetched(in: directory).count == 1)
    }

    private func makeDirectory(_ files: [String: Data]) throws -> URL {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        for (path, contents) in files {
            let file = directory.appending(path: path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try contents.write(to: file)
        }
        return directory
    }
}
