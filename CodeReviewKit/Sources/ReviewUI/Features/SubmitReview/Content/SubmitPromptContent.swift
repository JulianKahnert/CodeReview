import Models

/// The verdict overlay, as the overlay draws it: one row per verdict with its selection already
/// resolved, the refusal to show beside them, and whether a verdict is on its way.
public struct SubmitPromptContent: Equatable, Sendable {
    /// One verdict's row. It carries the verdict itself because the label is a naming decision the
    /// view makes — the *state* it is in is resolved here.
    public struct Choice: Equatable, Sendable, Identifiable {
        public let verdict: ReviewVerdict
        public let selection: SelectionState

        public var id: ReviewVerdict { verdict }

        public init(verdict: ReviewVerdict, selection: SelectionState) {
            self.verdict = verdict
            self.selection = selection
        }
    }

    /// The box under the verdicts. Never absent — both kinds of review have one — so what differs
    /// is what it holds, whether it may be left empty, and whether it has the keyboard.
    public struct Message: Equatable, Sendable {
        /// Which of the two texts this is. The word on screen is the view's call.
        public enum Kind: Equatable, Sendable {
            /// A working tree's commit message — `conclude`'s own parameter (ADR-009).
            case commitMessage
            /// A pull request's review comment, sent as the review's body.
            case reviewComment
        }

        public let kind: Kind
        public let text: String
        /// Whether the verdict under the cursor may go out with this box empty.
        public let isRequired: Bool
        /// Whether the box holds the keyboard.
        public let isWriting: Bool

        public init(kind: Kind, text: String, isRequired: Bool, isWriting: Bool) {
            self.kind = kind
            self.text = text
            self.isRequired = isRequired
            self.isWriting = isWriting
        }
    }

    public let choices: [Choice]
    public let message: Message
    /// The host's own words when it refused the submission, verbatim.
    public let failure: String?
    /// The overlay says so rather than offering a second `⏎` that would be swallowed anyway.
    public let isSubmitting: Bool
    /// What Claude Code proposed and has not been judged, which this submission clears.
    public let openProposals: Int
    public let openHints: Int

    public init(
        choices: [Choice],
        message: Message,
        failure: String?,
        isSubmitting: Bool,
        openProposals: Int = 0,
        openHints: Int = 0
    ) {
        self.choices = choices
        self.message = message
        self.failure = failure
        self.isSubmitting = isSubmitting
        self.openProposals = openProposals
        self.openHints = openHints
    }
}
