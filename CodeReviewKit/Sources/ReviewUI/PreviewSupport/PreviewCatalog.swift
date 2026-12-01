#if DEBUG
import ComposableArchitecture
import Foundation
import Models
import ReviewAdapterDemo
import SwiftUI

/// Every `#Preview` and every snapshot test renders a case from here, so the reference
/// images in a pull request are the same screens the previews show in Xcode — a change
/// to the UI cannot update one without updating the other.
public enum PreviewCatalog {
    /// Everything the snapshot suite covers: every repository shape in light, plus one
    /// dark case, because the palette is defined twice and so has to be checked twice,
    /// plus one case with the diff focused — the second half of the focus model, which
    /// no other case renders — and two at other context widths (*Read around a change*).
    public static let all: [PreviewCase] =
        DemoRepository.allCases.map { PreviewCase($0) }
            + [
                PreviewCase(.mixedChanges, .dark),
                PreviewCase(.mixedChanges, focus: .diff),
                PreviewCase(.mixedChanges, focus: .diff, context: .lines(10)),
                // The whole file: the one screen where a context button is drawn as on, and the
                // two steps beside it are disabled.
                PreviewCase(.mixedChanges, focus: .diff, context: .full),
                // The marked states, in both appearances because they introduce colours
                // the palette defines twice, plus the collapsed body a viewed file renders.
                PreviewCase(.mixedChanges, marks: .midReview),
                PreviewCase(.mixedChanges, .dark, marks: .midReview),
                PreviewCase(.mixedChanges, marks: .firstFileViewed),
                // The filter (*Walk the changed files*), one reference per thing it does:
                // - a finished file gone, the one in progress under the cursor kept
                // - the row the review opened on gone, the cursor having moved to unread work
                // - the end state — one row, the file being read, kept although it is finished
                PreviewCase(.mixedChanges, marks: .midReview, filtered: true),
                PreviewCase(.mixedChanges, marks: .firstFileViewed, filtered: true),
                PreviewCase(.mixedChanges, marks: .allViewed, filtered: true),
                // The search (*Walk the changed files*), one reference per thing it does:
                // - a query narrowing the tree, the field holding the keyboard
                // - a query nothing matches: the cursor's row alone, under the line that says so
                PreviewCase(.nestedFolders, searching: "File"),
                PreviewCase(.nestedFolders, searching: "zzz"),
                // Insert mode in light only — the component states cover dark (*Edit while reviewing*).
                PreviewCase(.mixedChanges, focus: .insert),
                // The card's other shape: `i`/`t` from a file row, which shows no hunk header.
                PreviewCase(.mixedChanges, fileAnchoredInsert: true),
                // The shortcuts overlay in both appearances — the backdrop and the card's edge
                // are the two colours the palette defines twice for it (*Keymap*).
                PreviewCase(.mixedChanges, help: true),
                PreviewCase(.mixedChanges, .dark, help: true),
                // The split presentation. The seam case derives its split from the
                // marks — a folded viewed sub-hunk beside an open one, with no key pressed.
                PreviewCase(.splitChanges, focus: .diff, marks: .splitSeam),
                // The residue row: an in-progress hunk the residue past it poisons, and past
                // it the row no display hunk reaches on its own, with a word in place of a
                // checkbox that would claim `Space` does something (issue #86).
                PreviewCase(.residueChange, focus: .diff),
                // The line layer over the same seam — descend after the load, the staged run's
                // lines dimmed, the cursor on the first change (*Stage line by line*).
                PreviewCase(.splitChanges, focus: .lines, marks: .splitSeam),
                // A line staged in the layer, seen from one ring out (ADR-009). The plain
                // case is an unsplit hunk — the in-progress banner over its own dimmed line, and
                // the tree row that carries it; the split case is the per-atom rule, in both
                // appearances because it puts the in-progress and the viewed colour on one screen.
                PreviewCase(.mixedChanges, focus: .diff, marks: .midRunLine),
                PreviewCase(.splitChanges, focus: .diff, marks: .seamAndMidRunLine),
                PreviewCase(.splitChanges, .dark, focus: .diff, marks: .seamAndMidRunLine),
                // Concluding a working tree offers one verdict and a commit message field where
                // a pull request's second and third rows would be — its own screen, since the
                // component states cover the card's other states instead (ADR conclude).
                PreviewCase(.mixedChanges, submit: .choosing),
                // What only a pull request shows. The fixture's own screen carries the
                // withheld-patch placeholder; the banner is the truncated list, and the
                // verdict overlay is in both appearances for the reason the shortcuts are — plus
                // once refused, which is the one state its own colour appears in.
                PreviewCase(.pullRequest, notice: .truncated),
                // Issue #58: the markers and the counts, on the one fixture that has comments. The
                // popover deliberately gets no screen reference — its card is covered by two
                // component cases instead — so this is the diff *underneath* it.
                PreviewCase(.pullRequest, comments: .marked),
                PreviewCase(.pullRequest, .dark, comments: .marked),
                // The pull request card, in both appearances: its fact rows are where the four state colours
                // and the two verdict ones are defined twice (issue #80).
                PreviewCase(.pullRequest, info: true),
                PreviewCase(.pullRequest, .dark, info: true),
                PreviewCase(.pullRequest, submit: .choosing),
                PreviewCase(.pullRequest, .dark, submit: .choosing),
                PreviewCase(.pullRequest, submit: .refused),
                // Syntax colouring, in both appearances because the palette is defined twice, and
                // in insert mode because the editor colours through a different path from the
                // pane it stands in.
                PreviewCase(.swiftSource, .dark),
                PreviewCase(.swiftSource, focus: .insert),
                // What changed inside a line, in both appearances because the two fills are the
                // newest colours the palette defines twice — and on a Swift file, so the reference
                // also holds the marks against the token colours over the same characters.
                // The light case comes from `DemoRepository.allCases` above.
                PreviewCase(.intralineChanges, .dark),
                // The copy confirmation in the diff band. Light only: the glyph is
                // `focus`, a colour every other case already carries in both appearances.
                PreviewCase(.mixedChanges, pathCopied: true),
                // The three configuration lexers. In both appearances, because they
                // put `type` on a key and `dotAccess` on a variable — two colours the palette
                // defines twice that no other fixture shows in these positions. The light case with
                // the diff focused, so the reference covers a hunk of each format rather than only
                // the file the review opens on.
                PreviewCase(.configurationFiles, focus: .diff),
                PreviewCase(.configurationFiles, .dark, focus: .diff),
                // The TypeScript/JavaScript lexer, in both appearances because the
                // palette is defined twice, and in insert mode because the editor colours through
                // a different path from the pane it stands in.
                PreviewCase(.scriptSource, focus: .diff),
                PreviewCase(.scriptSource, .dark, focus: .diff),
                PreviewCase(.scriptSource, focus: .insert),
                // The text size, at its largest step in the diff and in the editor, which
                // size their gutters two different ways; and its smallest in the diff.
                PreviewCase(.swiftSource, focus: .diff, textSize: .larger),
                PreviewCase(.swiftSource, focus: .insert, textSize: .larger),
                PreviewCase(.swiftSource, focus: .diff, textSize: .small),
                PreviewCase(.swiftSource, .dark, focus: .diff, textSize: .larger),
                // A comment card and the pull request's own path band, pinned at Larger — the
                // file list and the diff pane scale together, comment cards included.
                PreviewCase(.pullRequest, comments: .marked, textSize: .larger)
            ]

