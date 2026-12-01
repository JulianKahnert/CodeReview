import Foundation
import Testing

/// Holds the feature registry (`FeatureTags`) against the tests and the manual, the way
/// `KeyLegendTests` holds the keymap against the legend: every feature the app claims names a manual
/// page in `FeatureManual.pages`, that page exists, and a `.tags(...)` test exercises it (ADR-001).
@Suite("Feature coverage")
struct FeatureCoverageTests {
    private static let testsDirectory = URL(filePath: #filePath).deletingLastPathComponent()
    private static let testsRoot = testsDirectory.deletingLastPathComponent()   // Tests/
    private static let doccDirectory = testsRoot
        .deletingLastPathComponent()   // package root
        .appending(path: "Sources/ReviewUI/ReviewUI.docc")

    /// This file and the registry never carry `.tags(...)` usages to count — the registry declares
    /// the tags, and this suite mentions them in messages, not traits.
    private static let notTestUsage: Set<String> = ["FeatureTags.swift", "FeatureCoverageTests.swift"]

    /// Every `@Tag static var` in a `FeatureTags.swift` anywhere under `Tests/` — the canonical
    /// feature list. More than one file exists because a test target cannot see another target's
    /// sources (ADR-001), so a tag a lexer suite needs is declared a second time.
    static func declaredFeatures() throws -> Set<String> {
        var declared: Set<String> = []
        for file in files(under: testsRoot, withExtension: "swift")
        where file.lastPathComponent == "FeatureTags.swift" {
            let source = try String(contentsOf: file, encoding: .utf8)
            declared.formUnion(source.matches(of: #/@Tag\s+static\s+var\s+([A-Za-z][A-Za-z0-9]*)/#).map { String($0.1) })
        }
        return declared
    }

    /// Every feature named in a `.tags(...)` trait anywhere in the test target.
    static func testedFeatures() throws -> Set<String> {
        var used: Set<String> = []
        for file in files(under: testsRoot, withExtension: "swift")
        where !notTestUsage.contains(file.lastPathComponent) {
            let source = try String(contentsOf: file, encoding: .utf8)
            for call in source.matches(of: #/\.tags\(([^)]*)\)/#) {
                for member in String(call.1).matches(of: #/\.([A-Za-z][A-Za-z0-9]*)/#) {
                    used.insert(String(member.1))
                }
            }
        }
        return used
    }

    /// At any depth: a test file or a manual page moved into a subdirectory must fail the gate
    /// rather than drop out of it unseen.
    private static func files(under directory: URL, withExtension pathExtension: String) -> [URL] {
        let walk = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil)
        var found: [URL] = []
        while let url = walk?.nextObject() as? URL {
            if url.pathExtension == pathExtension {
                found.append(url)
            }
        }
        return found
    }

    @Test("Every feature names a manual page, and every mapped feature is declared")
    func everyFeatureHasAPage() throws {
        let declared = try Self.declaredFeatures()
        let mapped = Set(FeatureManual.pages.values.joined())
        let unmapped = declared.subtracting(mapped).sorted()
        let unknown = mapped.subtracting(declared).sorted()
        #expect(unmapped.isEmpty, "features declared in FeatureTags with no page in FeatureManual: \(unmapped)")
        #expect(unknown.isEmpty, "features named in FeatureManual that FeatureTags does not declare: \(unknown)")
    }

    @Test("Every mapped manual page exists")
    func everyMappedPageExists() throws {
        let pages = Set(Self.files(under: Self.doccDirectory, withExtension: "md")
            .map { $0.deletingPathExtension().lastPathComponent })
        let missing = FeatureManual.pages.keys.filter { !pages.contains($0) }.sorted()
        #expect(missing.isEmpty, "pages named in FeatureManual with no file in ReviewUI.docc: \(missing)")
    }

    @Test("Every feature has at least one test")
    func everyFeatureIsTested() throws {
        let untested = try Self.declaredFeatures().subtracting(Self.testedFeatures()).sorted()
        #expect(untested.isEmpty, "features declared in FeatureTags with no `.tags` test: \(untested)")
    }

    @Test("The registry holds the whole feature set")
    func registryIsPopulated() throws {
        #expect(try Self.declaredFeatures().count >= 20)
    }
}
