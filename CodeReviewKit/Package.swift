// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "CodeReviewKit",
    defaultLocalization: "en",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "Models", targets: ["Models"]),
        .library(name: "ReviewAdapterLocal", targets: ["ReviewAdapterLocal"]),
        .library(name: "ReviewAdapterGitHub", targets: ["ReviewAdapterGitHub"]),
        .library(name: "ReviewAdapterDemo", targets: ["ReviewAdapterDemo"]),
        .library(name: "ReviewMCP", targets: ["ReviewMCP"]),
        .library(name: "ReviewUI", targets: ["ReviewUI"])
    ],
    dependencies: [
        .package(url: "https://github.com/pointfreeco/swift-composable-architecture", exact: "1.26.2"),
        // Transitive through TCA already (whose pin this mirrors), but the tests import
        // `LockIsolated` directly, so it is declared rather than leaned on.
        .package(url: "https://github.com/pointfreeco/swift-concurrency-extras", from: "1.4.3"),
        // Transitive through TCA already (whose pin this mirrors), but the tests import
        // `.dependencies` directly, to quarantine each test's `@Shared` storage from its
        // neighbours.
        .package(url: "https://github.com/pointfreeco/swift-dependencies", exact: "1.17.2"),
        // Transitive through TCA already (whose pin this mirrors), but `ReviewAdapterLocal`
        // imports `@Shared` directly: the grant store itself (`GrantStore`) and the DerivedData
        // grant it reads in `show` are both `@Shared`-backed there, below `ReviewUI` and its own
        // use of the same package (#118).
        .package(url: "https://github.com/pointfreeco/swift-sharing", exact: "2.10.1"),
        .package(url: "https://github.com/pointfreeco/swift-snapshot-testing", exact: "1.19.7"),
        // The protocol `ReviewMCP` speaks to Claude Code; the SDK ships no listener of its own.
        .package(url: "https://github.com/modelcontextprotocol/swift-sdk", exact: "0.12.1"),
        // Build-tool plugin only: renders the DocC manual (`swift package generate-documentation`).
        // It ships in no product, so `from:` rather than the exact pins the shipped code uses.
        .package(url: "https://github.com/swiftlang/swift-docc-plugin", from: "1.5.0")
    ],
    targets: [
        // libgit2 compiled from the submodule by a manifest we own rather than by CMake:
        // `LIBGIT2_NO_FEATURES_H` replaces the header CMake would generate, so what is and is
        // not in the binary is decided here (ADR-007). `unsafeFlags` is available because
        // this package is local — making it remote would break this target.
        .target(
            name: "CGit2",
            path: "Vendor/libgit2",
            exclude: CGit2.exclusions,
            sources: ["src", "deps/xdiff", "deps/zlib", "deps/llhttp"],
            publicHeadersPath: "include",
            cSettings: CGit2.settings,
            linkerSettings: [.linkedLibrary("iconv")]
        ),
        // `git_libgit2_opts` is a C variadic, which Swift cannot call at all, and it is the only
        // door to libgit2's configuration search paths (ADR-007). Two fixed-arity wrappers,
        // and nothing else — the shim exists because of a language limit, not a design choice.
        .target(
            name: "CGit2Settings",
            dependencies: ["CGit2"]
        ),
        // The thin seam over the C API: everything above it speaks Swift errors and owns no
        // pointers. The port of `ReviewAdapter` builds on this, not on `CGit2` directly.
        .target(
            name: "Git2",
            dependencies: ["CGit2", "CGit2Settings"],
            swiftSettings: .standard
        ),
        // Text in, classified token runs out — no colour, no `DiffHunk`, no TCA (ADR-004). The
        // seam is a build error rather than a review comment, the same pattern as `Git2` above.
        .target(
            name: "SourceLexing",
            swiftSettings: .standard
        ),
        // Domain and port, carved out of `CodeReviewKit` (#118): every future adapter and UI
        // target builds on this one, so it stays free of anything but swift-dependencies.
        .target(
            name: "Models",
            dependencies: [
                .product(name: "Dependencies", package: "swift-dependencies"),
                .product(name: "DependenciesMacros", package: "swift-dependencies")
            ],
            swiftSettings: .standard
        ),
        // The working-tree half of the seam: git, the sandbox's security scope, and every
        // file-system path — locked inside this target, and nowhere else (ADR-004).
        .target(
            name: "ReviewAdapterLocal",
            dependencies: [
                "Models",
                "Git2",
                .product(name: "Sharing", package: "swift-sharing")
            ],
            resources: [.copy("Resources/ExampleRepository")],
            swiftSettings: .standard
        ),
        // The pull-request half: GitHub's REST and GraphQL, and the credential stores that feed it.
        .target(
            name: "ReviewAdapterGitHub",
            dependencies: ["Models"],
            swiftSettings: .standard
        ),
        // `DEBUG`-only fixtures for previews and snapshots — never registered as `liveValue`, and
        // compiled to nothing in a release build.
        .target(
            name: "ReviewAdapterDemo",
            dependencies: ["Models"],
            swiftSettings: .standard
        ),
        // The MCP server Claude Code talks to: a loopback listener, the tool surface and the live
        // `MCPBridge` (ADR-014). One file imports the SDK, so swapping it stays a one-file change.
        .target(
            name: "ReviewMCP",
            dependencies: [
                "Models",
                .product(name: "MCP", package: "swift-sdk")
            ],
            swiftSettings: .standard
        ),
        // Every `@Reducer` and its `View`, plus the theme and the diff's own rendering — the only
        // target the app hands a window to. Sees the demo adapter for previews, never a live one.
        .target(
            name: "ReviewUI",
            dependencies: [
                "Models",
                "SourceLexing",
                "ReviewAdapterDemo",
                .product(name: "ComposableArchitecture", package: "swift-composable-architecture")
            ],
            swiftSettings: .standard
        ),
        // Test-only helpers more than one test target needs: Testing extensions and hand-written
        // `Codable` conformances aren't visible cross-module, but a plain library target is —
        // the one place each lives now, instead of a copy per consumer.
        .target(
            name: "TestSupport",
            dependencies: [
                "Models",
                "ReviewAdapterGitHub",
                .product(name: "ConcurrencyExtras", package: "swift-concurrency-extras")
            ],
            path: "Tests/TestSupport",
            swiftSettings: .standard
        ),
        .testTarget(
            name: "Git2Tests",
            dependencies: ["Git2"],
            swiftSettings: .standard
        ),
        .testTarget(
            name: "SourceLexingTests",
            dependencies: ["SourceLexing"],
            swiftSettings: .standard
        ),
        .testTarget(
            name: "ModelsTests",
            dependencies: ["Models"],
            swiftSettings: .standard
        ),
        .testTarget(
            name: "ReviewAdapterLocalTests",
            dependencies: [
                "ReviewAdapterLocal",
                "TestSupport",
                .product(name: "Dependencies", package: "swift-dependencies"),
                .product(name: "DependenciesTestSupport", package: "swift-dependencies")
            ],
            swiftSettings: .standard
        ),
        .testTarget(
            name: "ReviewAdapterGitHubTests",
            dependencies: [
                "ReviewAdapterGitHub",
                "TestSupport",
                .product(name: "ConcurrencyExtras", package: "swift-concurrency-extras"),
                .product(name: "DependenciesTestSupport", package: "swift-dependencies")
            ],
            swiftSettings: .standard
        ),
        .testTarget(
            name: "ReviewMCPTests",
            dependencies: [
                "ReviewMCP",
                "TestSupport",
                .product(name: "ConcurrencyExtras", package: "swift-concurrency-extras"),
                .product(name: "DependenciesTestSupport", package: "swift-dependencies")
            ],
            swiftSettings: .standard
        ),
        // Reducer-level tests, some of which drive a real adapter end to end (the Xcode-project
        // choice, opening on GitHub) — declared as test-only dependencies `ReviewUI` itself
        // never takes.
        .testTarget(
            name: "ReviewUITests",
            dependencies: [
                "ReviewUI",
                "ReviewAdapterLocal",
                "ReviewAdapterGitHub",
                "TestSupport",
                .product(name: "ConcurrencyExtras", package: "swift-concurrency-extras"),
                .product(name: "DependenciesTestSupport", package: "swift-dependencies")
            ],
            swiftSettings: .standard
        ),
        // `exclude: ["__Snapshots__"]` stops SwiftPM flagging the reference PNGs as
        // unhandled files (they are read by #filePath at runtime, not bundled).
        .testTarget(
            name: "ReviewUISnapshotUITests",
            dependencies: [
                "ReviewUI",
                .product(name: "SnapshotTesting", package: "swift-snapshot-testing")
            ],
            exclude: ["__Snapshots__"],
            swiftSettings: .standard
        )
    ],
    swiftLanguageModes: [.v6]
)

