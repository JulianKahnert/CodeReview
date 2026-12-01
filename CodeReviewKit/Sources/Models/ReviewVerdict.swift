/// How a review ends. `CaseIterable` in the order the verdict is offered in, so the overlay
/// listing it and the value it submits cannot drift apart.
public enum ReviewVerdict: String, CaseIterable, Equatable, Sendable {
    case approve
    case requestChanges
    case comment
}
