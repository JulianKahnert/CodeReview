import Foundation
import Models
import Testing

@testable import ReviewAdapterLocal

/// The DerivedData scan behind finding the project `o` names: `info.plist` names the workspace,
/// `SourcePackages/workspace-state.json` says which local packages it resolved.
@Suite("Xcode project finder")
struct XcodeProjectFinderTests {
    @Test("The workspace that consumes the repository as a local package is found", .tags(.xcodeProjectDiscovery))
    func findsTheConsumingWorkspace() throws {
        let derivedData = try makeDerivedData()
        defer { try? FileManager.default.removeItem(at: derivedData) }
        let repository = URL(filePath: "/Users/example/projects/packages/notes-kit")
        try addEntry(
            in: derivedData,
            name: "App-aaaa",
            workspace: "/Users/example/projects/app/App.xcworkspace",
            opened: Date(timeIntervalSince1970: 100),
            localPackages: [repository.path()]
        )

        let found = XcodeProjectFinder.consumer(of: repository, in: derivedData)

        #expect(found == URL(filePath: "/Users/example/projects/app/App.xcworkspace"))
    }

    @Test("Of several consumers, the most recently opened wins", .tags(.xcodeProjectDiscovery))
    func theNewestConsumerWins() throws {
        let derivedData = try makeDerivedData()
        defer { try? FileManager.default.removeItem(at: derivedData) }
        let repository = URL(filePath: "/Users/example/projects/packages/notes-kit")
        try addEntry(
            in: derivedData,
            name: "App-old",
            workspace: "/Users/example/old/App.xcworkspace",
            opened: Date(timeIntervalSince1970: 100),
            localPackages: [repository.path()]
        )
        try addEntry(
            in: derivedData,
            name: "App-new",
            workspace: "/Users/example/new/App.xcworkspace",
            opened: Date(timeIntervalSince1970: 200),
            localPackages: [repository.path()]
        )

        let found = XcodeProjectFinder.consumer(of: repository, in: derivedData)

        #expect(found == URL(filePath: "/Users/example/new/App.xcworkspace"))
    }

    @Test("An entry with no package state is skipped, not tripped over", .tags(.xcodeProjectDiscovery))
    func anEntryWithoutPackageStateIsSkipped() throws {
        let derivedData = try makeDerivedData()
        defer { try? FileManager.default.removeItem(at: derivedData) }
        let repository = URL(filePath: "/Users/example/projects/packages/notes-kit")
        // The shapes DerivedData really holds beside workspace entries: a bare folder, and an
        // entry whose SourcePackages never materialised.
        try FileManager.default.createDirectory(
            at: derivedData.appending(path: "ModuleCache.noindex"), withIntermediateDirectories: true
        )
        try addEntry(
            in: derivedData,
            name: "App-stateless",
            workspace: "/Users/example/other/App.xcworkspace",
            opened: Date(timeIntervalSince1970: 300),
            localPackages: nil
        )
        try addEntry(
            in: derivedData,
            name: "App-aaaa",
            workspace: "/Users/example/projects/app/App.xcworkspace",
            opened: Date(timeIntervalSince1970: 100),
            localPackages: [repository.path()]
        )

        let found = XcodeProjectFinder.consumer(of: repository, in: derivedData)

        #expect(found == URL(filePath: "/Users/example/projects/app/App.xcworkspace"))
    }

    @Test("A remote dependency whose location matches by text is no consumer", .tags(.xcodeProjectDiscovery))
    func aRemoteDependencyIsNoConsumer() throws {
        let derivedData = try makeDerivedData()
        defer { try? FileManager.default.removeItem(at: derivedData) }
        let repository = URL(filePath: "/Users/example/projects/packages/notes-kit")
        try addEntry(
            in: derivedData,
            name: "App-remote",
            workspace: "/Users/example/projects/app/App.xcworkspace",
            opened: Date(timeIntervalSince1970: 100),
            localPackages: [],
            remotePackages: [repository.path()]
        )

        #expect(XcodeProjectFinder.consumer(of: repository, in: derivedData) == nil)
    }

