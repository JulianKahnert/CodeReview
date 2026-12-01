import ComposableArchitecture

/// Which row the hint bar shows. The overlay is a context of its own: while it is up every
/// other key is inert, so a bar still advertising them would be lying (ADR-008).
enum HintContext: Sendable, Hashable, CaseIterable {
    case fileList
    case diff
    /// The line layer under a hunk (*Stage line by line*): its own keys, so its own row.
    case diffLines
    /// A session swallows every review key but one, so the bar shrinks to that one (ADR-010).
    case diffInsert
    /// The comment layer over a file's diff: its own keys, so its own row (issue #58).
    case comments
    /// The composer inside it, which swallows everything but the two keys that leave it.
    case commentDraft
    /// The same layer with the cursor on a proposal of Claude Code's to the developer: accept it,
    /// edit it, or turn it down.
    case proposal
    /// A proposal whose line no longer fits the diff: only turning it down still acts.
    case outdatedProposal
    /// A note of Claude Code's to the reviewer, which can only be ticked off.
    case reviewerHint
    /// The verdict prompt: the innermost of the three layers, and the only one `?` cannot open
    /// over (ADR-008).
    case verdict
    /// The box inside the verdict card, which swallows everything but the two keys that leave it.
    case verdictComment
    /// The pull request's own card: opened by the toolbar badge, closed and scrolled by keys (ADR-008).
    case info
    case help
    /// The guided tour's welcome card: every review key is silenced but the one that closes it.
    case tour
    /// The search field over the file list (*Find a file by name*): a text surface of the
    /// review's own, so its own row like a session's.
    case fileSearch
}

/// What the app *says* about its keys. `ReviewFeature.keymap` stays the one place that says
/// what they *do* (ADR-008); this is the prose and the caps beside it, and it reaches the
/// keys by naming the `KeyInput`s that table is keyed by — so a cap here is drawn from a row
/// that really is bound, and `KeyLegendTests` pins that the two cover each other exactly
/// (ADR-008).
struct KeyLegend: Sendable {
    /// The overlay's headings, in the order it lists them. An entry is grouped by what its
    /// keys *act on*, not by where the press is handled — which is why the scroll pair sits
    /// under the diff and `?` under neither pane.
    enum Group: String, Sendable, Hashable, CaseIterable {
        /// The keys that mean the same thing wherever they are live, rather than something a pane
        /// or a layer owns — first, because it is where a reviewer's eye should start (ADR-008).
        case anywhere = "Anywhere"
        case changedFiles = "Changed Files"
        case diff = "Diff"
        case lines = "Line staging"
        /// The comment surface a pull request has and a working tree does not (issue #58). Its own
        /// heading rather than a row under *Pull request*, because it is a layer with keys of its own.
        case comments = "Comments"
        case editing = "Editing"
        /// The keys only a pull request has. They carry no hint-bar chip: the bar's row is a
        /// property of the *context*, and its contexts answer focus rather than what kind of thing
        /// is under review — so this heading is where a reviewer finds them (ADR-008).
        case pullRequest = "Pull request"
        case menuBar = "Menu bar"

        /// Which of the card's two columns the heading sits in. Declared rather than balanced
        /// by row count, so the listing cannot rearrange itself when a key is added — and
        /// two columns rather than one because the diff's group alone outgrows the window
        /// once every key of the diff and the editor is described (ADR-008).
        var isTrailingColumn: Bool {
            switch self {
            // A heading past the foot of the card documents a key nobody can read, so the room is counted by hand:
            // `Line staging` stays under the diff it is a layer of, and `Comments` leads the other column.
            case .anywhere, .changedFiles, .diff, .lines: false
            case .comments, .editing, .pullRequest, .menuBar: true
            }
        }
    }

    /// One entry's terse label in one context — what the bar has room for, as opposed to the
    /// overlay's prose.
    struct Hint: Sendable, Hashable {
        let label: String
        /// Entries sharing an order in the same context merge into one chip, their caps
        /// joined slot by slot — `j`/`k` and `↓`/`↑` are one chip, not two.
        let order: Int
    }

