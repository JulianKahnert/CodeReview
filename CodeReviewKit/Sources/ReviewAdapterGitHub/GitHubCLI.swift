import Dependencies
import Foundation
import Models
import Synchronization

extension GitHubCLI: DependencyKey {
    public static let liveValue = Self(
        probe: { await isUsable(running: run, locating: installedLocation) },
        token: { try await token(running: run, locating: installedLocation) }
    )
}

extension GitHubCLI {
    /// What one run of `gh` said. The exit status decides; the two streams are what the app
    /// passes on or throws.
    struct Output: Equatable, Sendable {
        var status: Int32
        var standardOutput = ""
        var standardError = ""
    }

    /// Running one command. The one seam the tests script: nothing here may reach a real `gh`.
    typealias Runner = @Sendable (_ executable: URL, _ arguments: [String]) async throws -> Output

    /// Homebrew's two prefixes and the system path, tried before `$PATH`. A GUI app inherits
    /// `launchd`'s minimal environment — `/usr/bin:/bin:/usr/sbin:/sbin` — in which a Homebrew
    /// `gh` is on no path at all, so `$PATH` alone would report "not installed" on the machines
    /// where it is most likely installed.
    static let knownLocations = ["/opt/homebrew/bin/gh", "/usr/local/bin/gh", "/usr/bin/gh"]

    /// Where `gh` is, or `nil`. Both lookups arrive as closures, so the order can be tested
    /// without installing anything.
    static func location(isExecutable: (String) -> Bool, path: String?) -> URL? {
        let searched = knownLocations + (path?.split(separator: ":").map { "\($0)/gh" } ?? [])
        guard let found = searched.first(where: isExecutable) else { return nil }
        return URL(filePath: found)
    }

    static func isUsable(running run: Runner, locating locate: @Sendable () -> URL?) async -> Bool {
        guard let executable = locate() else { return false }
        // `--version` rather than the file merely being there: a `gh` built for another
        // architecture, or a symlink into a Homebrew cellar that was upgraded away, is a file
        // that exists and a button that could only fail.
        guard let output = try? await run(executable, ["--version"]) else { return false }
        return output.status == 0
    }

    static func token(running run: Runner, locating locate: @Sendable () -> URL?) async throws -> String {
        guard let executable = locate() else {
            throw ReviewError.commandFailed(
                command: command,
                status: -1,
                message: "The GitHub CLI is not installed."
            )
        }
        let output = try await run(executable, ["auth", "token"])
        guard output.status == 0 else {
            throw ReviewError.commandFailed(
                command: command,
                status: output.status,
                message: output.standardError.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        }
        // Trimmed for the reason a pasted one is: the trailing newline would be sent as part of
        // the credential and refused.
        let token = output.standardOutput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else {
            throw ReviewError.commandFailed(command: command, status: 0, message: "It printed no token.")
        }
        return token
    }

    private static func installedLocation() -> URL? {
        location(
            isExecutable: FileManager.default.isExecutableFile(atPath:),
            path: ProcessInfo.processInfo.environment["PATH"]
        )
    }

    /// The live runner: the termination handler rather than
    /// `waitUntilExit()`, which polls the run loop and can overshoot the exit by ~100 ms.
    @concurrent
    static func run(_ executable: URL, _ arguments: [String]) async throws -> Output {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice

        let output = Pipe()
        let errors = Pipe()
        process.standardOutput = output
        process.standardError = errors

        // Drained as it arrives. Reading the two pipes in sequence instead would deadlock
        // whenever the child fills the one that is not being read.
        let collectedErrors = Mutex<Data>(Data())
        errors.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            collectedErrors.withLock { $0.append(chunk) }
        }

        // Installed before `run()` so an instant exit cannot slip past it.
        let termination = AsyncStream<Int32> { continuation in
            process.terminationHandler = { finished in
                continuation.yield(finished.terminationStatus)
                continuation.finish()
            }
        }

        do {
            try process.run()
        } catch {
            throw ReviewError.commandFailed(
                command: executable.lastPathComponent,
                status: -1,
                message: error.localizedDescription
            )
        }

        let outputData = try output.fileHandleForReading.readToEnd() ?? Data()
        var status: Int32 = -1
        for await value in termination {
            status = value
        }
        try Task.checkCancellation()
        errors.fileHandleForReading.readabilityHandler = nil
        let trailingErrors = try? errors.fileHandleForReading.readToEnd()
        let errorData = collectedErrors.withLock { collected -> Data in
            if let trailingErrors {
                collected.append(trailingErrors)
            }
            return collected
        }

        return Output(
            status: status,
            // swiftlint:disable:next optional_data_string_conversion
            standardOutput: String(decoding: outputData, as: UTF8.self),
            // swiftlint:disable:next optional_data_string_conversion
            standardError: String(decoding: errorData, as: UTF8.self)
        )
    }
}
