import ComposableArchitecture
import ConcurrencyExtras
import Models
import SwiftUI
import Testing

@testable import ReviewUI

/// What the app *says* about its keys, asserted without rendering anything: these are the rows
/// the hint bar and the `?` overlay draw, string for string.
///
/// The first suite is the one this could not have had while the legend was its own keymap:
/// `ReviewFeature.keymap` says what is bound, so "described" and "bound" can be held against
/// each other instead of both being claimed here (ADR-008).
@Suite("Key legend", .tags(.keymapLegend))
struct KeyLegendTests {
    private let legend = KeyLegend.review

    // MARK: - The legend and the keymap cover each other

    @Test("Every bound key is described, and every described key is bound")
    func theLegendAndTheKeymapAgree() {
        // A key with no description is invisible to the `?` reference — the one bug neither
        // table can report on its own.
        #expect(Set(legend.entries.flatMap(\.inputs)) == Set(ReviewFeature.keymap.keys))
    }

    @Test("No key is described twice under one heading")
    func aKeyIsDescribedOncePerHeading() {
        // A key may earn a second entry when a layer narrows it — `Esc` saves in a session
        // while `h` and `←` move the caret — but never two lines under the same heading.
        var seen: Set<String> = []
        for entry in legend.entries {
            for (group, _) in entry.description {
                for input in entry.inputs {
                    #expect(seen.insert("\(group.rawValue) \(input.cap)").inserted)
                }
            }
        }
    }

    @Test("An entry's keys all stand for the one thing the entry describes")
    func anEntryIsOneDispatch() {
        for entry in legend.entries {
            let dispatches = Set(entry.inputs.compactMap { ReviewFeature.keymap[$0] })
            #expect(dispatches.count == 1, "\(entry.inputs.map(\.cap)) describes \(dispatches)")
        }
    }

    @Test("Every dispatch the reducer can receive has an entry that describes it")
    func everyDispatchIsDescribed() {
        let described = Set(legend.entries.flatMap(\.inputs).compactMap { ReviewFeature.keymap[$0] })

        #expect(described == Set(ReviewFeature.keymap.values))
    }

    @Test("What the bar shows is a subset of what the entry is bound to")
    func barInputsAreARealSubset() {
        for entry in legend.entries {
            #expect(Set(entry.barInputs).isSubset(of: Set(entry.inputs)))
        }
    }

    @Test("A chip that is a pointer path stands for a key that entry really answers to")
    func aPointerPathIsOneOfTheEntrysKeys() {
        for entry in legend.entries {
            guard let press = entry.pointerPath else { continue }
            #expect(entry.inputs.contains(press))
        }
    }

    @Test("Every entry says something under at least one heading")
    func noEntryIsSilent() {
        for entry in legend.entries {
            #expect(entry.description.isEmpty == false, "\(entry.inputs.map(\.cap)) is described nowhere")
        }
    }

