/// How much of the changes under review the seam is asked for. A pull request accumulates
/// commits while it is being read, so "what is new since I last looked" is a different
/// question from "what does this change" — and only the reviewer knows which one they mean.
///
/// A working tree has one answer to both: it is diffed against `HEAD` every time, so
/// `.libGit2` takes this and ignores it.
public enum DiffRange: Equatable, Hashable, Sendable {
    case all
    case sinceLastReview
}
