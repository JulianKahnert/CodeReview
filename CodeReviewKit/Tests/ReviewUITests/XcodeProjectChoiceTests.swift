import ComposableArchitecture
import DependenciesTestSupport
import Foundation
import Models
import ReviewAdapterDemo
import ReviewAdapterLocal
import Testing

@testable import ReviewUI

/// Which project `o` hands to Xcode beside the file, for a repository Xcode will not open on its
/// own — a package an app's workspace already has open by path.
///
/// `.dependencies` for `AppFeatureTests`' reason: the Xcode-project choice now lives in the same
/// grant store `AppFeatureTests` quarantines (ADR-011), one for the whole process under test.
/// `.serialized` for the same reason again, one seam lower: `DemoRepository.mixedChanges` names
/// one `GrantID` for the whole process too (ADR-005), and more than one of this suite's cases
/// names an Xcode project against it — concurrently, two would race each other's write.
@Suite("Xcode project choice", .dependencies, .serialized)
@MainActor
struct XcodeProjectChoiceTests {
    /// Outside any temporary directory on purpose: resolving symlinks on a path that exists would
    /// answer `/private/…` and the assertions would be about the file system rather than the map.
    nonisolated private static let workspace = URL(filePath: "/Users/example/App/App.xcworkspace")

    @Test("The project the reviewer named is the one o hands over", .tags(.xcodeProjectChoice))
    func oNamesTheChosenProject() async throws {
        registerDemoRepositoriesForTesting()
        let opened = LockIsolated<[URL]>([])
        let store = TestStore(initialState: .loaded(.mixedChanges)) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .libGit2
            $0.workingTreeGrants = .liveValue
            $0.externalEditor.open = { _, _, project in opened.withValue { $0.append(project) } }
        }
        store.exhaustivity = .off

        await store.send(.xcodeProjectChosen(Self.workspace))
        await store.press(settling: .o)

        opened.withValue { #expect($0 == [Self.workspace]) }
    }

    @Test("Naming the repository itself goes back to opening it on its own", .tags(.xcodeProjectChoice))
    func namingTheRepositoryClearsTheChoice() async throws {
        registerDemoRepositoriesForTesting()
        let opened = LockIsolated<[URL]>([])
        let store = TestStore(initialState: .loaded(.mixedChanges)) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .libGit2
            $0.workingTreeGrants = .liveValue
            $0.externalEditor.open = { _, _, project in opened.withValue { $0.append(project) } }
        }
        store.exhaustivity = .off

        await store.send(.xcodeProjectChosen(Self.workspace))
        await store.send(.xcodeProjectChosen(DemoRepository.mixedChanges.url))
        await store.press(settling: .o)

        opened.withValue { #expect($0 == [DemoRepository.mixedChanges.url]) }
    }

    @Test("The choice belongs to the repository it was made in, not to the app", .tags(.xcodeProjectChoice))
    func theChoiceIsPerRepository() async throws {
        registerDemoRepositoriesForTesting()
        // A project named for a different repository's grant — `nameTarget` reaches only the
        // entity it was given, so this must leave `.mixedChanges`'s own choice untouched.
        let otherRepository = URL(filePath: "/demo/someOtherRepository", directoryHint: .isDirectory)
        WorkingTreeGrants.liveValue.nameTarget(WorkingTreeGrants.grantForTesting(otherRepository), Self.workspace)
        let opened = LockIsolated<[URL]>([])
        let store = TestStore(initialState: .loaded(.mixedChanges)) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .libGit2
            $0.externalEditor.open = { _, _, project in opened.withValue { $0.append(project) } }
        }
        store.exhaustivity = .off

        await store.press(settling: .o)

        opened.withValue { #expect($0 == [DemoRepository.mixedChanges.url]) }
    }

    @Test("The menu item only asks; running the panel is the shell's", .tags(.xcodeProjectChoice))
    func theMenuItemAsksForThePanel() async throws {
        let store = TestStore(initialState: .loaded(.mixedChanges)) { ReviewFeature() }
        store.exhaustivity = .off

        await store.send(.xcodeProjectRequested)

        #expect(store.state.xcodeProjectPanelRequests == 1)
    }

