/// What a row claims about its mark, as one value: the three states a checkbox can show, plus the
/// wait before the store has answered. One enum rather than a pair of `Bool`s — "viewed *and*
/// partly viewed" is then not a state the resolution can hand a view by accident (ADR-009).
public enum MarkState: Equatable, Sendable, CaseIterable {
    /// The store holds this atom's change whole.
    case viewed
    /// Part of it, never all: at a file, some of its hunks; at a hunk or one of its
    /// runs, some of its change lines (ADR-009).
    case partiallyViewed
    case unviewed
    /// A mark is with the store and has not answered. Neither the old value nor the new one is true
    /// yet, so the row claims neither (ADR-009).
    case pending
}