    @Test("A hint's context is one the entry's keys are actually live in")
    func hintsAreOnlyClaimedWhereTheKeyActs() {
        for entry in legend.entries {
            for context in entry.hints.keys {
                let state = state(for: context)
                #expect(
                    entry.inputs.contains { state.handles($0) },
                    "\(entry.inputs.map(\.cap)) is hinted in \(context) but inert there"
                )
            }
        }
    }

    @Test("Each context's hints are declared in the order the bar lays them out")
    func hintOrdersFollowTheTable() {
        for context in HintContext.allCases {
            let orders = legend.entries.compactMap { $0.hints[context]?.order }
            #expect(orders == orders.sorted())
        }
    }

    // MARK: - The hint bar's rows

    @Test("The file list row lists files, the diff, the mark, the note and the shortcuts")
    func theFileListRowMatchesTheDesign() {
        #expect(legend.row(for: .fileList) == [
            KeyLegend.Chip(caps: ["j/k", "↓/↑"], label: "files"),
            KeyLegend.Chip(caps: ["↩"], label: "diff"),
            KeyLegend.Chip(caps: ["space"], label: "viewed"),
            // One label for both kinds of review: the row is a property of the context, and from
            // here the remark is about the file whichever it is (ADR-008, ADR-010).
            KeyLegend.Chip(caps: ["i"], label: "note"),
            KeyLegend.Chip(caps: ["f"], label: "filter"),
            KeyLegend.Chip(caps: ["/"], label: "find"),
            KeyLegend.Chip(caps: ["esc"], label: "reviews"),
            KeyLegend.Chip(caps: ["?"], label: "keys", press: KeyInput(.questionMark))
        ])
    }

    @Test("The diff row lists hunks, the mark, editing, scrolling, the way back and the shortcuts")
    func theDiffRowMatchesTheDesign() {
        #expect(legend.row(for: .diff) == [
            KeyLegend.Chip(caps: ["j/k", "↓/↑"], label: "hunks"),
            KeyLegend.Chip(caps: ["space"], label: "viewed"),
            KeyLegend.Chip(caps: ["i"], label: "edit"),
            KeyLegend.Chip(caps: ["⌃j/⌃k", "⌃↓/⌃↑"], label: "scroll"),
            KeyLegend.Chip(caps: ["esc"], label: "back"),
            KeyLegend.Chip(caps: ["?"], label: "keys", press: KeyInput(.questionMark))
        ])
    }

    @Test("The line layer's row lists its cursor, the stage, editing and the way back")
    func theLineRowMatchesTheDesign() {
        #expect(legend.row(for: .diffLines) == [
            KeyLegend.Chip(caps: ["j/k", "↓/↑"], label: "lines"),
            KeyLegend.Chip(caps: ["space"], label: "stage"),
            // The same chip the diff's row carries: `i` opens here too, at the cursor's line
            // rather than at the hunk's first change (ADR-010).
            KeyLegend.Chip(caps: ["i"], label: "edit"),
            KeyLegend.Chip(caps: ["esc"], label: "back"),
            KeyLegend.Chip(caps: ["?"], label: "keys", press: KeyInput(.questionMark))
        ])
    }

    @Test("A session and the overlay each shrink the row to the keys still live")
    func theSingleKeyContextsMatchTheDesign() {
        // Both are near-empty by design: the row *is* the statement that nothing else acts
        // (ADR-008). Insert names both of its exits, because one writes the file and the other throws
        // the typing away — a row naming only one would leave the more dangerous half unsaid (ADR-008).
        #expect(legend.row(for: .diffInsert) == [
            KeyLegend.Chip(caps: ["esc"], label: "discard"),
            KeyLegend.Chip(caps: ["⌘↩"], label: "save")
        ])
        #expect(legend.row(for: .help) == [KeyLegend.Chip(caps: ["esc"], label: "close")])
        // Array order, not the numeric `order` field, decides a chip's position (`row(for:)`
        // appends as it walks `entries`) — the bare `Return` entry precedes the Esc-alone one.
        #expect(legend.row(for: .fileSearch) == [
            KeyLegend.Chip(caps: ["↩"], label: "keep"),
            KeyLegend.Chip(caps: ["esc"], label: "clear")
        ])
    }

    @Test("Every context has a row")
    func everyContextHasARow() {
        for context in HintContext.allCases {
            #expect(legend.row(for: context).isEmpty == false)
        }
    }

    @Test("The arrow keys are chips of their own, and hjkl's letters are not repeated")
    func arrowsAppearOnTheBarAndTheirLettersDoNot() {
        let caps = HintContext.allCases.flatMap { legend.row(for: $0).flatMap(\.caps) }

        // The arrows are aliases, not a hidden second keymap (ADR-008): they earn a chip
        // so a reviewer who reaches for them sees they are supported.
        #expect(caps.contains("↓/↑"))
        // `l`, `h`, `←` and `→` are listed in the overlay only — the bar's criterion is the
        // context's *primary* keys.
        for cap in ["l", "h", "←", "→"] {
            #expect(caps.contains(cap) == false)
        }
    }

    @Test("Only the ? chip is a pointer path, and it is one in both panes")
    func onlyTheToggleChipCarriesAPress() throws {
        // The bar turns a chip carrying a press into a button. Deciding that by comparing caps
        // instead would rewire silently the moment `?` gains an alias or shares an order.
        for context in [HintContext.fileList, .diff] {
            let toggle = try #require(legend.row(for: context).first { $0.caps == ["?"] })
            #expect(toggle.press == KeyInput(.questionMark))
        }

        for context in HintContext.allCases {
            for chip in legend.row(for: context) where chip.caps != ["?"] {
                #expect(chip.press == nil)
            }
        }
    }

    @Test("Scrolling is offered in the diff only, never over the pane that is not focused")
    func scrollChipsAreDiffOnly() {
        #expect(legend.row(for: .diff).contains { $0.caps == ["⌃j/⌃k", "⌃↓/⌃↑"] })
        // The comment layer is in this list for a reason of its own: the popover hangs on a row of a
        // `LazyVStack`, so the pane must not move under it.
        let silentContexts: [HintContext] = [
            .fileList, .diffInsert, .comments, .commentDraft, .proposal, .outdatedProposal, .reviewerHint,
            .verdict, .verdictComment, .help
        ]
        for context in silentContexts {
            #expect(legend.row(for: context).contains(where: { $0.label == "scroll" }) == false)
        }
        // The card is the one layer that scrolls without the diff moving: its `j`/`k` step its own
        // description, and the half page is silent there (ADR-008).
        #expect(legend.row(for: .info) == [
            KeyLegend.Chip(caps: ["j/k", "↓/↑"], label: "scroll"),
            KeyLegend.Chip(caps: ["esc"], label: "close")
        ])
    }

    // MARK: - The overlay's listing

    @Test("The overlay lists every key under the thing it acts on")
    func theOverlayMatchesTheDesign() {
        #expect(legend.groups() == [
            // The keys that read the same wherever they are live, leading the card because it is
            // where a reviewer's eye should start (ADR-008).
            KeyLegend.Section(title: "Anywhere", chips: [
                KeyLegend.Chip(caps: ["j", "↓"], label: "Next file, hunk, change line or comment"),
                KeyLegend.Chip(caps: ["k", "↑"], label: "The previous one"),
                KeyLegend.Chip(caps: ["l", "→"], label: "One step in — the file list, the diff, then a hunk's lines"),
                KeyLegend.Chip(caps: ["esc", "h", "←"], label: "One step out"),
                KeyLegend.Chip(caps: ["?"], label: "Show or hide the shortcuts")
            ]),
            KeyLegend.Section(title: "Changed Files", chips: [
                KeyLegend.Chip(caps: ["↩"], label: "Go to the diff"),
                KeyLegend.Chip(caps: ["space"], label: "Mark the file viewed"),
                // One line each rather than a second under *Pull request*: from a file row both
                // kinds of review mean the same thing by the key (ADR-010).
                KeyLegend.Chip(caps: ["i"], label: "Write about the whole file — at the top of it, or as a comment"),
                KeyLegend.Chip(caps: ["t"], label: "Add a review TODO at the top of the file — or a comment on it"),
                KeyLegend.Chip(caps: ["f"], label: "Show only the files you have not viewed, or all of them"),
                KeyLegend.Chip(caps: ["/"], label: "Find a file by name"),
                // `esc` alone: `h` and `←` stop at the outermost ring rather than closing the review.
                KeyLegend.Chip(caps: ["esc"], label: "Leave the review and go back to the list of reviews")
            ]),
            KeyLegend.Section(title: "Diff", chips: [
                KeyLegend.Chip(caps: ["↩"], label: "Fold or unfold the hunk"),
                KeyLegend.Chip(caps: ["space"], label: "Mark the hunk viewed"),
                KeyLegend.Chip(caps: ["i"], label: "Edit the hunk"),
                KeyLegend.Chip(caps: ["t"], label: "Add a review TODO above the hunk"),
                KeyLegend.Chip(caps: ["o"], label: "Open the file in Xcode, at the line you are reading"),
                KeyLegend.Chip(caps: ["⌃j", "⌃↓"], label: "Scroll down half a page"),
                KeyLegend.Chip(caps: ["⌃k", "⌃↑"], label: "Scroll up half a page"),
                // The working-tree half of ⌘⏎, beside its pull-request half below — approve is
                // the review's own terminal act, offered where a working tree has one (ADR-009).
                KeyLegend.Chip(caps: ["⌘↩"], label: "Approve the local review — commit what is marked viewed")
            ]),
            KeyLegend.Section(title: "Line staging", chips: [
                KeyLegend.Chip(caps: ["space"], label: "Stage or unstage the line under the cursor"),
                KeyLegend.Chip(caps: ["i"], label: "Edit the hunk, opening at the line under the cursor"),
                KeyLegend.Chip(caps: ["t"], label: "Add a review TODO above the line under the cursor")
            ]),
            // The layer a pull request has and a working tree does not (issue #58). `Esc` reads as
            // one line because it is one key: it unwinds the composer, then the layer.
            KeyLegend.Section(title: "Comments", chips: [
                KeyLegend.Chip(caps: ["i"], label: "Reply to the selected comment, or edit the selected proposal"),
                KeyLegend.Chip(caps: ["c"], label: "Show the comments on this file"),
                KeyLegend.Chip(caps: ["esc", "h", "←"], label: "Discard what you have typed, or close the comments"),
                KeyLegend.Chip(caps: ["⌘↩"], label: "Save the draft, accept a proposal, or tick off a hint"),
                KeyLegend.Chip(caps: ["x"], label: "Reject the selected proposal")
            ]),
            // `Esc` alone: `h` and `←` move the caret in a session rather than leaving it. ⌘⏎ is
            // beside it because the two are one pair — what one keeps, the other throws away.
            KeyLegend.Section(title: "Editing", chips: [
                KeyLegend.Chip(caps: ["esc"], label: "Throw the typed edit away and leave the editor"),
                KeyLegend.Chip(caps: ["⌘↩"], label: "Write the edit into the file and leave the editor")
            ]),
            // The keys a working tree does not have, or means something else there. The reference
            // is the only surface that names them, which is what makes this listing the whole of
            // their visibility (ADR-008).
            KeyLegend.Section(title: "Pull request", chips: [
                // `i` and `t` earn a second line here because their meaning changes: there is no file
                // to type into, so both open a comment (ADR-010).
                KeyLegend.Chip(caps: ["i"], label: "Comment on the hunk, with its lines as a suggestion"),
                KeyLegend.Chip(caps: ["t"], label: "Comment on the hunk"),
                // `o` too: there is no file on this Mac to open, so it opens the pull request itself.
                KeyLegend.Chip(caps: ["o"], label: "Open the pull request on github.com, at this file"),
                KeyLegend.Chip(
                    caps: ["r"],
                    label: "Show only changes since your last review, or the whole pull request"
                ),
                KeyLegend.Chip(caps: ["⌘↩"], label: "Submit the review — a verdict and a comment with it")
            ]),
            // An item carrying no key equivalent stays out of this listing: it is about keys.
            KeyLegend.Section(title: "Menu bar", chips: [
                KeyLegend.Chip(caps: ["⌘,"], label: "Settings…"),
                KeyLegend.Chip(caps: ["⌘N"], label: "New Window"),
                KeyLegend.Chip(caps: ["⌘O"], label: "Open Repository…"),
                KeyLegend.Chip(caps: ["⇧⌘O"], label: "Open Pull Request…"),
                KeyLegend.Chip(caps: ["⌘R"], label: "Refresh"),
                KeyLegend.Chip(caps: ["⌘Z"], label: "Undo the last edit"),
                KeyLegend.Chip(caps: ["⇧⌘Z"], label: "Redo what you undid while typing"),
                KeyLegend.Chip(caps: ["⌘C"], label: "Copy the selected code")
            ])
        ])
    }

    @Test("The card's two columns hold every heading exactly once")
    func theColumnsCoverTheListing() {
        let columns = legend.columns()

        #expect(columns.leading.map(\.title) == ["Anywhere", "Changed Files", "Diff", "Line staging"])
        #expect(columns.trailing.map(\.title) == ["Comments", "Editing", "Pull request", "Menu bar"])
        #expect(columns.leading + columns.trailing == legend.groups())
    }

    @Test("The pull request's keys are described in the reference and claimed on no bar row")
    func thePullRequestKeysCarryNoChips() {
        // The bar's row is a property of the *context*, and its contexts answer focus rather than
        // what kind of thing is under review: a chip that appeared because the review is a pull
        // request would make the row a property of the review (ADR-008).
        let pullRequestKeys = legend.entries
            .filter { $0.description.keys.contains(.pullRequest) }
            .flatMap(\.inputs)

        // `i`, `t` and ⌘⏎ are here too, because a pull request changes what they mean — and they keep
        // the chips they have, which is exactly the distinction this test draws. `o` joins `r` and
        // `c` on the other side of it: bound in both modes, but never hinted in either.
        #expect(Set(pullRequestKeys) == [
            KeyInput(.r), KeyInput(.return, [.command]), KeyInput(.i), KeyInput(.t), KeyInput(.o)
        ])
        for context in HintContext.allCases {
            for chip in legend.row(for: context) {
                // `c` and `o` join `r`: each is found some other way — the gutter markers, the
                // tree's counts, the diff band's own path — not through a chip that appeared
                // because the review is a pull request.
                #expect(chip.caps.contains(where: { ["r", "c", "o"].contains($0) }) == false)
            }
        }
        // ⌘⏎ is the one key of this group with chips, each claimed by a context rather than by the review's kind:
        // something typed is open, or the cursor is on one of Claude Code's notes (ADR-008).
        let saving = HintContext.allCases.filter { context in
            legend.row(for: context).contains { $0.caps == ["⌘↩"] }
        }
        #expect(saving == [.diffInsert, .commentDraft, .proposal, .reviewerHint, .verdictComment])
    }

    @Test("The comment layer's rows advertise its keys, and the composer's only the two that leave it")
    func theCommentRowsMatchTheDesign() {
        #expect(legend.row(for: .comments) == [
            KeyLegend.Chip(caps: ["j/k", "↓/↑"], label: "comments"),
            KeyLegend.Chip(caps: ["i"], label: "reply"),
            KeyLegend.Chip(caps: ["esc"], label: "close")
        ])
        // Near-empty by design: the row *is* the statement that nothing else acts (ADR-008), and
        // it says which of the two keys keeps the words and which throws them away.
        #expect(legend.row(for: .commentDraft) == [
            KeyLegend.Chip(caps: ["esc"], label: "discard"),
            KeyLegend.Chip(caps: ["⌘↩"], label: "save")
        ])
    }

    @Test("The popover's rows follow the cursor: a proposal can be accepted, edited and rejected, a stale one only rejected, a hint ticked off", .tags(.proposalJudgement, .reviewerHints))
    func theProposalRowsMatchTheDesign() {
        #expect(legend.row(for: .proposal) == [
            KeyLegend.Chip(caps: ["j/k", "↓/↑"], label: "comments"),
            KeyLegend.Chip(caps: ["i"], label: "edit"),
            KeyLegend.Chip(caps: ["esc"], label: "close"),
            KeyLegend.Chip(caps: ["⌘↩"], label: "accept"),
            KeyLegend.Chip(caps: ["x"], label: "reject")
        ])
        // Only `x` acts on a proposal that no longer fits the diff: `⌘⏎` and `i` would post words
        // against a line they were not written for.
        #expect(legend.row(for: .outdatedProposal) == [
            KeyLegend.Chip(caps: ["j/k", "↓/↑"], label: "comments"),
            KeyLegend.Chip(caps: ["esc"], label: "close"),
            KeyLegend.Chip(caps: ["x"], label: "reject")
        ])
        // A hint is the reviewer's to read, so there is nothing to post, edit or turn down.
        #expect(legend.row(for: .reviewerHint) == [
            KeyLegend.Chip(caps: ["j/k", "↓/↑"], label: "comments"),
            KeyLegend.Chip(caps: ["esc"], label: "close"),
            KeyLegend.Chip(caps: ["⌘↩"], label: "done")
        ])
    }

    @Test("The verdict prompt's row is the card's own three words")
    func theVerdictRowMatchesTheDesign() {
        #expect(legend.row(for: .verdict) == [
            KeyLegend.Chip(caps: ["j/k", "↓/↑"], label: "choose"),
            KeyLegend.Chip(caps: ["↩"], label: "submit"),
            KeyLegend.Chip(caps: ["esc"], label: "cancel")
        ])
    }

    @Test("The box inside the card advertises only the two keys that leave it", .tags(.verdictComment))
    func theVerdictCommentRowMatchesTheDesign() {
        // `j`, `k` and `↩` are letters and a newline in the box, so the row they belong to is the
        // one behind it (ADR-008).
        #expect(legend.row(for: .verdictComment) == [
            KeyLegend.Chip(caps: ["esc"], label: "back"),
            KeyLegend.Chip(caps: ["⌘↩"], label: "submit")
        ])
    }

    @Test("The menu bar's described items are exactly these eight")
    func theMenuItemsMatchTheDesign() {
        // Pinned as literals so an item added to `CodeReviewApp`'s commands has to be described
        // here on purpose — or left out on purpose, as a cap-less item must be: this listing has
        // nothing to show for one.
        #expect(legend.menuItems.map(\.caps) == [
            ["⌘,"], ["⌘N"], ["⌘O"], ["⇧⌘O"], ["⌘R"], ["⌘Z"], ["⇧⌘Z"], ["⌘C"]
        ])
        #expect(legend.menuItems.map(\.description) == [
            "Settings…",
            "New Window",
            "Open Repository…",
            "Open Pull Request…",
            "Refresh",
            "Undo the last edit",
            "Redo what you undid while typing",
            "Copy the selected code"
        ])
    }

    @Test("A menu item is described and bound to nothing at all")
    func menuItemsReachNoKeymapRow() {
        // A menu shortcut fires ahead of the responder chain: giving one a review binding
        // would take the key away from the menu (ADR-008).
        for item in legend.menuItems {
            #expect(ReviewFeature.keymap.keys.map(\.cap).contains(where: { item.caps.contains($0) }) == false)
        }
    }

    // MARK: - How a row is resolved

    @Test("A row's order and its merged caps come from the table, not from a dictionary")
    func rowsAreResolvedFromTheTableAlone() {
        // The hints are held in a dictionary, so nothing but the `entries` array may be
        // allowed to decide what the bar lays out first, or in which order a pair merges.
        let pair = [HintContext.diff: KeyLegend.Hint(label: "pair", order: 0)]
        let table = KeyLegend(
            entries: [
                KeyLegend.Entry([KeyInput(.j), KeyInput(.downArrow)], hints: pair, description: [:]),
                KeyLegend.Entry([KeyInput(.k), KeyInput(.upArrow)], hints: pair, description: [:]),
                KeyLegend.Entry(
                    [KeyInput(.questionMark)],
                    pointerPath: KeyInput(.questionMark),
                    hints: [.diff: KeyLegend.Hint(label: "later", order: 1)],
                    description: [:]
                )
            ],
            menuItems: []
        )

        #expect(table.row(for: .diff) == [
            KeyLegend.Chip(caps: ["j/k", "↓/↑"], label: "pair"),
            KeyLegend.Chip(caps: ["?"], label: "later", press: KeyInput(.questionMark))
        ])
        #expect(table.row(for: .fileList).isEmpty)
    }

    @Test("Chips sharing an order but disagreeing on their shape are reported, not merged badly")
    func aMismatchedMergeIsReported() {
        let table = KeyLegend(
            entries: [
                KeyLegend.Entry(
                    [KeyInput(.j), KeyInput(.downArrow)],
                    hints: [.diff: KeyLegend.Hint(label: "pair", order: 0)],
                    description: [:]
                ),
                KeyLegend.Entry(
                    [KeyInput(.k)],
                    hints: [.diff: KeyLegend.Hint(label: "pair", order: 0)],
                    description: [:]
                )
            ],
            menuItems: []
        )

        let reporter = CollectedIssues()
        let row = withIssueReporters([reporter]) { table.row(for: .diff) }

        // Zipping a mismatch would silently drop a cap; the first chip is kept instead.
        #expect(row == [KeyLegend.Chip(caps: ["j", "↓"], label: "pair")])
        #expect(reporter.messages.value == ["Chips sharing a hint order must agree on their caps and their label"])
    }

    /// The state each context is the bar's answer for, so a hint can be checked against the
    /// keymap's own idea of what is live there.
    private func state(
        for context: HintContext,
        sourceLocation: SourceLocation = #_sourceLocation
    ) -> ReviewFeature.State {
        // The comment layer and the verdict prompt only exist over a pull request, so their
        // contexts need the fixture that is one.
        let needsPullRequest: Set<HintContext> = [
            .comments, .commentDraft, .proposal, .outdatedProposal, .reviewerHint, .verdict, .verdictComment, .info
        ]
        var state = ReviewFeature.State.loaded(
            needsPullRequest.contains(context) ? .pullRequest : .mixedChanges,
            focus: context == .fileList ? .fileList : .diff
        )
        switch context {
        case .fileList, .diff:
            break

        case .verdict:
            state.submit = SubmitReviewFeature.State(review: state.review)

        case .verdictComment:
            state.submit = SubmitReviewFeature.State(review: state.review)
            state.submit?.setWriting(true)

        case .comments, .commentDraft:
            state.diff.toggleComments()
            #expect(state.diff.comments != nil, "a fixture with no threads checks nothing here", sourceLocation: sourceLocation)
            guard context == .commentDraft else { break }
            state.diff.comments?.openDraft(replying: true, seedingHunk: nil, at: nil)
            #expect(state.diff.comments?.hasDraft == true, sourceLocation: sourceLocation)

        case .proposal, .outdatedProposal, .reviewerHint:
            let path = state.selectedFileID ?? ""
            let claude = ReviewThread.Comment(
                id: "claude",
                author: "Claude",
                body: "words",
                createdAt: .distantPast,
                proposal: ReviewThread.Proposal(
                    audience: context == .reviewerHint ? .reviewer : .developer,
                    priority: .medium,
                    state: .proposed
                )
            )
            state.writeThreads(state.threads + [
                ReviewThread(
                    id: "claude",
                    path: path,
                    anchor: .line(1, side: .new),
                    isOutdated: context == .outdatedProposal,
                    comments: [claude]
                )
            ])
            state.diff.toggleComments()
            state.diff.comments?.select("claude")
            #expect(state.diff.comments?.selection == "claude", "the cursor never reached the proposal", sourceLocation: sourceLocation)

        case .diffLines:
            state.diff.enterLineLayer()
            // The layer the hint is claimed for is the layer `dispatch(for:)` reads, so a helper
            // that left `focus` on `.diff` would make both guards in it unreachable from here.
            state.setFocus(.lines)

        case .diffInsert:
            state.enterInsert()
            #expect(state.focus == .insert, "a fixture that never reaches insert checks nothing here", sourceLocation: sourceLocation)

        case .info:
            state.toggleInfo()
            #expect(state.isInfoVisible, "a fixture with no facts checks nothing here", sourceLocation: sourceLocation)

        case .help:
            state.toggleHelp()

        case .tour:
            state.tourStep = .welcome

        case .fileSearch:
            state.fileTree.startSearch()
        }
        return state
    }
}

/// Catches what `reportIssue` was handed instead of letting it fail the run, so a guard that is
/// *meant* to report can be asserted on rather than tolerated as a known issue.
private final class CollectedIssues: IssueReporter {
    let messages = LockIsolated<[String]>([])

    func reportIssue(
        _ message: @autoclosure () -> String?,
        severity: IssueSeverity,
        fileID: StaticString,
        filePath: StaticString,
        line: UInt,
        column: UInt
    ) {
        let message = message()
        messages.withValue { $0.append(message ?? "") }
    }
}
