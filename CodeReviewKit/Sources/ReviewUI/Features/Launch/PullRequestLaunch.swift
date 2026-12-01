import Foundation
import Models

/// The launch arguments, read before anything is on screen — `--pr` and the working directory
/// the launcher stood in (*Launch arguments*).
///
/// It lives here rather than in the app shell because the shell may not grow files — the
/// `.xcodeproj` is edited in Xcode — and because argument parsing that decides what a launch
/// opens is worth a test.
public enum PullRequestLaunch {
    /// The pull request the app was launched to review, or `nil` when it was launched to resume
    /// whatever was open last.
    ///
    /// Only the URL form: a bare `--pr 40` needs the cwd's `origin` to resolve, which is a git
    /// question and therefore below the seam — the shell hands those forms to
    /// `PullRequestResolver` and the store hears only the answer.
    public static func url(fromArguments arguments: [String]) -> URL? {
        guard let flag = arguments.firstIndex(of: "--pr") else { return nil }
        let value = arguments.index(after: flag)
        guard arguments.indices.contains(value),
              let url = URL(string: arguments[value]),
              // Refused here rather than reported later: a launch argument that is not a pull
              // request URL cannot be answered by a token prompt or a banner, and opening a
              // review that can only fail is worse than opening none.
              PullRequestLocator(url: url) != nil
        else { return nil }
        return url
    }

    /// Where `--pr`'s number and bare forms are to be resolved, or `nil` when the launch did not
    /// say (*Launch arguments*).
    ///
    /// A launcher has to pass it because `open` gives the app it launches a working directory of
    /// `/`: without it, every bare `--pr 43` would ask `/` for its `origin`.
    public static func directory(fromArguments arguments: [String]) -> URL? {
        guard let flag = arguments.firstIndex(of: "--directory") else { return nil }
        let value = arguments.index(after: flag)
        // A value that starts with `-` is the next flag rather than this one's — the rule
        // `PullRequestResolver.form` already reads the arguments by.
        guard arguments.indices.contains(value), !arguments[value].isEmpty,
              !arguments[value].hasPrefix("-")
        else { return nil }
        return URL(filePath: arguments[value], directoryHint: .isDirectory)
    }
}