/// What of libgit2 is compiled, and what is deliberately left out of the binary (ADR-007).
///
/// The rule behind the lists: nothing here opens a remote — the app reads a working tree and
/// talks to GitHub through its own HTTPS client, never through libgit2 — so the transports that
/// could are not built. SSH is guarded by `GIT_SSH` throughout libgit2, so leaving the define
/// out removes it entirely; TLS has no such guard on its *callers*, but every backend
/// (SecureTransport, OpenSSL, mbedTLS, Schannel) is a file of its own, so excluding all four
/// leaves `https://` with no stream to open — the code that would encrypt is not there to link.
enum CGit2 {
    static let exclusions = [
        // Not sources: CMake's own tree, the tools and the documentation.
        "CMakeLists.txt", "api.docurium", "ci", "cmake", "docs", "examples", "fuzzers",
        "script", "tests", "package.json", "src/CMakeLists.txt", "src/README.md",
        "src/util/CMakeLists.txt", "src/libgit2/CMakeLists.txt", "deps/xdiff/CMakeLists.txt",
        "deps/zlib/CMakeLists.txt", "deps/llhttp/CMakeLists.txt",
        // The headers CMake would generate; `LIBGIT2_NO_FEATURES_H` stands in for the features
        // one, and `GIT_EXPERIMENTAL_SHA256` is left off, which is what the other decides.
        "src/util/git2_features.h.in", "src/libgit2/experimental.h.in",
        "src/libgit2/config.cmake.in", "src/libgit2/git2.rc",
        "deps/zlib/LICENSE", "deps/llhttp/LICENSE-MIT",
        // Windows, and the command line client this app does not build.
        "src/cli", "src/util/win32", "src/libgit2/transports/winhttp.c",
        "src/libgit2/transports/auth_sspi.c", "src/libgit2/streams/schannel.c",
        // Hashing is CommonCrypto's; every other backend goes, sha1dc and rfc6234 with them.
        "src/util/hash/builtin.c", "src/util/hash/collisiondetect.c", "src/util/hash/mbedtls.c",
        "src/util/hash/openssl.c", "src/util/hash/win32.c", "src/util/hash/rfc6234",
        "src/util/hash/sha1dc",
        // No TLS backend is built. `openssl.c`, `mbedtls.c` and `ssh_libssh2.c` stay in the
        // list of *compiled* files on purpose: without their defines each one is nothing but
        // the empty `_global_init` that `git_libgit2_init`'s table names unconditionally, so
        // excluding them removes no crypto and only breaks the link.
        "src/libgit2/streams/openssl_dynamic.c", "src/libgit2/streams/openssl_legacy.c",
        "src/libgit2/streams/stransport.c",
        // Authentication schemes that need what is not linked.
        "src/libgit2/transports/auth_ntlmclient.c", "src/libgit2/transports/auth_gssapi.c"
    ]