    /// One row of `ReviewFeature.keymap`, described. `inputs` are the keys that reach the one
    /// dispatch this entry stands for; the entry does not restate the dispatch, because the
    /// keymap already says which one that is.
    struct Entry: Sendable {
        /// In the order the surfaces print them, which is a judgement the table cannot make:
        /// `esc` leads its group in prose while `↩` leads its own.
        let inputs: [KeyInput]
        /// The subset of `inputs` the bar has room for — its criterion is the context's
        /// primary keys, while the overlay is the complete table (ADR-008).
        let barInputs: [KeyInput]
        /// Set where the chip is a pointer path as well as a keycap: clicking it reports the
        /// same press the key would, so the bar offers the command without deciding what it
        /// means (ADR-008).
        let pointerPath: KeyInput?
        /// Absent for a context this entry is not primary in; absent everywhere means the
        /// overlay lists it and the bar does not.
        let hints: [HintContext: Hint]
        /// The overlay's prose, per group. One key reads differently under two headings —
        /// `Esc` goes back on the diff and saves in a session — and the keys of this
        /// dictionary *are* the groups the entry appears under.
        let description: [Group: String]

        init(
            _ inputs: [KeyInput],
            bar barInputs: [KeyInput]? = nil,
            pointerPath: KeyInput? = nil,
            hints: [HintContext: Hint] = [:],
            description: [Group: String]
        ) {
            self.inputs = inputs
            self.barInputs = barInputs ?? inputs
            self.pointerPath = pointerPath
            self.hints = hints
            self.description = description
        }
    }

    /// Described, never bound. A menu shortcut fires ahead of the responder chain, so giving
    /// one a review binding would take the key away from the menu — which is why these carry
    /// their caps as text and appear in no `KeyInput` at all (ADR-008).
    struct MenuItem: Sendable {
        let caps: [String]
        let description: String
    }

    /// One hint: the caps to draw, and the one label they share.
    struct Chip: Sendable, Hashable, Identifiable {
        let caps: [String]
        let label: String
        /// The press this chip stands for, on the rows that are also a pointer path.
        let press: KeyInput?

        var id: String { (caps + [label]).joined(separator: " ") }

        init(caps: [String], label: String, press: KeyInput? = nil) {
            self.caps = caps
            self.label = label
            self.press = press
        }

        /// Folds an alias into this chip, slot by slot — `k` joins `j` in the same cap rather
        /// than starting a chip of its own.
        func merging(_ other: Chip) -> Chip {
            // Sharing a hint order is a claim that two entries are one hint; zipping a
            // mismatch would drop a cap or a label with nothing to show for it.
            guard other.caps.count == caps.count, other.label == label else {
                reportIssue("Chips sharing a hint order must agree on their caps and their label")
                return self
            }
            return Chip(
                caps: zip(caps, other.caps).map { "\($0)/\($1)" },
                label: label,
                press: press
            )
        }
    }

    /// One heading of the overlay.
    struct Section: Sendable, Hashable, Identifiable {
        let title: String
        let chips: [Chip]

        var id: String { title }
    }

    let entries: [Entry]
    let menuItems: [MenuItem]

    /// The bar's one row for a context: chips in table order, aliases folded in.
    func row(for context: HintContext) -> [Chip] {
        var chips: [Chip] = []
        var slots: [Int: Int] = [:]
        for entry in entries {
            guard let hint = entry.hints[context] else { continue }
            let chip = Chip(caps: entry.barInputs.map(\.cap), label: hint.label, press: entry.pointerPath)
            if let slot = slots[hint.order] {
                chips[slot] = chips[slot].merging(chip)
            } else {
                slots[hint.order] = chips.count
                chips.append(chip)
            }
        }
        return chips
    }

