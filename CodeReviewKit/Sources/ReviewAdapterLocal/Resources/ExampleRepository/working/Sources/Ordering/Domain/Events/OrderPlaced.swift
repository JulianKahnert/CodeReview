import Foundation

/// Raised once an order clears ``Order/place()``'s invariant — the moment another bounded
/// context (billing, fulfilment) would react to, carrying everything it needs without a
/// second read back into this one.
public struct OrderPlaced: Sendable {
    public let orderID: Order.ID
    public let customerID: CustomerID
    public let total: Money
    public let placedAt: Date
}
