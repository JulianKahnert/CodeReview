import Models

/// The offer, resolved: the address is there from the first frame, the title and the
/// state arrive when the host answers — or never, which is a state the card renders too.
struct PullRequestSuggestionContent: Equatable {
    /// `owner/repo #123`, the way this app names a pull request wherever it has room for a line.
    let address: String
    let title: String?
    let state: PullRequestFacts.State?
    /// True until the host has answered, so the title's held lines read as a loading
    /// placeholder rather than as an empty gap.
    var isAwaitingTitle = false
}