    static let settings: [CSetting] = [
        .headerSearchPath("src"),
        .headerSearchPath("src/util"),
        .headerSearchPath("src/libgit2"),
        .headerSearchPath("deps/xdiff"),
        .headerSearchPath("deps/zlib"),
        .headerSearchPath("deps/llhttp"),
        .define("LIBGIT2_NO_FEATURES_H"),
        .define("GIT_THREADS", to: "1"),
        .define("GIT_ARCH_64", to: "1"),
        .define("GIT_USE_ICONV", to: "1"),
        .define("GIT_USE_NSEC", to: "1"),
        .define("GIT_USE_STAT_MTIMESPEC", to: "1"),
        .define("GIT_USE_FUTIMENS", to: "1"),
        // libgit2's own choice on macOS: `regcomp_l` is in libSystem, while the bundled PCRE2
        // would need the `config.h` only CMake writes.
        .define("GIT_REGEX_REGCOMP_L", to: "1"),
        .define("GIT_QSORT_BSD", to: "1"),
        .define("GIT_SHA1_COMMON_CRYPTO", to: "1"),
        .define("GIT_SHA256_COMMON_CRYPTO", to: "1"),
        .define("GIT_COMPRESSION_BUILTIN", to: "1"),
        // `GIT_RAND_GETENTROPY` is deliberately absent: libgit2 calls `getentropy` without
        // including the header macOS declares it in, and force-including `sys/random.h` pulls
        // `search.h` in with it, whose `struct entry` collides with the indexer's own. The seed
        // falls back to `getloadavg` and the clock, which is what this draws for — a hashmap
        // seed, not a key.
        .define("GIT_RAND_GETLOADAVG", to: "1"),
        .define("GIT_IO_POLL", to: "1"),
        .define("GIT_HTTPPARSER_BUILTIN", to: "1"),
        // Third-party C must not be able to break this project's "builds with no warnings".
        // `-fno-modules` is not tuning: with the SDK's modules on, Clang sees the indexer's own
        // `struct entry` and the `Darwin.POSIX.search` module's and calls them incompatible
        // definitions of one type, though nothing here includes `search.h` outside Windows.
        .unsafeFlags(["-w", "-fno-modules"])
    ]
}

extension [SwiftSetting] {
    /// Default isolation stays `nonisolated`; UI/observable types are annotated
    /// `@MainActor` explicitly.
    static var standard: [SwiftSetting] {
        [
            // SE-0461: `nonisolated async` inherits the caller's actor instead of
            // hopping to the global executor. Opt into background with `@concurrent`.
            .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
            // SE-0470: a `@MainActor` type conforming to a non-isolated protocol
            // gets an inferred isolated conformance instead of an error.
            .enableUpcomingFeature("InferIsolatedConformances")
        ]
    }
}