    /// The overlay's listing, grouped by heading in a fixed order.
    func groups() -> [Section] {
        Group.allCases.compactMap { group in
            var chips = entries.reduce(into: [Chip]()) { chips, entry in
                guard let label = entry.description[group] else { return }
                let chip = Chip(caps: entry.inputs.map(\.cap), label: label)
                // Two entries reading the same under one heading are one line: `l`/`→` and
                // `↩` are separate rows of the keymap because `Enter` means something else on
                // the diff, but on the file list they both just go inward.
                if let last = chips.indices.last, chips[last].label == label {
                    chips[last] = Chip(caps: chips[last].caps + chip.caps, label: label)
                } else {
                    chips.append(chip)
                }
            }
            if group == .menuBar {
                chips += menuItems.map { Chip(caps: $0.caps, label: $0.description) }
            }
            return chips.isEmpty ? nil : Section(title: group.rawValue, chips: chips)
        }
    }

    /// The card's two columns, in declared order.
    func columns() -> (leading: [Section], trailing: [Section]) {
        let trailing = Set(Group.allCases.filter(\.isTrailingColumn).map(\.rawValue))
        let sections = groups()
        return (sections.filter { !trailing.contains($0.title) }, sections.filter { trailing.contains($0.title) })
    }
}

extension KeyLegend {
    static let review = KeyLegend(
        entries: [
            Entry(
                [KeyInput(.j), KeyInput(.downArrow)],
                hints: [
                    .fileList: Hint(label: "files", order: 0),
                    .diff: Hint(label: "hunks", order: 0),
                    .diffLines: Hint(label: "lines", order: 0),
                    .comments: Hint(label: "comments", order: 0),
                    .proposal: Hint(label: "comments", order: 0),
                    .outdatedProposal: Hint(label: "comments", order: 0),
                    .reviewerHint: Hint(label: "comments", order: 0),
                    .verdict: Hint(label: "choose", order: 0),
                    .info: Hint(label: "scroll", order: 0)
                ],
                description: [.anywhere: "Next file, hunk, change line or comment"]
            ),
            Entry(
                [KeyInput(.k), KeyInput(.upArrow)],
                hints: [
                    .fileList: Hint(label: "files", order: 0),
                    .diff: Hint(label: "hunks", order: 0),
                    .diffLines: Hint(label: "lines", order: 0),
                    .comments: Hint(label: "comments", order: 0),
                    .proposal: Hint(label: "comments", order: 0),
                    .outdatedProposal: Hint(label: "comments", order: 0),
                    .reviewerHint: Hint(label: "comments", order: 0),
                    .verdict: Hint(label: "choose", order: 0),
                    .info: Hint(label: "scroll", order: 0)
                ],
                description: [.anywhere: "The previous one"]
            ),
            Entry(
                [KeyInput(.l), KeyInput(.rightArrow)],
                description: [.anywhere: "One step in — the file list, the diff, then a hunk's lines"]
            ),
            Entry(
                [KeyInput(.return)],
                hints: [
                    .fileList: Hint(label: "diff", order: 1),
                    .verdict: Hint(label: "submit", order: 1),
                    // 0, not 1: this entry precedes the Esc-alone one in `entries`, and
                    // `KeyLegendTests.hintOrdersFollowTheTable` reads hint orders in that order.
                    .fileSearch: Hint(label: "keep", order: 0)
                ],
                description: [.changedFiles: "Go to the diff", .diff: "Fold or unfold the hunk"]
            ),
            Entry(
                [KeyInput(.space)],
                hints: [
                    .fileList: Hint(label: "viewed", order: 2),
                    .diff: Hint(label: "viewed", order: 1),
                    .diffLines: Hint(label: "stage", order: 1)
                ],
                description: [
                    .changedFiles: "Mark the file viewed",
                    .diff: "Mark the hunk viewed",
                    .lines: "Stage or unstage the line under the cursor"
                ]
            ),
            Entry(
                [KeyInput(.i)],
                hints: [
                    .fileList: Hint(label: "note", order: 3),
                    .diff: Hint(label: "edit", order: 2),
                    .diffLines: Hint(label: "edit", order: 2),
                    .comments: Hint(label: "reply", order: 1),
                    .proposal: Hint(label: "edit", order: 1)
                ],
                description: [
                    // One line covering both kinds, because a file row is where they read alike:
                    // the remark is about the file either way (ADR-010).
                    .changedFiles: "Write about the whole file — at the top of it, or as a comment",
                    .diff: "Edit the hunk",
                    .lines: "Edit the hunk, opening at the line under the cursor",
                    .comments: "Reply to the selected comment, or edit the selected proposal",
                    // "Edit the hunk" stopped being true over a pull request: there is no file to
                    // type into, so the same key opens a comment carrying the lines instead.
                    .pullRequest: "Comment on the hunk, with its lines as a suggestion"
                ]
            ),
            Entry(
                [KeyInput(.t)],
                description: [
                    .changedFiles: "Add a review TODO at the top of the file — or a comment on it",
                    .diff: "Add a review TODO above the hunk",
                    .lines: "Add a review TODO above the line under the cursor",
                    .pullRequest: "Comment on the hunk"
                ]
            ),
            // Hinted, unlike `r`: a key that makes rows disappear has to be named on the bar the
            // moment it does.
            Entry(
                [KeyInput(.f)],
                hints: [.fileList: Hint(label: "filter", order: 4)],
                description: [.changedFiles: "Show only the files you have not viewed, or all of them"]
            ),
            Entry(
                [KeyInput(.slash)],
                hints: [.fileList: Hint(label: "find", order: 5)],
                description: [.changedFiles: "Find a file by name"]
            ),
            // The one key that leaves the review: Xcode over a working tree, github.com over a pull
            // request. Deliberately unhinted, the way `r` and `⌘⏎` are.
            Entry(
                [KeyInput(.o)],
                description: [
                    .diff: "Open the file in Xcode, at the line you are reading",
                    .pullRequest: "Open the pull request on github.com, at this file"
                ]
            ),
            // Described and deliberately unhinted, the way `r` and `⌘⏎` are: the bar's row is a
            // property of the context, not of the review kind — the gutter markers and the tree's
            // counts are how this surface is found (ADR-008).
            Entry(
                [KeyInput(.c)],
                description: [.comments: "Show the comments on this file"]
            ),
            Entry(
                [KeyInput(.j, .control), KeyInput(.downArrow, .control)],
                hints: [.diff: Hint(label: "scroll", order: 3)],
                description: [.diff: "Scroll down half a page"]
            ),
            Entry(
                [KeyInput(.k, .control), KeyInput(.upArrow, .control)],
                hints: [.diff: Hint(label: "scroll", order: 3)],
                description: [.diff: "Scroll up half a page"]
            ),
            Entry(
                [KeyInput(.escape), KeyInput(.h), KeyInput(.leftArrow)],
                bar: [KeyInput(.escape)],
                hints: [
                    .diff: Hint(label: "back", order: 4),
                    .diffLines: Hint(label: "back", order: 3),
                    .comments: Hint(label: "close", order: 2),
                    .proposal: Hint(label: "close", order: 2),
                    .outdatedProposal: Hint(label: "close", order: 2),
                    .reviewerHint: Hint(label: "close", order: 2),
                    // One key, two labels, and one description covering both: `Esc` unwinds exactly
                    // one ring, and a draft is a ring inside the layer (ADR-008).
                    .commentDraft: Hint(label: "discard", order: 0),
                    .verdict: Hint(label: "cancel", order: 2),
                    .verdictComment: Hint(label: "back", order: 0),
                    .info: Hint(label: "close", order: 1),
                    .help: Hint(label: "close", order: 0)
                ],
                description: [
                    .anywhere: "One step out",
                    .comments: "Discard what you have typed, or close the comments"
                ]
            ),
            // `Esc` alone, twice over: a session narrows the three because `h` and `←` move the
            // caret there instead of leaving (ADR-010), and the outermost ring narrows them
            // because walking `h` must not close the review. One key of one keymap row can read
            // differently per layer, so it earns a line of its own.
            Entry(
                [KeyInput(.escape)],
                hints: [
                    .fileList: Hint(label: "reviews", order: 6),
                    .diffInsert: Hint(label: "discard", order: 0),
                    // The tour's own layer: `Esc` closes the welcome card rather than ascending a
                    // ring or leaving the review.
                    .tour: Hint(label: "close", order: 0),
                    // The field's other exit, beside `↩`'s: `Esc` clears the query instead of
                    // keeping it. Order 1, not 0: this entry follows the bare `Return` one in
                    // `entries`.
                    .fileSearch: Hint(label: "clear", order: 1)
                ],
                description: [
                    .changedFiles: "Leave the review and go back to the list of reviews",
                    .editing: "Throw the typed edit away and leave the editor"
                ]
            ),
            // The two pull-request keys, described and deliberately unhinted: the `?` reference is
            // what carries them (ADR-008).
            Entry(
                [KeyInput(.r)],
                description: [.pullRequest: "Show only changes since your last review, or the whole pull request"]
            ),
            // One key under three headings, because what it saves depends on what is open — and the
            // two contexts where something is open do carry a chip: a row is a property of the
            // context, and "a draft is open" is one (ADR-008).
            Entry(
                [KeyInput(.return, [.command])],
                hints: [
                    .diffInsert: Hint(label: "save", order: 1),
                    .commentDraft: Hint(label: "save", order: 1),
                    .proposal: Hint(label: "accept", order: 3),
                    .reviewerHint: Hint(label: "done", order: 3),
                    .verdictComment: Hint(label: "submit", order: 1)
                ],
                description: [
                    .comments: "Save the draft, accept a proposal, or tick off a hint",
                    .editing: "Write the edit into the file and leave the editor",
                    // The working-tree half of the same key, under `.diff` for the reason `o`'s
                    // two meanings are (ADR-009): approve is the review's own terminal act, with
                    // nobody to request changes from or comment to (ADR-005).
                    .diff: "Approve the local review — commit what is marked viewed",
                    .pullRequest: "Submit the review — a verdict and a comment with it"
                ]
            ),
            // Live only in the comments layer, with the cursor on a proposal to the developer. Its
            // chip sits after ⌘⏎'s because the bar lays rows out in table order.
            Entry(
                [KeyInput(.x)],
                hints: [
                    .proposal: Hint(label: "reject", order: 4),
                    .outdatedProposal: Hint(label: "reject", order: 3)
                ],
                description: [.comments: "Reject the selected proposal"]
            ),
            Entry(
                [KeyInput(.questionMark)],
                pointerPath: KeyInput(.questionMark),
                hints: [
                    .fileList: Hint(label: "keys", order: 7),
                    .diff: Hint(label: "keys", order: 5),
                    .diffLines: Hint(label: "keys", order: 4)
                ],
                description: [.anywhere: "Show or hide the shortcuts"]
            )
        ],
        menuItems: [
            // The app menu comes before File, so the pane the reviewer opens with ⌘, leads
            // this listing (*Menu bar*).
            MenuItem(caps: ["⌘,"], description: "Settings…"),
            // SwiftUI's own `.newItem`, deliberately left in place: a new window opens on the
            // chooser, and `Esc` out of the file list goes back to it.
            MenuItem(caps: ["⌘N"], description: "New Window"),
            MenuItem(caps: ["⌘O"], description: "Open Repository…"),
            // The front door to a pull request. Only an item that carries a key
            // equivalent belongs here — the legend documents keys, and one without has none.
            MenuItem(caps: ["⇧⌘O"], description: "Open Pull Request…"),
            // Asks the surface in front of the reviewer for its state again (issue #56).
            MenuItem(caps: ["⌘R"], description: "Refresh"),
            MenuItem(caps: ["⌘Z"], description: "Undo the last edit"),
            MenuItem(caps: ["⇧⌘Z"], description: "Redo what you undid while typing"),
            MenuItem(caps: ["⌘C"], description: "Copy the selected code")
        ]
    )
}
