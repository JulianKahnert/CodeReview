/// What the pull request says about itself: the description a reviewer reads before the diff, and
/// the handful of facts that decide whether it can land.
///
/// It rides the ``ChangeSet`` beside the files for ``ReviewThread``'s reason — the poll that keeps
/// the diff live already sees it move, and a second read loop is where two implementations of one
/// seam start to drift (ADR-006). A working tree has none of this and answers with `nil`.
///
/// Every fact here is about the *pull request*, never about the people on it: "approved" is a state
/// in the same category as "has conflicts", and who said it stays deliberately invisible
/// (see the manual's "What the App Deliberately Cannot Do").
public struct PullRequestFacts: Equatable, Sendable {
    public let title: String
    /// The description, empty where the host sent none — a pull request with no body is a fact, not
    /// a failure to read one.
    public let body: String
    public let author: String
    public let baseBranch: String
    public let headBranch: String
    public let state: State
    /// `nil` means auto-merge is off, which the card still states: absence is an answer here.
    public let autoMerge: AutoMerge?
    /// `nil` while GitHub is still computing it — deliberately tri-state, because "no conflicts" and
    /// "not known yet" are different things to tell a reviewer (ADR-006).
    public let hasConflicts: Bool?
    /// The half only GraphQL answers. `nil` is "could not be read", never "none" — absent is not
    /// empty, exactly as with ``ChangeSet/threads`` (ADR-006).
    public let signals: Signals?
    /// Unlike `signals`, this rides the same REST read that produces the rest of the card, so `[]`
    /// is *no labels* rather than *unread* — the one fact here that is not tri-state.
    public let labels: [Label]
    /// The commit the read saw, which is what a proposal's line text is checked against. `nil`
    /// where the read did not ask for it — the chooser's GraphQL batch.
    public let headCommit: String?

    public init(
        title: String,
        body: String,
        author: String,
        baseBranch: String,
        headBranch: String,
        state: State,
        autoMerge: AutoMerge? = nil,
        hasConflicts: Bool? = nil,
        signals: Signals? = nil,
        labels: [Label] = [],
        headCommit: String? = nil
    ) {
        self.title = title
        self.body = body
        self.author = author
        self.baseBranch = baseBranch
        self.headBranch = headBranch
        self.state = state
        self.autoMerge = autoMerge
        self.hasConflicts = hasConflicts
        self.signals = signals
        self.labels = labels
        self.headCommit = headCommit
    }

    /// One label as the host holds it: the name it is read by, and the six hex digits it is drawn in.
    public struct Label: Equatable, Hashable, Sendable {
        public let name: String
        /// `d73a4a` — six hex digits, no `#`, in whatever case the host sent them.
        public let color: String

        public init(name: String, color: String) {
            self.name = name
            self.color = color
        }
    }

    /// Where the pull request stands. `merged` outranks `closed`: every merged pull request is also
    /// a closed one, and the merge is what the reviewer is being told.
    public enum State: Equatable, Hashable, Sendable {
        case draft
        case open
        case merged
        case closed
    }

    /// Auto-merge as GitHub holds it: armed, with the merge it will perform.
    public struct AutoMerge: Equatable, Sendable {
        public enum Method: Equatable, Hashable, Sendable {
            case merge
            case squash
            case rebase
        }

        public let method: Method

        public init(method: Method) {
            self.method = method
        }
    }

    /// The pull request's own verdict, which is not a list of who gave it.
    public enum ReviewDecision: Equatable, Hashable, Sendable {
        case approved
        case changesRequested
        case reviewRequired
        /// Nobody has been asked and nobody has answered — the host's own `null`.
        case none
    }

    /// GitHub's `mergeStateStatus`, which says why a mergeable pull request still cannot land.
    public enum MergeState: Equatable, Hashable, Sendable {
        case clean
        case blocked
        case behind
        case dirty
        case unstable
        case draft
        /// The host would not say — what it answers without push access, among other things.
        case unknown
    }

    /// The commit status rollup of the head commit, in the four shapes a reviewer acts on.
    public enum Checks: Equatable, Hashable, Sendable {
        case passing
        case failing
        case pending
        /// The head commit has no checks at all.
        case none
    }

    /// The three facts that move without the diff moving, which is why the poll asks for them every
    /// cycle rather than only when the file list changes (ADR-006).
    public struct Signals: Equatable, Sendable {
        public let reviewDecision: ReviewDecision
        public let mergeState: MergeState
        public let checks: Checks

        public init(reviewDecision: ReviewDecision, mergeState: MergeState, checks: Checks) {
            self.reviewDecision = reviewDecision
            self.mergeState = mergeState
            self.checks = checks
        }
    }
}
