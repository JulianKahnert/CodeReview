import Foundation
import Testing

@testable import Git2

/// The pairing git cannot make in place. What is under test is both halves of the claim: that it
/// applies git's own similarity rule, and that it does so without writing anything anywhere.
@Suite("Git2 rename finder")
struct Git2RenameFinderTests {
    private func lines(_ prefix: String, _ count: Int = 20) -> Data {
        Data((1...count).map { "\(prefix) \($0)" }.joined(separator: "\n").utf8) + Data("\n".utf8)
    }

    @Test("Identical content pairs as a rename that shows nothing")
    func pureMove() throws {
        let finder = try Git2RenameFinder()
        try finder.addSource(lines("shared"), at: "notes/client.md")
        try finder.addTarget(lines("shared"), at: "docs/client.md")

        let renames = try finder.renames(contextLines: 3)
        #expect(renames.map(\.from) == ["notes/client.md"])
        #expect(renames.map(\.to) == ["docs/client.md"])
        // Nothing moved but the path, so there is nothing for the review to show — the same
        // hunkless shape a staged R100 has.
        #expect(renames.first?.patch.isEmpty == true)
    }

    @Test("A binary file that only moved shows nothing either")
    func pureBinaryMove() throws {
        let bytes = Data((0...255).map { UInt8($0) } + (0...255).map { UInt8($0) })
        let finder = try Git2RenameFinder()
        try finder.addSource(bytes, at: "assets/icon.bin")
        try finder.addTarget(bytes, at: "images/icon.bin")

        // Without the identical-content shortcut libgit2 would announce "Binary files … differ"
        // about two sides that do not differ, and the move would render as an unreadable blob.
        #expect(try finder.renames(contextLines: 3).first?.patch.isEmpty == true)
    }

    @Test("A move with an edit pairs, and carries only the edit")
    func moveWithEdits() throws {
        let original = (1...20).map { "line \($0)" }
        let edited = original.dropLast() + ["line twenty CHANGED"]
        let finder = try Git2RenameFinder()
        try finder.addSource(Data((original.joined(separator: "\n") + "\n").utf8), at: "notes/client.md")
        try finder.addTarget(Data((edited.joined(separator: "\n") + "\n").utf8), at: "docs/client.md")

        let rename = try #require(try finder.renames(contextLines: 3).first)
        #expect(rename.from == "notes/client.md")
        #expect(rename.patch.contains("-line 20\n+line twenty CHANGED"))
        // Only the edit: the nineteen lines that did not move are not in the patch as additions.
        #expect(rename.patch.contains("+line 1\n") == false)
    }

    @Test("Content rewritten past git's threshold does not pair at all")
    func beyondRecognition() throws {
        let finder = try Git2RenameFinder()
        try finder.addSource(lines("one"), at: "a/one.md")
        try finder.addTarget(lines("utterly different"), at: "b/one.md")

        #expect(try finder.renames(contextLines: 3).isEmpty)
    }

    @Test("The better of two candidates is the one that pairs")
    func picksTheBestCandidate() throws {
        let finder = try Git2RenameFinder()
        try finder.addSource(lines("shared"), at: "a/one.md")
        try finder.addTarget(lines("utterly different"), at: "b/one.md")
        try finder.addTarget(lines("shared"), at: "b/two.md")

        #expect(try finder.renames(contextLines: 3).map(\.to) == ["b/two.md"])
    }

    @Test("Everything it writes stays in the memory store")
    func objectsStayInMemory() throws {
        let finder = try Git2RenameFinder()
        #expect(finder.storedObjectCount == 0)

        try finder.addSource(lines("shared"), at: "notes/client.md")
        try finder.addTarget(lines("shared"), at: "docs/client.md")
        #expect(finder.storedObjectCount == 1, "identical content is one blob, not two")

        _ = try finder.renames(contextLines: 3)
        // The blob plus the trees the two sides were written as. That they are counted *here* is
        // the point: they exist in an object database no repository is behind, so the repository
        // under review cannot gain a loose object because a move was rendered.
        #expect(finder.storedObjectCount > 1)
    }

    @Test("A finder with nothing on either side finds nothing")
    func empty() throws {
        #expect(try Git2RenameFinder().renames(contextLines: 3).isEmpty)
    }

    @Test("An empty file that moved pairs like any other")
    func emptyFileMove() throws {
        let finder = try Git2RenameFinder()
        // What `mv empty.txt other/` leaves behind, and the one shape whose bytes have no base
        // address at all — libgit2 must be handed a pointer it may read nothing from, never a
        // null it would take for "no content given".
        try finder.addSource(Data(), at: "empty.txt")
        try finder.addTarget(Data(), at: "other/empty.txt")

        let renames = try finder.renames(contextLines: 3)
        #expect(renames.map(\.from) == ["empty.txt"])
        #expect(renames.map(\.to) == ["other/empty.txt"])
        #expect(renames.first?.patch.isEmpty == true)
    }
}