    @Test("A repository nothing consumes answers nil, which is the default staying in charge", .tags(.xcodeProjectDiscovery))
    func nothingFoundAnswersNil() throws {
        let derivedData = try makeDerivedData()
        defer { try? FileManager.default.removeItem(at: derivedData) }
        try addEntry(
            in: derivedData,
            name: "App-other",
            workspace: "/Users/example/app/App.xcworkspace",
            opened: Date(timeIntervalSince1970: 100),
            localPackages: ["/Users/example/some/other-package"]
        )

        #expect(XcodeProjectFinder.consumer(
            of: URL(filePath: "/Users/example/projects/packages/notes-kit"),
            in: derivedData
        ) == nil)
    }

    @Test("The match is by canonical path: a trailing slash does not hide the consumer", .tags(.xcodeProjectDiscovery))
    func theMatchIsCanonical() throws {
        let derivedData = try makeDerivedData()
        defer { try? FileManager.default.removeItem(at: derivedData) }
        try addEntry(
            in: derivedData,
            name: "App-aaaa",
            workspace: "/Users/example/projects/app/App.xcworkspace",
            opened: Date(timeIntervalSince1970: 100),
            localPackages: ["/Users/example/projects/packages/notes-kit/"]
        )

        let found = XcodeProjectFinder.consumer(
            of: URL(filePath: "/Users/example/projects/packages/notes-kit", directoryHint: .isDirectory),
            in: derivedData
        )

        #expect(found == URL(filePath: "/Users/example/projects/app/App.xcworkspace"))
    }

    @Test("The live client round-trips its own grant: granted, then found through it", .tags(.xcodeProjectDiscovery))
    func theLiveClientRoundTripsItsGrant() throws {
        let derivedData = try makeDerivedData()
        defer { try? FileManager.default.removeItem(at: derivedData) }
        let repository = URL(filePath: "/Users/example/projects/packages/notes-kit")
        try addEntry(
            in: derivedData,
            name: "App-aaaa",
            workspace: "/Users/example/projects/app/App.xcworkspace",
            opened: Date(timeIntervalSince1970: 100),
            localPackages: [repository.path()]
        )

        let grant = WorkingTreeGrants.grantForTesting(derivedData)
        let found = XcodeProjectFinder.liveValue.find(repository, grant)

        #expect(found == URL(filePath: "/Users/example/projects/app/App.xcworkspace"))
    }

    // MARK: - The fixture: a DerivedData tree of this machine's own shape

    private func makeDerivedData() throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "derived-data-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// One `<Name>-<hash>` entry as Xcode writes it: `info.plist` beside `SourcePackages/`.
    /// `localPackages: nil` leaves the entry without any `workspace-state.json` at all.
    private func addEntry(
        in derivedData: URL,
        name: String,
        workspace: String,
        opened: Date,
        localPackages: [String]?,
        remotePackages: [String] = []
    ) throws {
        let entry = derivedData.appending(path: name)
        try FileManager.default.createDirectory(at: entry, withIntermediateDirectories: true)
        let info: [String: Any] = ["WorkspacePath": workspace, "LastAccessedDate": opened]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: entry.appending(path: "info.plist"))
        guard let localPackages else { return }

        let dependencies: [[String: Any]] = localPackages.map { path in
            ["packageRef": ["identity": "x", "kind": "fileSystem", "location": path, "name": "X"]]
        } + remotePackages.map { location in
            ["packageRef": ["identity": "x", "kind": "remoteSourceControl", "location": location, "name": "X"]]
        }
        let sourcePackages = entry.appending(path: "SourcePackages")
        try FileManager.default.createDirectory(at: sourcePackages, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: ["object": ["dependencies": dependencies]])
            .write(to: sourcePackages.appending(path: "workspace-state.json"))
    }
}
