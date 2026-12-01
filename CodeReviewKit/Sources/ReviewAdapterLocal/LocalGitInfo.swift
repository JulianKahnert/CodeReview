import Dependencies
import Foundation
import Models

extension LocalGitInfo: DependencyKey {
    public static let liveValue = Self(
        remoteURL: { named, directory in try await LibGit2.remoteURL(named: named, in: directory) },
        currentBranch: { directory in try await LibGit2.currentBranch(in: directory) }
    )
}