    @Test("What the finder finds is what o hands over, where nothing was chosen", .tags(.xcodeProjectDiscovery))
    func oNamesTheFoundProject() async throws {
        registerDemoRepositoriesForTesting()
        @Shared(.appStorage(SettingsFeature.derivedDataGrantKey)) var derivedDataGrant: GrantID?
        $derivedDataGrant.withLock { $0 = GrantID() }
        let searched = LockIsolated<[String]>([])
        let opened = LockIsolated<[URL]>([])
        let store = TestStore(initialState: .loaded(.mixedChanges)) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .libGit2
            $0.externalEditor.open = { _, _, project in opened.withValue { $0.append(project) } }
            $0.xcodeProjectFinder.find = { repository, _ in
                searched.withValue { $0.append(repository.path()) }
                return Self.workspace
            }
        }
        store.exhaustivity = .off

        await store.press(settling: .o)

        searched.withValue { #expect($0 == [DemoRepository.mixedChanges.url.path()]) }
        opened.withValue { #expect($0 == [Self.workspace]) }
    }

    @Test("A project the reviewer named is not even searched past", .tags(.xcodeProjectDiscovery))
    func theChosenProjectBeatsTheFoundOne() async throws {
        registerDemoRepositoriesForTesting()
        @Shared(.appStorage(SettingsFeature.derivedDataGrantKey)) var derivedDataGrant: GrantID?
        $derivedDataGrant.withLock { $0 = GrantID() }
        let chosen = URL(filePath: "/Users/example/Chosen/Chosen.xcodeproj")
        let opened = LockIsolated<[URL]>([])
        // The finder stays unimplemented: a named project answers without any scan at all.
        let store = TestStore(initialState: .loaded(.mixedChanges)) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .libGit2
            $0.workingTreeGrants = .liveValue
            $0.externalEditor.open = { _, _, project in opened.withValue { $0.append(project) } }
        }
        store.exhaustivity = .off

        await store.send(.xcodeProjectChosen(chosen))
        await store.press(settling: .o)

        opened.withValue { #expect($0 == [chosen]) }
    }

    @Test("Naming the repository itself returns to the found project, not past it", .tags(.xcodeProjectDiscovery))
    func namingTheRepositoryReturnsToTheFoundProject() async throws {
        registerDemoRepositoriesForTesting()
        @Shared(.appStorage(SettingsFeature.derivedDataGrantKey)) var derivedDataGrant: GrantID?
        $derivedDataGrant.withLock { $0 = GrantID() }
        let chosen = URL(filePath: "/Users/example/Chosen/Chosen.xcodeproj")
        let opened = LockIsolated<[URL]>([])
        let store = TestStore(initialState: .loaded(.mixedChanges)) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .libGit2
            $0.workingTreeGrants = .liveValue
            $0.externalEditor.open = { _, _, project in opened.withValue { $0.append(project) } }
            $0.xcodeProjectFinder.find = { _, _ in Self.workspace }
        }
        store.exhaustivity = .off

        await store.send(.xcodeProjectChosen(chosen))
        await store.send(.xcodeProjectChosen(DemoRepository.mixedChanges.url))
        await store.press(settling: .o)

        opened.withValue { #expect($0 == [Self.workspace]) }
    }

    @Test("Without the grant nothing is searched, and o names the repository", .tags(.xcodeProjectDiscovery))
    func withoutTheGrantNothingIsSearched() async throws {
        registerDemoRepositoriesForTesting()
        let opened = LockIsolated<[URL]>([])
        // The finder stays unimplemented: reaching it is the failure this test is about.
        let store = TestStore(initialState: .loaded(.mixedChanges)) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .libGit2
            $0.externalEditor.open = { _, _, project in opened.withValue { $0.append(project) } }
        }
        store.exhaustivity = .off

        await store.press(settling: .o)

        opened.withValue { #expect($0 == [DemoRepository.mixedChanges.url]) }
    }

    @Test("A pull request has no project to name: its files are on the host", .tags(.xcodeProjectChoice))
    func aPullRequestHasNoProjectToName() {
        #expect(AppFeature.State(review: .loaded(.mixedChanges)).canChooseXcodeProject)
        #expect(AppFeature.State(review: .loaded(.pullRequest)).canChooseXcodeProject == false)
        #expect(AppFeature.State().canChooseXcodeProject == false)
    }
}
