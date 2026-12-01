/// A customer's identity in this context — nothing about them beyond the id an order is placed
/// under. Whoever wants a name or an address asks the customer context, not this one.
public struct CustomerID: Hashable, Sendable {
    public let rawValue: String

    public init(_ rawValue: String) {
        self.rawValue = rawValue
    }
}