    @MainActor
    public static func screen(for testCase: PreviewCase) -> PreviewScreen {
        let store = withDependencies {
            // The marks ride in the fixture the stream delivers: viewed arrives *through* the
            // seam now, so a mid-review screen is a variant of the demo files rather than a
            // store the catalogue writes into (ADR-009). The notice rides with them, for the same
            // reason: it is part of the answer, not something the surface decides.
            $0.reviewAdapter = .demo(
                testCase.repository,
                marks: testCase.marks,
                notice: testCase.notice?.scripted
            )
        } operation: {
            Store(initialState: testCase.initialState) { ReviewFeature() }
        }
        // Started here for the same reason `AppFeature` starts it on `repositoryOpened`:
        // the view never triggers its own load.
        let load = store.send(.onTask)
        let onSettled: @MainActor @Sendable () async -> Void = { await testCase.settle(store) }
        // For the Xcode canvas, which renders `view` without ever calling `settle()`. A
        // second `i` — or a second `l`, already inside the layer — is a no-op, so racing an
        // explicit `settle()` is safe.
        if testCase.needsSettling {
            Task { @MainActor in
                await load.finish()
                await onSettled()
            }
        }
        return PreviewScreen(
            load: load,
            onSettled: onSettled,
            // No `AppView` here to inject the theme, so the catalogue does it.
            view: AnyView(
                // Flattened: a `NavigationSplitView`'s columns do not composite into the
                // `cacheDisplay` these images are taken with, so the real container renders as a
                // diff beside an empty rectangle (ADR-003).
                ReviewView(store: store, capturing: true)
                    .environment(\.theme, .resolved(for: testCase.appearance.colorScheme))
                    // `ResolvedPaneTheme` inside `ReviewView` resolves the panes' own theme from
                    // this; everything outside them stays at the root theme just injected above.
                    .environment(\.reviewTextSize, testCase.textSize)
                    // Ahead of `ResolvedMotion()` on purpose (closer to `ReviewView` wins): a
                    // fixture renders a settled scene, never a live interaction, so the card's
                    // transition lands on the very next render instead of needing a real spring's
                    // wall-clock duration, which a busy runner cannot guarantee inside a fixed
                    // wait (ADR-010).
                    .environment(\.animatesMotion, false)
                    .modifier(ResolvedMotion())
                    .environment(\.colorScheme, testCase.appearance.colorScheme)
                    .frame(width: testCase.size.width, height: testCase.size.height)
            )
        )
    }

