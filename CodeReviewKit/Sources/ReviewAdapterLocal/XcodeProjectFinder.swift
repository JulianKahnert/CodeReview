import Dependencies
import Foundation
import Models

extension XcodeProjectFinder: DependencyKey {
    public static let liveValue = Self(
        find: { repository, derivedData in
            guard let bookmark = GrantStore.entry(for: derivedData)?.bookmark,
                  let folder = SecurityScope.resolve(bookmark) else { return nil }
            SecurityScope.take(folder)
            defer { SecurityScope.give(folder) }
            return consumer(of: repository, in: folder)
        }
    )

    /// The scan itself, apart from the scope so the tests reach it against a fixture tree.
    static func consumer(of repository: URL, in derivedData: URL) -> URL? {
        let key = repository.canonicalPath
        let entries = (try? FileManager.default.contentsOfDirectory(
            at: derivedData, includingPropertiesForKeys: nil
        )) ?? []
        return entries
            .compactMap(WorkspaceRecord.init)
            .filter { $0.consumedPackages.contains(key) }
            .max { $0.opened < $1.opened }?
            .workspace
    }
}

/// One `<Name>-<hash>` entry of DerivedData. Both files are Xcode's own bookkeeping, read out of
/// this machine rather than any header — the same standing `XedCommand`'s keywords have.
private struct WorkspaceRecord {
    let workspace: URL
    let opened: Date
    let consumedPackages: [String]

    init?(entry: URL) {
        guard let info = try? Data(contentsOf: entry.appending(path: "info.plist")),
              let plist = (try? PropertyListSerialization.propertyList(from: info, format: nil))
                  as? [String: Any],
              let workspacePath = plist["WorkspacePath"] as? String,
              let state = try? Data(contentsOf: entry.appending(
                  path: "SourcePackages/workspace-state.json"
              )),
              let packages = try? JSONDecoder().decode(WorkspaceState.self, from: state)
        else { return nil }
        workspace = URL(filePath: workspacePath)
        opened = plist["LastAccessedDate"] as? Date ?? .distantPast
        consumedPackages = packages.object.dependencies
            .map(\.packageRef)
            .filter { $0.kind == "fileSystem" }
            .map { URL(filePath: $0.location).canonicalPath }
    }
}

/// The corner of SwiftPM's `workspace-state.json` the scan reads: which packages resolved, and how
/// each is reached — a local one is `"kind": "fileSystem"` with an absolute path as its location.
private struct WorkspaceState: Decodable {
    struct Object: Decodable { let dependencies: [Dependency] }
    struct Dependency: Decodable { let packageRef: PackageRef }
    struct PackageRef: Decodable {
        let kind: String
        let location: String
    }

    let object: Object
}
