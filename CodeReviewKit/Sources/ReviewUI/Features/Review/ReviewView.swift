import AppKit
import ComposableArchitecture
import SwiftUI

/// Never starts the load itself — see `ReviewFeature` for why that trigger lives in the
/// reducer rather than in a `.task` here.
public struct ReviewView: View {
    @Bindable var store: StoreOf<ReviewFeature>
    @Environment(\.theme) private var theme
    /// One focusable surface for the whole review, claimed as soon as it appears. The
    /// panes are focused *within* the reducer's state, not by SwiftUI: a modal keymap
    /// needs one place that sees every key press and decides what it means, and two
    /// competing focus systems would disagree about which pane is active.
    @FocusState private var hasKeyboard: Bool
    /// The search field's own focus, separate from `hasKeyboard`: it belongs to the field alone,
    /// `takeKeyboard()` never writes it, and it is only ever set from `store.fileTree.isSearching`
    /// — two writers of first responder is the #157 shape (*Find a file by name*).
    @FocusState private var isSearchFieldFocused: Bool
    /// Whether this window is the one the keyboard is talking to. Read because the claim above is
    /// worth nothing in a window that is not key, and a window becomes key long after it appeared.
    @Environment(\.controlActiveState) private var windowActivity
    /// Whether a card of the app is up over this review. It is typed into, so the claims
    /// below have to stand aside for as long as it is there — and take the keyboard back when it
    /// goes, exactly as they do for a text surface of the review's own.
    @Environment(\.isUnderACard) private var isUnderACard
    /// The one piece of review state the reducer does not hold (ADR-008).
    @State private var diffScroll = DiffScroll()
    /// Lags one beat behind `store.diff.editorCard` on the way out: the store nulls the session
    /// synchronously, but the card has to stay mounted while it fades away, so this is what
    /// `.transition` actually inserts and removes (ADR-010).
    @State private var displayedCard: EditorCardContent?
    @Environment(\.animatesMotion) private var animatesMotion
    /// Never anything but `.all` for longer than one turn of the loop: the review has no
    /// collapsed layout, and the reclaim below is what holds the column open (ADR-003).
    @State private var columnVisibility = NavigationSplitViewVisibility.all
    /// The AppKit window behind this view, reported by `WindowReader` — what `isSelectionHolding`
    /// reads first responder from, since `@FocusState` only tracks SwiftUI's own focus.
    @State private var window: NSWindow?
    /// Keeps `window`'s first-responder KVO alive; nothing reads it back (issue #191).
    @State private var firstResponderObservation: NSKeyValueObservation?
    /// Ticks on every AppKit first-responder change, since `hasKeyboard` alone cannot see one
    /// while it is already `false` — a held selection's own view leaving (issue #191).
    @State private var firstResponderTick = 0

    private static let sidebarWidthRange: ClosedRange<CGFloat> = 160...480

    /// Lays the two columns out side by side instead of in the split view, for what `cacheDisplay`
    /// cannot render — and for what that costs a reference image (ADR-003).
    private let isCapturing: Bool

    public init(store: StoreOf<ReviewFeature>) {
        self.store = store
        isCapturing = false
    }

    #if DEBUG
    /// Preview support's only, and DEBUG's only: nothing the app ships may render the review
    /// anywhere but in its container (ADR-003).
    public init(store: StoreOf<ReviewFeature>, capturing: Bool) {
        self.store = store
        isCapturing = capturing
    }
    #endif