    @MainActor
    public static func screen(
        _ repository: DemoRepository,
        _ appearance: PreviewCase.Appearance = .light,
        focus: ReviewFeature.Focus = .fileList,
        help: Bool = false,
        info: Bool = false,
        context: DiffContext = .default,
        marks: DemoRepository.Marks = .none,
        filtered: Bool = false,
        pathCopied: Bool = false,
        notice: PreviewCase.Notice? = nil,
        submit: PreviewCase.Submit = .hidden,
        comments: PreviewCase.Comments = .hidden,
        fileAnchoredInsert: Bool = false,
        textSize: ReviewTextSize = .standard,
        searching: String? = nil
    ) -> PreviewScreen {
        screen(
            for: PreviewCase(
                repository,
                appearance,
                focus: focus,
                help: help,
                info: info,
                context: context,
                marks: marks,
                filtered: filtered,
                pathCopied: pathCopied,
                notice: notice,
                submit: submit,
                comments: comments,
                fileAnchoredInsert: fileAnchoredInsert,
                textSize: textSize,
                searching: searching
            )
        )
    }
}

extension ReviewFeature.State {
    /// A review that has already loaded `repository`, bypassing the load effect — for
    /// component previews, which must render a settled state without waiting.
    static func loaded(
        _ repository: DemoRepository,
        focus: ReviewFeature.Focus = .fileList,
        context: DiffContext = .default,
        marks: DemoRepository.Marks = .none,
        selecting path: String? = nil
    ) -> Self {
        var state = Self(
            review: repository.ref,
            displayName: repository.displayName,
            context: context
        )
        state.setFocus(focus)
        state.apply(ChangeSet(
            files: marks.applied(to: repository.changedFiles(at: context)),
            threads: repository.reviewThreads,
            pullRequest: repository.facts
        ))
        // After `apply`, which opens the first file of the tree: a preview that wants another one
        // names its path, because an index into `changedFiles` is not tree order.
        if let path {
            state.selectFile(path)
        }
        // Off regardless of its own default: no catalogued screen or UI suite built from this
        // fixture presses `Space` to test the advance itself — `MarkAdvanceTests` is the one that
        // does, through its own fixture.
        state.$movesOnAfterMarking.withLock { $0 = false }
        return state
    }
}

