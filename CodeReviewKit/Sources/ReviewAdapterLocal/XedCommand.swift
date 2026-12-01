import CoreServices
import Foundation

/// Turns `xed`'s event-relevant inputs into the `'aevt'`/`'odoc'` event it sends — nothing else.
/// Discovering Xcode, the `OpenConfiguration`, and the launch stay in ``ExternalEditor``.
struct XedCommand: Sendable {
    var files: [URL]
    var line: Int?
    var project: URL?

    /// The event, or `nil` when not one file could be bookmarked — the caller falls back to a
    /// plain open of the file URL.
    func event() -> NSAppleEventDescriptor? {
        let documents = NSAppleEventDescriptor.list()
        for file in files {
            guard let bookmark = try? file.bookmarkData(options: .minimalBookmark),
                  let document = NSAppleEventDescriptor(descriptorType: typeBookmarkData, data: bookmark)
            else { continue }
            // Index 0 appends, which is how `xed` spells it.
            documents.insert(document, at: 0)
        }
        guard documents.numberOfItems >= 1 else { return nil }

        let event = NSAppleEventDescriptor(
            eventClass: AEEventClass(kCoreEventClass),
            eventID: AEEventID(kAEOpenDocuments),
            targetDescriptor: nil,
            returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID)
        )
        event.setParam(documents, forKeyword: keyDirectObject)

        let options = NSAppleEventDescriptor.record()
        if let line, line >= 1 {
            options.setDescriptor(NSAppleEventDescriptor(int32: Int32(clamping: line)), forKeyword: Self.lineKeyword)
        }
        if let project {
            // An absolute path string, not a bookmark or a URL — Xcode resolves it itself.
            options.setDescriptor(
                NSAppleEventDescriptor(string: project.path(percentEncoded: false)),
                forKeyword: Self.projectKeyword
            )
        }
        // Left off when empty rather than sent saying nothing.
        if options.numberOfItems >= 1 {
            event.setParam(options, forKeyword: Self.optionsKeyword)
        }
        return event
    }

    /// In no public SDK: read out of `xed` itself.
    private static let optionsKeyword = AEKeyword(0x7072_6474)
    private static let lineKeyword = AEKeyword(0x6C69_6E65)
    private static let projectKeyword = AEKeyword(0x776B_7370)
}