    public var body: some View {
        VStack(spacing: 0) {
            // Above both panes, because what it admits is about the *list*: the tree in the pane
            // below it is the thing that is incomplete.
            if let notice = store.noticeBanner {
                NoticeBanner(content: notice)
                Divider()
            }
            ZStack {
                columns
                // Over the container, so the backdrop dims both columns and swallows the clicks
                // that would otherwise reach the rows behind it. The band stays legible under it
                // rather than outside it: it is what says how to leave.
                if store.isHelpVisible {
                    HelpOverlay(columns: KeyLegend.review.columns()) { store.send(.helpToggled) }
                }
                // The guided tour's one card of its own — see `TourWelcomeCard`.
                if store.welcomeTourStep != nil {
                    TourWelcomeCard { store.send(.keyPressed(KeyInput(.escape))) }
                }
                // The pull request's own facts, over the same backdrop and for the same reasons.
                if let info = store.pullRequestInfo {
                    InfoOverlay(
                        content: info,
                        onOpenAddress: { store.send(.pullRequestOpenRequested) },
                        onClose: {
                            // The pointer's way out reports the press its own affordance shows,
                            // never a meaning this view picked (ADR-008).
                            store.send(.keyPressed(KeyInput(.escape)))
                        }
                    )
                }
                // The innermost layer, and inside the stack for the reason the shortcuts are.
                if let submit = store.submit?.overlayContent {
                    SubmitReviewOverlay(
                        content: submit,
                        // Alone among the layers, this card's pointer affordances name their own
                        // meaning rather than reporting a press — the box inside it is a ring of
                        // its own, so `Esc` unwinds the box and a bare `↩` is a newline, and
                        // neither still stands for what the word on the button says.
                        onCancel: { store.send(.submit(.cancelRequested)) },
                        onSubmit: { store.send(.submit(.confirmed)) },
                        onChoose: { store.send(.submit(.verdictChosen($0))) },
                        onMessageChanged: { store.send(.submit(.messageChanged($0))) },
                        onWritingChanged: { store.send(.submit(.writingChanged($0))) },
                        // The same two keys by the other route: a text view spends `Esc` on its
                        // completion popup and ⌘⏎ on nothing unless they are routed out (ADR-008).
                        onEscape: { store.send(.keyPressed(KeyInput(.escape))) },
                        onSave: { store.send(.keyPressed(KeyInput(.return, [.command]))) }
                    )
                }
                // The innermost layer of all: the card holding the whole file (ADR-010). A click on the backdrop reports the press its own affordance
                // shows, never a meaning this view picked, exactly as the layers above (ADR-008).
                if let displayedCard {
                    Rectangle()
                        .fill(theme.colors.overlayBackdrop)
                        .onTapGesture { store.send(.keyPressed(KeyInput(.escape))) }
                        .transition(.opacity)
                    EditorCardLayer(
                        content: displayedCard,
                        onBufferChange: { store.send(.diff(.editor(.bufferChanged($0)))) },
                        onEscape: { store.send(.keyPressed(KeyInput(.escape))) },
                        onSave: { store.send(.keyPressed(KeyInput(.return, [.command]))) }
                    )
                    .id(displayedCard.serial)
                    .modifier(ResolvedPaneTheme())
                }
            }
        }
        .background(WindowReader(window: $window))
        // The store nulls the session in one frame; this is what stretches that into the card's
        // fade, keeping the layer mounted for exactly as long as `.transition` needs it (ADR-010).
        .onChange(of: store.diff.editorCard) { _, newValue in
            withAnimation(animatesMotion ? EditorCardLayer.curve : nil) {
                displayedCard = newValue
            }
        }
        .onAppear {
            takeKeyboard()
            // Seeds the lagging copy for the rare case a session is already open the moment this
            // view appears; every later change is what the `onChange` above animates (ADR-010).
            displayedCard = store.diff.editorCard
        }
        // The handback only, deliberately: writing `hasKeyboard = false` on handover raced a new
        // surface's first-responder claim and lost it to the window (ADR-010).
        .onChange(of: store.hasHandedOverKeyboard) { _, hasHandedOver in
            guard !hasHandedOver else { return }
            takeKeyboard()
        }
        // The handback for a card of the app: while one is up the guard above keeps the review's
        // hands off the keyboard, so the card going is what has to put it back.
        .onChange(of: isUnderACard) { _, isCovered in
            guard !isCovered else { return }
            takeKeyboard()
        }
        // A window that becomes key takes the keyboard back, because the claim in `onAppear` was
        // made in whatever window state the review happened to appear in — and a panel, a sheet
        // or another review's window each hand key status back without anything else changing.
        .onChange(of: windowActivity) { _, activity in
            guard activity == .key else { return }
            takeKeyboard()
        }
        // The third moment, and the only one no window change can see: first responder was taken
        // *inside* the window the review is already in. SwiftUI reports the loss here but only puts
        // focus back on a quiet process; under load it does not, and the review sits deaf.
        .onChange(of: hasKeyboard) { _, has in
            guard !has else { return }
            takeKeyboard()
        }
        // The fourth moment: a held selection's view leaving the window while `hasKeyboard` stays
        // `false` (#191) — narrowed to that transition so a new `NSText` holder keeps its claim.
        .onChange(of: window) { _, newWindow in
            firstResponderObservation = newWindow?.observe(\.firstResponder, options: [.old, .new]) { _, change in
                let wasHolding = Self.isSelectionHolding(change.oldValue.flatMap(\.self))
                let isHolding = Self.isSelectionHolding(change.newValue.flatMap(\.self))
                guard wasHolding, !isHolding else { return }
                Task { @MainActor in firstResponderTick += 1 }
            }
        }
        .onChange(of: firstResponderTick) { _, _ in
            takeKeyboard()
        }
        // One handler for every key the review binds. What the press *means* is the store's
        // answer; the only thing decided here is whether it is the review's to swallow, because
        // `onKeyPress` has to say so before any reducer has run — and `.ignored` is what lets a
        // keystroke travel on to the text view or the menu bar (ADR-008).
        // The phase is the one thing about a press that is not part of the key: a held key
        // repeats, except where one press must move exactly one layer.
        .onKeyPress(keys: KeyInput.bound, phases: [.down, .repeat]) { press in
            guard let input = KeyInput(press),
                  store.state.handles(input, repeated: press.phase.contains(.repeat))
            else { return .ignored }
            store.send(.keyPressed(input))
            return .handled
        }
    }