extension FileTreeFeature.State {
    /// A tree pane that has already loaded `repository`, for component previews that must render
    /// a settled state without waiting.
    static func loaded(
        _ repository: DemoRepository,
        marks: DemoRepository.Marks = .none,
        isFocused: Bool = true,
        searching: String? = nil
    ) -> Self {
        let files = marks.applied(to: repository.changedFiles(at: .default))
        var state = Self(
            files: files,
            selectedFileID: files.first?.id,
            marksInFlight: Shared(value: [])
        )
        state.isFocused = isFocused
        state.rebuild()
        if let searching {
            state.startSearch()
            state.setSearchQuery(searching)
        }
        return state
    }
}

/// One catalogued screen as a plain value, so the snapshot suite can list and name the
/// cases without having to build a view first.
public struct PreviewCase: Identifiable, Hashable, Sendable, CustomStringConvertible {
    public enum Appearance: String, Hashable, Sendable, CaseIterable {
        case light
        case dark

        var colorScheme: ColorScheme {
            switch self {
            case .light: .light
            case .dark: .dark
            }
        }
    }

    /// Which admission the fixture's answer carries. A case names the situation and
    /// the fixture supplies the arithmetic, so a screen cannot be recorded at counts no host would
    /// have produced.
    public enum Notice: String, Hashable, Sendable {
        case truncated
        case incrementalUnavailable
        case noReviewYet

        var scripted: ChangeSet.Notice {
            switch self {
            case .truncated: .truncated(shown: 300, total: 742)
            case .incrementalUnavailable: .incrementalUnavailable
            case .noReviewYet: .noReviewYet
            }
        }
    }

    /// What the comment surface shows on a screen (issue #58). The popover itself is deliberately not
    /// an axis: the system's own chrome is not this app's pixels, so the card is pinned by two component
    /// cases and this covers the markers and the counts the diff and the tree carry.
    public enum Comments: String, Hashable, Sendable {
        case hidden
        case marked
    }

    /// The verdict overlay's axis, which is a layer over the panes exactly as the shortcuts are
    /// (ADR-008).
    public enum Submit: String, Hashable, Sendable {
        case hidden
        /// As it opens: the first verdict under the cursor, nothing sent yet.
        case choosing
        /// After the host refused an Approve — the one state the refusal's own colour appears in.
        case refused

        /// Seeded through the state's own transitions, so a catalogued screen cannot show a
        /// combination the review is unable to produce.
        func seed(into state: inout ReviewFeature.State) {
            guard self != .hidden else { return }
            state.submit = SubmitReviewFeature.State(review: state.review, choice: self == .refused ? .approve : nil)
            guard self == .refused else { return }
            state.submit?.rejectSubmit(with: ReviewError.commandFailed(
                command: "POST /graphql submitPullRequestReview",
                status: 422,
                message: "Can not approve your own pull request"
            ))
        }
    }

    public let repository: DemoRepository
    public let appearance: Appearance
    public let focus: ReviewFeature.Focus
    /// The shortcuts overlay, which is a layer over the focused pane rather than one of them
    /// — so it is its own axis here (*Keymap*).
    public let help: Bool
    /// The pull request's own card, a layer of the same kind and so an axis of its own too
    /// (*Read the pull request's info*).
    public let info: Bool
    public let context: DiffContext
    public let marks: DemoRepository.Marks
    /// `f`, which narrows the file list to what is not yet viewed (*Walk the changed files*). Its own
    /// axis rather than a mark state: it is about the list, not about what has been judged.
    public let filtered: Bool
    /// The diff band confirming that its path is on the pasteboard — a pointer affordance rather
    /// than a layer, so it too is its own axis here.
    public let pathCopied: Bool
    public let notice: Notice?
    public let submit: Submit
    public let comments: Comments
    /// The card's other shape: `i`/`t` from a file row rather than from the highlighted hunk
    /// (ADR-010). Its own axis rather than a `focus` case, because the press has to land while
    /// `focus` is still `.fileList` — the file-anchored session moves it to `.insert` itself.
    public let fileAnchoredInsert: Bool
    /// Settings ▸ Appearance ▸ Text size (*Read around a change*).
    public let textSize: ReviewTextSize
    /// `/`'s query, absent unless this case searches (*Find a file by name*). Its own axis for
    /// `filtered`'s reason: it is about the list, not about what has been judged.
    public let searching: String?

