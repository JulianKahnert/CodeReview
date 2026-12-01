import SwiftUI
import TipKit

/// A tour tip names the step it stands for, so `AppView` can read `TipGroup.currentTip` back into
/// a `TourStep` without a `switch` over every concrete `Tip` type.
protocol TourTip: Tip {
    static var step: TourStep { get }
}

extension TourTip {
    /// Without this, TipKit's default display-frequency throttle can hold the next step back for a
    /// while after the previous one closes, which would read as the tour stalling rather than
    /// advancing (verified against `MacOSX27.0.sdk`).
    var options: [any TipOption] { [Tips.IgnoresDisplayFrequency(true)] }
}

/// A tip's prose with every key it names in brackets — `"[j] and [k] walk the changed files."`
/// One place decides what a key looks like in a tip, and `GuidedTourTests` holds the caps between
/// the brackets against the keymap, so a tip cannot name a key the app does not bind.
enum TipProse {
    /// The one treatment a key gets in a tip, the welcome card's list included.
    static let keyFont: Font = .body.monospaced().weight(.semibold)

    static func text(_ source: String) -> Text { Text(marked(source)) }

    /// The sentence with its caps set, brackets gone.

    /// The caps a sentence names, in the order it names them.
    static func caps(in source: String) -> [String] {
        source.split(separator: "[", omittingEmptySubsequences: false)
            .dropFirst()
            .compactMap { $0.split(separator: "]", maxSplits: 1).first.map(String.init) }
    }

    static func marked(_ source: String) -> AttributedString {
        var marked = AttributedString()
        for (index, piece) in source.split(separator: "[", omittingEmptySubsequences: false).enumerated() {
            guard index > 0 else {
                marked += AttributedString(String(piece))
                continue
            }
            let halves = piece.split(separator: "]", maxSplits: 1, omittingEmptySubsequences: false)
            var cap = AttributedString(String(halves[0]))
            cap.font = keyFont
            marked += cap
            marked += AttributedString(halves.dropFirst().map(String.init).joined())
        }
        return marked
    }
}

/// The six tips of the guided tour, one file because they are one feature. Copies
/// `GitHubTokenTip`'s shape — `title`, `message`, `image`, no `perform:` handler — and adds none
/// of its own actions: eligibility is the reducer's (`ReviewFeature.State.tourAnchor`), dismissal
/// is TipKit's.
struct OpenRepositoryTip: TourTip {
    static let step: TourStep = .openRepository

    var title: Text { Text("Start with your own local repository") }
    var message: Text? {
        Text("Point CodeReview at a repository that has local changes — that uncommitted work is the review.")
    }
    var image: Image? { Image(systemName: "folder") }
}

struct WelcomeTip: TourTip {
    static let step: TourStep = .welcome

    /// The moves in the order the cursor makes them, each naming a `KeyInput` rather than a cap of
    /// its own — so `GuidedTourTests` can hold this list against the keymap.
    static let moves: [(inputs: [KeyInput], label: String)] = [
        ([KeyInput(.h), KeyInput(.j), KeyInput(.k), KeyInput(.l)], "navigate"),
        ([KeyInput(.space)], "mark viewed"),
        ([KeyInput(.o)], "open in Xcode / on GitHub"),
        ([KeyInput(.questionMark)], "shortcuts")
    ]

    var title: Text { Text("Driven from the keyboard") }
    var message: Text? { Text(Self.list) }
    var image: Image? { Image(systemName: "keyboard") }

    /// A line per move, the caps monospaced and padded to one column: a list is scanned where a
    /// paragraph of keys has to be read. The closing lines say what the app is, which is the one
    /// thing a reviewer meeting it for the first time cannot look up in the bar.
    private static let list: AttributedString = {
        let caps = moves.map { $0.inputs.map(\.cap).joined(separator: " ") }
        let column = caps.map(\.count).max() ?? 0
        var list = AttributedString()
        for (cap, move) in zip(caps, moves) {
            if !list.characters.isEmpty { list += AttributedString("\n") }
            var key = AttributedString(cap.padding(toLength: column, withPad: " ", startingAt: 0))
            key.font = TipProse.keyFont
            list += key + AttributedString("   \(move.label)")
        }
        var closing = AttributedString(
            "\n\nNothing new to learn: the diff looks the way you already read one, and every move "
                + "is one key. Reviews get fast because your hands never leave the keyboard."
        )
        closing.font = .callout
        return "\n" + list + closing
    }()
}

struct FileModeTip: TourTip {
    static let step: TourStep = .fileMode

    static let source = "[j] and [k] walk the changed files. Press [space] to mark one viewed — "
        + "and a viewed file is a staged file: the mark writes git's index, or GitHub's Viewed "
        + "checkbox on a pull request. Press [l] to go into the diff."

    var title: Text { Text("file-mode — the whole file at once") }
    var message: Text? { TipProse.text(Self.source) }
    var image: Image? { Image(systemName: "list.bullet.rectangle") }
}

struct HunkModeTip: TourTip {
    static let step: TourStep = .hunkMode

    static let source = "[j] and [k] now walk this file's hunks. Press [space] to mark the "
        + "highlighted one, which folds it away. Past the last hunk the cursor rolls into the next "
        + "file. Press [esc] to go back out to the file list."

    var title: Text { Text("hunk-mode — one hunk at a time") }
    var message: Text? { TipProse.text(Self.source) }
    var image: Image? { Image(systemName: "rectangle.split.3x1") }
}

struct LineModeTip: TourTip {
    static let step: TourStep = .lineMode

    static let source = "Press [l] again to go one ring deeper: a cursor inside the hunk, walking "
        + "only its changed lines. Press [space] there to take that one line and leave the rest."

    var title: Text { Text("line-mode — single lines") }
    var message: Text? { TipProse.text(Self.source) }
    var image: Image? { Image(systemName: "text.line.first.and.arrowtriangle.forward") }
}

struct PullRequestInfoTip: TourTip {
    static let step: TourStep = .pullRequestInfo

    var title: Text { Text("Everything else about this pull request") }
    var message: Text? {
        Text(
            "Description, labels, checks and whether it can land — behind this button. It is the "
                + "only way in; no key opens it."
        )
    }
    var image: Image? { Image(systemName: "info.circle") }
}
