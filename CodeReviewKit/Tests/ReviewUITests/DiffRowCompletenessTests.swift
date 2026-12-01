import Foundation
import Models
import Testing

@testable import ReviewUI

/// The report behind this suite: a Swift file whose second hunk rendered only down to one of its
/// added lines, with the rest of the hunk missing — and a `j`/`k` onto that hunk, or a window
/// resize, bringing the absent rows back. Both remedies are re-layouts, so what has to be ruled
/// out first is the data: if every line reaches `hunkContents`, nothing below the view can be
/// dropping them.
///
/// The patch is modelled on a real one, because the shape is the point — two change runs split by
/// five context lines, an added block long enough to outrun a viewport, and a non-ASCII em dash in
/// a doc comment, which is where an offset-based renderer would lose the rest of the line.
@Suite("Diff row completeness")
@MainActor
struct DiffRowCompletenessTests {
    private static let path = "Sources/FeatureChatUI/Shared/MessagesListView/Components/MessageRow.swift"

    private static let patch = #"""
        diff --git a/Sources/FeatureChatUI/Shared/MessagesListView/Components/MessageRow.swift b/Sources/FeatureChatUI/Shared/MessagesListView/Components/MessageRow.swift
        index 6b40d3b..40d3a10 100644
        --- a/Sources/FeatureChatUI/Shared/MessagesListView/Components/MessageRow.swift
        +++ b/Sources/FeatureChatUI/Shared/MessagesListView/Components/MessageRow.swift
        @@ -38,7 +38,7 @@ struct MessageRow<Avatar: View>: View {

             private var ownMessage: some View {
                 VStack(alignment: .trailing, spacing: 4) {
        -            bubble
        +            messageContent
                         .frame(maxWidth: .infinity, alignment: .trailing)
                         .padding(.leading, Layout.bubbleLeadingOffset)
                     timestamp
        @@ -50,7 +50,7 @@ struct MessageRow<Avatar: View>: View {
                     senderName
                     HStack(alignment: .bottom, spacing: Layout.horizontalSpacing) {
                         avatarColumn
        -                bubble
        +                messageContent
                         Spacer(minLength: 0)
                     }
                     timestamp
        @@ -59,17 +59,36 @@ struct MessageRow<Avatar: View>: View {

             // MARK: - Bausteine

        -    /// Message text including bubble background and context menu.
        -    private var bubble: some View {
        +    /// Attachments stand on their own; only text is wrapped in a bubble.
        +    ///
        +    /// A photo carries its own rounded shape, so putting it inside a bubble would only add a second
        +    /// rounding around it — and a tail reads as pointing at the photo rather than at the message.
        +    private var messageContent: some View {
        +        VStack(alignment: content.isOwnMessage ? .trailing : .leading, spacing: 4) {
        +            if !content.attachments.isEmpty {
        +                MessageAttachmentsView(attachments: content.attachments)
        +            }
        +            if showsTextBubble {
        +                textBubble
        +            }
        +        }
        +        .modifier(MessageContextMenu(
        +            onEditButtonTapped: onEditButtonTapped,
        +            onDeleteButtonTapped: onDeleteButtonTapped
        +        ))
        +    }
        +
        +    /// Only a captionless attachment message has no bubble; a deleted one still shows its tombstone.
        +    private var showsTextBubble: Bool {
        +        content.attachments.isEmpty || !content.text.isEmpty
        +    }
        +
        +    private var textBubble: some View {
                 messageText
                     .foregroundStyle(content.isOwnMessage ? .white : .primary)
                     .padding(.horizontal, 12)
                     .padding(.vertical, 6)
                     .background(BubbleShape(tailSide: tailSide).fill(bubbleFill))
        -            .modifier(MessageContextMenu(
        -                onEditButtonTapped: onEditButtonTapped,
        -                onDeleteButtonTapped: onDeleteButtonTapped
        -            ))
             }

             private var messageText: Text {
        """#

    private static var hunks: [DiffHunk] {
        guard case let .text(hunks) = UnifiedDiff.combine(UnifiedDiff.parse(patch)) else { return [] }
        return hunks
    }

    private static func state(focus: ReviewFeature.Focus = .diff) -> ReviewFeature.State {
        let review = ReviewRef.workingTree(WorkingTreeGrants.grantForTesting(URL(filePath: "/reported")))
        var state = ReviewFeature.State(review: review)
        state.setFocus(focus)
        state.apply(ChangeSet(files: [ChangedFile(path: path, change: .modified, diff: UnifiedDiff.combine(UnifiedDiff.parse(patch)))]))
        return state
    }

    // MARK: - The parser

    @Test("The reported patch parses as three whole hunks")
    func patchParsesWhole() throws {
        let hunks = Self.hunks

        #expect(hunks.map(\.lines.count) == [8, 8, 42])
        // The header's own counts, against the lines actually taken: a hunk that lost its tail
        // would still carry the header that promises it.
        for hunk in hunks {
            #expect(hunk.lines.count(where: { $0.kind != .addition }) == hunk.oldCount)
            #expect(hunk.lines.count(where: { $0.kind != .removal }) == hunk.newCount)
        }
    }

    @Test("The line the display stopped at is not the last line the third hunk parses")
    func parsingDoesNotStopAtTheAttachmentsView() throws {
        let third = try #require(Self.hunks.last)
        let attachments = try #require(third.lines.firstIndex { $0.text.contains("MessageAttachmentsView") })

        #expect(third.lines.count - attachments == 30)
        #expect(third.lines.last?.text.contains("private var messageText") == true)
    }

    // MARK: - What the pane is handed

    @Test("Every line of every hunk reaches the diff pane, in order")
    func everyLineReachesThePane() {
        let rows = Self.state().diff.hunkContents

        let expected = Self.hunks.flatMap { hunk in
            [HunkContent.id(filename: Self.path, hunkID: hunk.id, run: nil)] + hunk.lines.map { HunkContent.Line.id(filename: Self.path, hunkID: hunk.id, line: $0.id) }
        }
        #expect(rows.rowIDs == expected)
    }

    @Test("No row id repeats — a LazyVStack drops the second one silently")
    func rowIDsAreUnique() {
        let ids = Self.state().diff.hunkContents.rowIDs

        #expect(Set(ids).count == ids.count)
    }

    /// The remedy that made the missing rows appear is a re-layout, not a state change: what the
    /// pane is handed has to be the same list before and after the highlight moves onto the hunk.
    @Test("Moving the highlight onto a hunk changes only which rows are marked, never which exist")
    func highlightingAHunkAddsNoRows() throws {
        var state = Self.state()
        let before = state.diff.hunkContents

        state.diff.highlight(2)
        let after = state.diff.hunkContents

        #expect(before.map(\.id) == after.map(\.id))
        #expect(before.map(\.heading) == after.map(\.heading))
        #expect(before.map { $0.lines.map(\.line) } == after.map { $0.lines.map(\.line) })
        #expect(after.filter { $0.selection == .active }.allSatisfy { $0.hunkID == 2 })
    }

    /// Same list whichever pane holds the focus, and whichever hunk `apply` opened on: the
    /// symptom appeared on selecting the file, before any key had moved.
    @Test("Selecting the file hands over the whole diff before a key is pressed")
    func selectingTheFileHandsOverTheWholeDiff() {
        let onSelection = Self.state(focus: .fileList).diff.hunkContents
        let onDiff = Self.state(focus: .diff).diff.hunkContents

        #expect(onSelection.map(\.id) == onDiff.map(\.id))
        #expect(onSelection.rowIDs.count == 3 + Self.hunks.reduce(0) { $0 + $1.lines.count })
    }

    // MARK: - A residue pseudo-hunk (issue #86)

    @Test("A residue hunk's banner and removal row reach the pane with ids no other hunk repeats", .tags(.residueRows))
    func residueRowsReachThePaneWithUniqueIDs() {
        let ordinary = DiffHunk(
            id: 0,
            oldStart: 1,
            oldCount: 1,
            newStart: 1,
            newCount: 1,
            heading: "",
            lines: [.removal(0, old: 1, "before"), .addition(1, new: 1, "after")]
        )
        let residue = DiffHunk(
            id: 1,
            oldStart: 5,
            oldCount: 1,
            newStart: 3,
            newCount: 0,
            heading: "",
            lines: [.removal(0, old: 5, "staged only")],
            isIndexResidue: true
        )
        let review = ReviewRef.workingTree(WorkingTreeGrants.grantForTesting(URL(filePath: "/reported")))
        var state = ReviewFeature.State(review: review)
        state.setFocus(.diff)
        state.apply(ChangeSet(files: [
            ChangedFile(path: "a.txt", change: .modified, diff: .text([ordinary, residue]))
        ]))

        let rows = state.diff.hunkContents
        let ids = rows.rowIDs

        #expect(Set(ids).count == ids.count)
        #expect(ids == [
            HunkContent.id(filename: "a.txt", hunkID: 0, run: nil), HunkContent.Line.id(filename: "a.txt", hunkID: 0, line: 0), HunkContent.Line.id(filename: "a.txt", hunkID: 0, line: 1),
            HunkContent.id(filename: "a.txt", hunkID: 1, run: nil), HunkContent.Line.id(filename: "a.txt", hunkID: 1, line: 0)
        ])
    }

    // MARK: - The runs the third hunk splits into

    /// The hunk that truncated is the one with two change runs — the shape a part-staged hunk
    /// renders as — so its row list is checked against the split partition as well: five context
    /// lines separate the runs, and those lines belong to the first run's trailing context,
    /// rendered once.
    @Test("The third hunk's two change runs cover every line exactly once")
    func changeRunsCoverTheHunk() throws {
        let third = try #require(Self.hunks.last)
        let runs = third.changeRuns

        #expect(runs.count == 2)
        #expect(runs[0].lineIndices == 3 ..< 30)
        #expect(runs[1].lineIndices == 35 ..< 39)
    }

    /// A run's own text carrying a multi-byte character is where an offset-based renderer would
    /// lose the rest of the line — the em dash in the added doc comment.
    @Test("Every token run stays inside the line it colours, em dash included")
    func tokenRunsStayInsideTheirLine() throws {
        let hunks = Self.hunks
        let third = try #require(hunks.last)
        #expect(third.lines.contains { $0.text.contains("—") })

        for hunk in hunks {
            let runs = DiffSyntax.runs(of: hunk, language: .swift)
            for line in hunk.lines {
                let limit = line.text.utf16.count
                for run in runs[line.id] ?? [] {
                    #expect(run.range.lowerBound >= 0)
                    #expect(run.range.upperBound <= limit)
                }
            }
        }
    }
}