    /// Claims the keyboard, unless the review has deliberately handed it to a text surface of its own
    /// — the insert session, or the comment composer (ADR-010) — or a card of the app is up
    /// over it. Presenting the popover costs a focus round trip of its own, which this
    /// *must* answer: the guard names the draft, not the layer. A read-only selection keeps first
    /// responder too, so the menu's Copy can still reach it (issue #191).
    ///
    /// A plain write, and deliberately so: clearing the flag first to force a re-focus was tried
    /// and made things worse. What answers a loss is the third caller above, which
    /// only ever runs with the flag already down.
    private func takeKeyboard() {
        guard !store.hasHandedOverKeyboard, !isUnderACard, !isSelectionHolding else { return }
        hasKeyboard = true
    }

    /// A read-only selection (a hunk body's `Text`) holding first responder. It is the only thing
    /// that answers `copy:`, so taking the keyboard back from it greys out Edit ▸ Copy. `NSText` is
    /// excluded because the search field and the composers must still hand the keyboard back.
    private var isSelectionHolding: Bool {
        Self.isSelectionHolding(window?.firstResponder)
    }

    /// Shared with the first-responder KVO below, which runs off the main actor's isolation.
    nonisolated private static func isSelectionHolding(_ responder: NSResponder?) -> Bool {
        guard let responder = responder as? NSView else { return false }
        return !(responder is NSText) && responder.responds(to: #selector(NSText.copy(_:)))
    }

    /// The window's two columns, in the system's split view — and beside each other where a
    /// reference image is being taken (see `isCapturing`).
    ///
    /// The focus claim sits on `diffColumn`, not the container: the spike that settled this shape
    /// found the field unreachable — or the keyboard pulled straight back into it — whenever the
    /// claim covered the sidebar too (*Find a file by name*).
    @ViewBuilder
    private var columns: some View {
        if isCapturing {
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    // `.searchable` renders nothing here, so a stand-in always draws its place —
                    // the real field is always on screen too, whatever the query is.
                    //
                    // Left outside `fileList`'s `ResolvedPaneTheme()` on purpose: the real
                    // `.searchable` field is system chrome and does not scale with Text size either.
                    FileSearchStandIn(query: store.fileTree.searchQuery, hasNoMatches: store.fileTree.hasNoSearchMatches)
                    Divider()
                    fileList
                }
                .frame(width: theme.metrics.sidebarWidth)
                Divider()
                diffColumn
                    .focusable(!store.hasHandedOverKeyboard)
                    .focusEffectDisabled()
                    .focused($hasKeyboard)
            }
        } else {
            NavigationSplitView(columnVisibility: $columnVisibility) {
                fileList
                    .searchable(text: searchQuery, placement: .sidebar, prompt: "Find a file")
                    .searchFocused($isSearchFieldFocused)
                    // The reducer's own `Esc`/`↩` answer here; the field's own gain and loss of
                    // first responder (a click, first among them) answer the other way.
                    .onChange(of: store.fileTree.isSearching) { _, isSearching in
                        guard isSearchFieldFocused != isSearching else { return }
                        isSearchFieldFocused = isSearching
                    }
                    .onChange(of: isSearchFieldFocused) { _, isFocused in
                        guard store.fileTree.isSearching != isFocused else { return }
                        store.send(.fileTree(.searchFocusChanged(isFocused)))
                    }
                    .navigationSplitViewColumnWidth(
                        min: Self.sidebarWidthRange.lowerBound,
                        ideal: theme.metrics.sidebarWidth,
                        max: Self.sidebarWidthRange.upperBound
                    )
                    // Effective on the sidebar column's own content only — on the split view
                    // itself it removes nothing (ADR-003).
                    .toolbar(removing: .sidebarToggle)
            } detail: {
                diffColumn
                    .focusable(!store.hasHandedOverKeyboard)
                    .focusEffectDisabled()
                    .focused($hasKeyboard)
            }
            // Whatever folds the column — the divider dragged to zero, a toggle this app does
            // not offer — puts it straight back: the same reclaim the keyboard has, for the
            // column (ADR-003).
            .onChange(of: columnVisibility) { _, visibility in
                guard visibility != .all else { return }
                columnVisibility = .all
            }
        }
    }

    /// The sidebar column: the tree alone, so the list gets the whole height, and no background
    /// of its own — the column's vibrancy is what paints behind it, and an opaque fill would opt
    /// out of it.
    private var fileList: some View {
        FileTreeView(store: store.scope(state: \.fileTree, action: \.fileTree))
            .modifier(ResolvedPaneTheme())
    }

    /// What `.searchable` types into, reported back as the reducer's own action rather than a
    /// binding SwiftUI writes straight into the store (*Find a file by name*).
    ///
    /// Guarded against a no-op write: `.searchable` resets its own text to `""` while it is torn
    /// down, which fires once more after the review itself has closed and its parent state is
    /// `nil` — sending the resulting action would be TCA's "ifLet received a child action when
    /// child state was nil" (issue #183).
    private var searchQuery: Binding<String> {
        Binding(
            get: { store.fileTree.searchQuery },
            set: { newValue in
                guard newValue != store.fileTree.searchQuery else { return }
                store.send(.fileTree(.searchQueryChanged(newValue)))
            }
        )
    }

    /// The detail column: the diff under its jump bar, with the hint bar in its bottom safe
    /// area — the band belongs to the diff, not to the window (ADR-008).
    private var diffColumn: some View {
        VStack(spacing: 0) {
            diffTitle
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(.bar)
            Divider()
            detail
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            HintBar(chips: KeyLegend.review.row(for: store.hintContext)) { press in
                // The chip is a second route to the same row of the table, not a second
                // handler: it reports the press its cap shows (ADR-008).
                store.send(.keyPressed(press))
            }
        }
    }

    /// The diff pane names itself by the file it is showing; the fixed label is the
    /// fallback for the states where there is no file — loading, a clean tree, a failure.
    @ViewBuilder
    private var diffTitle: some View {
        HStack(spacing: 8) {
            if let header = store.fileHeader {
                // The band copies and then reports it, as the hint bar's chip reports the press
                // its cap shows: what the confirmation does is the store's answer.
                FileHeader(content: header) { store.send(.pathCopied($0)) } onComments: {
                    // The file's chip only opens, exactly as a line's does: a chip that closed the
                    // layer would make the second click on it undo the first.
                    store.send(.diff(.commentsOpened(selecting: nil)))
                }
            } else if let title = store.diff.editor.editingTitle {
                PaneTitle(text: title, isFocused: true)
                Spacer(minLength: 0)
            } else {
                PaneTitle(text: "Diff", isFocused: store.isDiffFocused)
                Spacer(minLength: 0)
            }
            if let steps = store.contextSteps {
                DiffContextControls(content: steps) { store.send(.context($0)) }
            }
        }
        .modifier(ResolvedPaneTheme())
    }

    private var detail: some View {
        Group {
            if let failure = store.initialFailure {
                StatusMessage(
                    symbol: "exclamationmark.triangle",
                    title: "Could not read the changes",
                    detail: failure
                )
            } else if store.isLoading {
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(theme.colors.paneBackground)
            } else {
                // The banner is added above the content rather than replacing it, so a
                // failed update leaves both the diff and the reviewer's scroll position
                // exactly where they were.
                VStack(spacing: 0) {
                    if let request = store.languageRequest {
                        LanguageRequestBanner(content: request) {
                            store.send(.languageRequested(request.fileExtension))
                        } onDismiss: {
                            store.send(.languageRequestDismissed(request.fileExtension))
                        }
                        Divider()
                    }
                    if let failure = store.updateFailure {
                        UpdateFailureBanner(detail: failure)
                        Divider()
                    }
                    if let failure = store.diff.editor.editFailureBanner {
                        EditFailureBanner(content: failure)
                        Divider()
                    }
                    if let failure = store.marking.markFailureBanner {
                        MarkFailureBanner(content: failure)
                        Divider()
                    }
                    content
                }
            }
        }
        .modifier(ResolvedPaneTheme())
    }

    @ViewBuilder
    private var content: some View {
        if store.hasNothingToReview {
            StatusMessage(
                symbol: "checkmark.circle",
                title: "Nothing to review",
                detail: "The local repository matches HEAD."
            )
        } else {
            DiffView(
                placeholder: store.diff.diffPlaceholder,
                rows: store.diff.hunkContents,
                fileID: store.selectedFileID,
                reveal: store.diff.diffReveal,
                collapsedAtomCount: store.diff.collapsedAtomCount,
                scroll: $diffScroll,
                comments: store.diff.comments?.content,
                // The composer's own round-trips, the shape the editor's take.
                onCommentBodyChange: { store.send(.diff(.comments(.bodyChanged($0)))) },
                onCommentSuggestionChange: { store.send(.diff(.comments(.suggestionChanged($0)))) },
                // The line's chip opens the thread it hangs on, which is the one thing the
                // keyboard cannot say: `c` opens the file's list at its first.
                onComments: { store.send(.diff(.commentsOpened(selecting: $0))) },
                onTopRowChange: { store.send(.diff(.topRowChanged($0))) }
            )
        }
    }
}

