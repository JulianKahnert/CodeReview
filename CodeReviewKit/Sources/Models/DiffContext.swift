/// How many unchanged lines the diff carries around every change — one size for the whole
/// review, stepped rather than free, and part of what the seam is asked for rather than
/// something the view widens afterwards.
public enum DiffContext: Equatable, Hashable, Sendable {
    /// Any size from `minimum` up, one line at a time.
    case lines(Int)
    /// A direct jump, not a step on the `lines` ladder — asked for by its own button
    /// rather than reached by widening enough times.
    case full

    public static let `default` = Self.lines(3)
    /// Narrowing never goes below one line of context either side of a change.
    public static let minimum = 1
    /// git clamps `--unified=` to a file's own length, so a number this large reads as
    /// "the whole file" without any special-casing at the git-invocation call sites.
    private static let fullSentinel = 1_000_000

    /// Which way the reviewer asked to go, named for the ask rather than for `}` / `{`.
    public enum Change: Equatable, Hashable, Sendable {
        case widen
        case narrow
        case full
    }

    /// The inverse of `lines`, so a persisted line count round-trips through `.full` too.
    public init(lines: Int) {
        self = lines >= Self.fullSentinel ? .full : .lines(max(Self.minimum, lines))
    }

    /// Clamped at the floor — nothing in this app wraps around (ADR-003). `.full` is a toggle:
    /// asked for again it lands on `.default`, which is where narrowing out of it lands too.
    public func stepped(_ change: Change) -> Self {
        switch change {
        case .full:
            return self == .full ? .default : .full

        case .widen:
            guard case let .lines(count) = self else { return self }
            return .lines(count + 1)

        case .narrow:
            switch self {
            case .full: return .default
            case let .lines(count): return .lines(max(Self.minimum, count - 1))
            }
        }
    }

    /// git's `--unified=<n>`.
    package var lines: Int {
        switch self {
        case .full: Self.fullSentinel
        case let .lines(count): count
        }
    }
}