    public init(
        _ repository: DemoRepository,
        _ appearance: Appearance = .light,
        focus: ReviewFeature.Focus = .fileList,
        help: Bool = false,
        info: Bool = false,
        context: DiffContext = .default,
        marks: DemoRepository.Marks = .none,
        filtered: Bool = false,
        pathCopied: Bool = false,
        notice: Notice? = nil,
        submit: Submit = .hidden,
        comments: Comments = .hidden,
        fileAnchoredInsert: Bool = false,
        textSize: ReviewTextSize = .standard,
        searching: String? = nil
    ) {
        self.repository = repository
        self.appearance = appearance
        self.focus = focus
        self.help = help
        self.info = info
        self.context = context
        self.marks = marks
        self.filtered = filtered
        self.pathCopied = pathCopied
        self.notice = notice
        self.submit = submit
        self.comments = comments
        self.fileAnchoredInsert = fileAnchoredInsert
        self.textSize = textSize
        self.searching = searching
    }

    /// Doubles as the snapshot's file name, so a reference image is traceable back to the case
    /// that produced it. Only what a review does *not* open at is named — a focused diff, a widened
    /// context, marks — so the cases that predate each keep the reference images they have. The
    /// suffix order is fixed, so a case cannot be named two ways.
    public var id: String {
        var id = "review-\(repository.rawValue)-\(appearance.rawValue)"
        if focus == .diff {
            id += "-diff"
        }
        if focus == .insert {
            id += "-insert"
        }
        if focus == .lines {
            id += "-lines"
        }
        if fileAnchoredInsert {
            id += "-fileinsert"
        }
        if textSize != .standard {
            id += "-text-\(textSize.rawValue)"
        }
        if help {
            id += "-help"
        }
        if info {
            id += "-info"
        }
        if context != .default {
            id += context == .full ? "-full" : "-context\(context.lines)"
        }
        if pathCopied {
            id += "-copied"
        }
        id += marks.suffix
        if filtered {
            id += "-filtered"
        }
        if let searching {
            id += "-search-\(searching)"
        }
        if let notice {
            id += "-notice-\(notice.rawValue)"
        }
        if submit != .hidden {
            id += submit == .refused ? "-submit-refused" : "-submit"
        }
        if comments != .hidden {
            id += "-comments"
        }
        return id
    }

    public var description: String {
        var description = "\(repository.title) · \(appearance.rawValue)"
        if focus == .diff {
            description += " · diff focused"
        }
        if focus == .insert {
            description += " · insert"
        }
        if focus == .lines {
            description += " · line layer"
        }
        if fileAnchoredInsert {
            description += " · file-anchored insert"
        }
        if textSize != .standard {
            description += " · \(textSize.rawValue) text size"
        }
        if help {
            description += " · shortcuts"
        }
        if info {
            description += " · pull request info"
        }
        if context != .default {
            description += context == .full ? " · full file" : " · \(context.lines) lines of context"
        }
        if pathCopied {
            description += " · path copied"
        }
        description += marks.description
        if filtered {
            description += " · filtered"
        }
        if let searching {
            description += " · searching \"\(searching)\""
        }
        if let notice {
            description += " · \(notice.rawValue) notice"
        }
        if submit != .hidden {
            description += submit == .refused ? " · verdict refused" : " · verdict"
        }
        if comments != .hidden {
            description += " · comments"
        }
        return description
    }

    /// Fixed so previews and reference images are the same pixels.
    public static let size = CGSize(width: 1000, height: 620)

    /// The canvas this screen needs. The `?` reference is the one that outgrows the window: its card
    /// lists every key there is, and a listing cut off at the window's edge is a picture the manual
    /// cannot put beside a sentence about the rows below the cut (*Keymap*).
    public var size: CGSize {
        guard help else { return Self.size }
        return CGSize(width: Self.size.width, height: 720)
    }
}