/// The card's own open/close animation, driven by `.transition` rather than `.onAppear`-triggered
/// state: a window-less host — a snapshot, `#Preview`'s canvas — never reliably fires `onAppear`,
/// but insertion and removal from the tree is what a transition answers to either way, which is
/// also what lets the card fade out again on `Esc`/`⌘⏎` (ADR-010).
private struct EditorCardLayer: View {
    let content: EditorCardContent
    let onBufferChange: (String) -> Void
    let onEscape: () -> Void
    let onSave: () -> Void

    /// Shared with `ReviewView`, which is what actually starts and reverses the animation.
    fileprivate static let curve = Animation.spring(response: 0.38, dampingFraction: 0.82)

    var body: some View {
        GeometryReader { proxy in
            EditorCard(
                content: content,
                size: Self.cardSize(in: proxy.size),
                onBufferChange: onBufferChange,
                onEscape: onEscape,
                onSave: onSave
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .transition(.opacity)
        }
        .accessibilityAddTraits(.isModal)
    }

    /// Two thirds of the window in both directions, so the card grows when the window does. A
    /// fixed height, not a cap: the card holds the whole file, so it always scrolls.
    private static func cardSize(in container: CGSize) -> CGSize {
        CGSize(width: max(container.width * 0.66, 420), height: max(container.height * 0.66, 260))
    }
}

#if DEBUG
import ReviewAdapterDemo

#Preview("Mixed changes") {
    PreviewCatalog.screen(.mixedChanges).view
}

