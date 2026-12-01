/// A predicate about an ``Order``, named and typed on its own rather than inlined at the one call
/// site that needs it today — fulfilment is expected to add a second reason an order is not
/// placeable, and this is where that reason will live instead of a second `if`.
public enum OrderSpecification {
    /// An order with nothing worth billing for is refused before the aggregate ever sees the
    /// request — the check does not belong to `Order` itself, since what counts as "worth
    /// billing for" is this context's business rule, not the aggregate's own invariant.
    public static func isPlaceable(_ order: Order) -> Bool {
        order.status == .draft && order.total.minorUnits > 0
    }
}