extension PreviewCase {
    /// The review this case opens on, before the load: what `screen(for:)` and an App Store
    /// screenshot run both start from, so the two cannot drift.
    var initialState: ReviewFeature.State {
        var state = ReviewFeature.State(
            // A pull-request fixture is opened with a pull request's ref, which is the whole
            // of what makes the PR-only affordances reachable (ADR-005).
            review: repository.ref,
            displayName: repository.displayName,
            context: context
        )
        // Insert and the line layer cannot be seeded: both sessions open off the loaded
        // diff, so the case starts on the diff and enters through the real key path once
        // the load has settled (ADR-010, ADR-009).
        state.setFocus(focus == .insert || focus == .lines ? .diff : focus)
        state.isHelpVisible = help
        // Only the ask, as in the app: the card is up once the read has answered with the
        // facts, which is what `isInfoVisible` holds it to.
        state.isInfoOpen = info
        // Seeded rather than clicked, unlike the two sessions above: the confirmation is taken
        // down by a real timer, so a case that sent the click would race it. The
        // path is the one the review opens on, resolved by the state's own selection rather
        // than named here — and nothing clears the confirmation, so it survives the load.
        if pathCopied {
            state.copiedPath = ReviewFeature.State
                .loaded(repository, context: context, marks: marks)
                .diff.selectedFile?
                .path
        }
        submit.seed(into: &state)
        return state
    }

    /// Whether anything is left for `settle(_:)` to press once the load has landed.
    var needsSettling: Bool {
        focus == .insert || focus == .lines || fileAnchoredInsert || filtered || searching != nil
            || comments == .marked
    }

    /// What the case does once the load has landed — the sessions, the filter and the search
    /// cannot be seeded through the initial state, so they go through the real key path.
    @MainActor
    func settle(_ store: StoreOf<ReviewFeature>) async {
        // Resolved from the fixture rather than named here, so a fixture that stops carrying a
        // commented line fails the reference instead of quietly recording another file.
        let commentedFile = comments == .marked
            ? repository.reviewThreads.first { $0.markableLine != nil }?.path
            : nil
        if let commentedFile {
            // Through the pane's own click, which is idempotent: `settle()` and the canvas both
            // run this, and a *motion* would step twice.
            store.send(.fileTree(.fileSelected(commentedFile)))
        }
        // The cursor's own file survives the filter, so a case that opens on a finished one
        // would record the unfiltered list: it starts on the first file still to read.
        if filtered, store.diff.selectedFile?.isViewed == true {
            let tree = store.fileTree
            if let unread = tree.fileOrder.first(where: { !tree.viewedFileIDs.contains($0) }) {
                store.send(.fileTree(.fileSelected(unread)))
            }
        }
        // Asked for as an end state rather than as a flip: `settle` runs twice on the
        // canvas path, and a second `f` would turn the filter back off.
        if filtered, !store.fileTree.showsUnviewedOnly {
            store.send(.keyPressed(KeyInput(.f)))
        }
        // Asked for as an end state, for `filtered`'s own reason: `startSearch()` and
        // `setSearchQuery` are both idempotent against a second run.
        if let searching {
            store.send(.keyPressed(KeyInput(.slash)))
            store.send(.fileTree(.searchQueryChanged(searching)))
        }
        if focus == .insert || fileAnchoredInsert {
            // Awaited: opening a session is a round trip through `reviewAdapter.read` now
            // (ADR-010), so the snapshot must not race the read that builds it.
            await store.send(.keyPressed(KeyInput(.i))).finish()
        }
        if focus == .lines {
            store.send(.keyPressed(KeyInput(.l)))
        }
    }
}

/// A built screen together with its in-flight load, so a test can wait for it to settle
/// before capturing.
@MainActor
public struct PreviewScreen {
    private let load: StoreTask
    /// What the case does once the load has landed — insert mode cannot be seeded through
    /// the initial state on this code path. Async because entering insert is a round trip
    /// through `reviewAdapter.read` now (ADR-010).
    private let onSettled: @MainActor () async -> Void
    public let view: AnyView

    init(load: StoreTask, onSettled: @escaping @MainActor () async -> Void = {}, view: AnyView) {
        self.load = load
        self.onSettled = onSettled
        self.view = view
    }

    /// Snapshots must not race the loading state.
    public func settle() async {
        await load.finish()
        await onSettled()
    }
}
#endif