#Preview("Mixed changes · diff focused") {
    PreviewCatalog.screen(.mixedChanges, focus: .diff).view
}

#Preview("Mixed changes · widened context") {
    PreviewCatalog.screen(.mixedChanges, focus: .diff, context: .lines(10)).view
}

#Preview("Mixed changes · mid-review") {
    PreviewCatalog.screen(.mixedChanges, marks: .midReview).view
}

#Preview("Mixed changes · first file viewed and collapsed") {
    PreviewCatalog.screen(.mixedChanges, marks: .firstFileViewed).view
}

#Preview("Nested folders") {
    PreviewCatalog.screen(.nestedFolders).view
}

#Preview("Moved files") {
    PreviewCatalog.screen(.movedFiles).view
}

#Preview("Added, deleted and binary") {
    PreviewCatalog.screen(.addedDeletedAndBinary).view
}

#Preview("Clean local repository") {
    PreviewCatalog.screen(.clean).view
}

#Preview("Mixed changes · insert") {
    PreviewCatalog.screen(.mixedChanges, focus: .insert).view
}

#Preview("Mixed changes · file-anchored insert") {
    PreviewCatalog.screen(.mixedChanges, fileAnchoredInsert: true).view
}

#Preview("Mixed changes · dark") {
    PreviewCatalog.screen(.mixedChanges, .dark).view
}

#Preview("Mixed changes · mid-review · dark") {
    PreviewCatalog.screen(.mixedChanges, .dark, marks: .midReview).view
}

#Preview("Mixed changes · path copied") {
    PreviewCatalog.screen(.mixedChanges, pathCopied: true).view
}
#endif
