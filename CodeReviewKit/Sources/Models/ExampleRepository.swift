import Dependencies
import DependenciesMacros
import Foundation

/// Builds the chooser's example repository — a working tree `LaunchFeature` can open the same way
/// as any other, reached without importing `ReviewAdapterLocal` (ADR-004).
@DependencyClient
public struct ExampleRepository: Sendable {
    /// Deletes and rebuilds the repository from scratch, answering where it now stands.
    public var create: @Sendable () async throws -> URL
}

/// Unimplemented by default, so a test that reaches this without scripting it fails loudly rather
/// than writing into a real temporary folder.
extension ExampleRepository: TestDependencyKey {
    public static let testValue = Self()
}

extension DependencyValues {
    public var exampleRepository: ExampleRepository {
        get { self[ExampleRepository.self] }
        set { self[ExampleRepository.self] = newValue }
    }
}
