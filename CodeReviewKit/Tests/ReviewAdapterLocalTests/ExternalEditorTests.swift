import CoreServices
import Foundation
import Testing

@testable import ReviewAdapterLocal

/// The launch is LaunchServices and a real Xcode, so what is tested is the event `XedCommand`
/// assembles for it.
@Suite("External editor")
struct ExternalEditorTests {
    @Test("The file is handed over as `xed` hands it over: an odoc event", .tags(.openInEditor))
    func theEventIsTheOneXedSends() throws {
        let file = try makeFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }

        let event = try #require(XedCommand(files: [file], line: nil, project: nil).event())

        #expect(event.eventClass == AEEventClass(kCoreEventClass))
        #expect(event.eventID == AEEventID(kAEOpenDocuments))
    }

    @Test("The document travels as a bookmark, which is what Xcode's handler reads", .tags(.openInEditor))
    func theDocumentIsABookmark() throws {
        let file = try makeFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }

        let event = try #require(XedCommand(files: [file], line: nil, project: nil).event())
        let documents = try #require(event.paramDescriptor(forKeyword: keyDirectObject))
        let document = try #require(documents.atIndex(1))

        #expect(documents.numberOfItems == 1)
        #expect(document.descriptorType == typeBookmarkData)
        // A descriptor of the right type with the wrong bytes would open someone else's file.
        var isStale = false
        let resolved = try URL(resolvingBookmarkData: try #require(document.data), bookmarkDataIsStale: &isStale)
        #expect(resolved.resolvingSymlinksInPath() == file.resolvingSymlinksInPath())
    }

    @Test("Several files produce several bookmarks, in the order they were given", .tags(.openInEditor))
    func severalFilesProduceSeveralBookmarksInOrder() throws {
        let first = try makeFile()
        defer { try? FileManager.default.removeItem(at: first.deletingLastPathComponent()) }
        let second = try makeFile()
        defer { try? FileManager.default.removeItem(at: second.deletingLastPathComponent()) }

        let event = try #require(XedCommand(files: [first, second], line: nil, project: nil).event())
        let documents = try #require(event.paramDescriptor(forKeyword: keyDirectObject))

        #expect(documents.numberOfItems == 2)
        #expect(try resolvedURL(in: documents, at: 1) == first.resolvingSymlinksInPath())
        #expect(try resolvedURL(in: documents, at: 2) == second.resolvingSymlinksInPath())
    }

    @Test("A file that cannot be bookmarked is skipped rather than failing the rest", .tags(.openInEditor))
    func anUnreachableFileIsSkipped() throws {
        let file = try makeFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let missing = URL(filePath: "/nowhere/at/all/missing.swift")

        let event = try #require(XedCommand(files: [missing, file], line: nil, project: nil).event())
        let documents = try #require(event.paramDescriptor(forKeyword: keyDirectObject))

        #expect(documents.numberOfItems == 1)
        #expect(try resolvedURL(in: documents, at: 1) == file.resolvingSymlinksInPath())
    }

    @Test("When no file could be bookmarked there is no event to send", .tags(.openInEditor))
    func noFileBookmarkedSendsNoEvent() {
        // A bookmark is minted against the file system, so a path with nothing at it has none.
        #expect(XedCommand(files: [URL(filePath: "/nowhere/at/all/missing.swift")], line: nil, project: nil).event() == nil)
    }

    @Test("The file travels in the event or in the URL array, never in both", .tags(.openInEditor))
    func theFileIsNamedInOnePlaceOnly() throws {
        let file = try makeFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let event = try #require(XedCommand(files: [file], line: nil, project: nil).event())

        #expect(ExternalEditor.documents(besides: event, for: file).isEmpty)
        #expect(ExternalEditor.documents(besides: nil, for: file) == [file])
    }

    // MARK: - `xed -l -p`: the line and the project, both in the options record

    @Test("The line is a key of the record, as `-l` is", .tags(.openInEditor))
    func theLineTravelsInTheRecord() throws {
        let file = try makeFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }

        let event = try #require(XedCommand(files: [file], line: 42, project: nil).event())
        let options = try #require(event.paramDescriptor(forKeyword: AEKeyword(0x7072_6474)))

        #expect(try #require(options.forKeyword(AEKeyword(0x6C69_6E65))).int32Value == 42)
    }

    @Test("The project is named, as `-p` names it: an absolute path string", .tags(.openInEditor))
    func theProjectTravelsAsAPathString() throws {
        let file = try makeFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let project = URL(filePath: "/tmp/SomeRepo", directoryHint: .isDirectory)

        let event = try #require(XedCommand(files: [file], line: nil, project: project).event())
        let options = try #require(event.paramDescriptor(forKeyword: AEKeyword(0x7072_6474)))
        let sent = try #require(options.forKeyword(AEKeyword(0x776B_7370))).stringValue

        // `/tmp` vs `/private/tmp` would make a raw string comparison flaky.
        #expect(
            URL(filePath: try #require(sent), directoryHint: .isDirectory).resolvingSymlinksInPath()
                == project.resolvingSymlinksInPath()
        )
    }

    @Test("A nil project sends no `wksp` key", .tags(.openInEditor))
    func aNilProjectSendsNoWkspKey() throws {
        let file = try makeFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }

        let event = try #require(XedCommand(files: [file], line: 42, project: nil).event())
        let options = try #require(event.paramDescriptor(forKeyword: AEKeyword(0x7072_6474)))

        #expect(options.forKeyword(AEKeyword(0x776B_7370)) == nil)
    }

    /// `xed` sends `-l` only from 1 up, and a caret at "line 0" is a caret nowhere — but a named
    /// project still opens, so the record survives with only `'wksp'` in it.
    @Test(
        "A line the editor cannot use still leaves the record on when a project is named",
        .tags(.openInEditor),
        arguments: [nil, 0]
    )
    func aRecordWithOnlyTheProject(line: Int?) throws {
        let file = try makeFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let project = URL(filePath: "/tmp/SomeRepo", directoryHint: .isDirectory)

        let event = try #require(XedCommand(files: [file], line: line, project: project).event())
        let options = try #require(event.paramDescriptor(forKeyword: AEKeyword(0x7072_6474)))

        #expect(options.forKeyword(AEKeyword(0x6C69_6E65)) == nil)
        #expect(options.forKeyword(AEKeyword(0x776B_7370)) != nil)
    }

    @Test(
        "Neither a usable line nor a project leaves the whole record off",
        .tags(.openInEditor),
        arguments: [nil, 0]
    )
    func aRecordSayingNothingIsNotSent(line: Int?) throws {
        let file = try makeFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }

        let event = try #require(XedCommand(files: [file], line: line, project: nil).event())

        #expect(event.paramDescriptor(forKeyword: AEKeyword(0x7072_6474)) == nil)
    }
}

/// A real file in its own folder, so removing the parent removes everything the test made.
private func makeFile() throws -> URL {
    let folder = URL.temporaryDirectory
        .appending(path: "CodeReviewTests-editor-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = folder.appending(path: "Main.swift")
    try Data("import AppKit\n".utf8).write(to: file)
    return file
}

/// Resolves the bookmark at `index` in a direct-object list back to the file it names.
/// `sourceLocation` is threaded through so a failure here points at the call site, not this helper.
private func resolvedURL(
    in documents: NSAppleEventDescriptor,
    at index: Int,
    sourceLocation: SourceLocation = #_sourceLocation
) throws -> URL {
    let document = try #require(documents.atIndex(index), sourceLocation: sourceLocation)
    var isStale = false
    return try URL(
        resolvingBookmarkData: try #require(document.data, sourceLocation: sourceLocation),
        bookmarkDataIsStale: &isStale
    )
    .resolvingSymlinksInPath()
}
