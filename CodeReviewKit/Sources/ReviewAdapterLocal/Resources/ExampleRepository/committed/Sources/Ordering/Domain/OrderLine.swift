import Foundation

/// One product on an order, identified by its own id — two lines for the same product on the
/// same order are not the same line, which is what makes this an entity rather than a value
/// object: it has a lifecycle `Order` tracks by identity, not by content.
public struct OrderLine: Identifiable, Sendable {
    public let id: UUID
    public let productID: String
    public let quantity: Int
    public let unitPrice: Money

    public init(id: UUID = UUID(), productID: String, quantity: Int, unitPrice: Money) {
        self.id = id
        self.productID = productID
        self.quantity = quantity
        self.unitPrice = unitPrice
    }

    public var lineTotal: Money {
        Money(minorUnits: unitPrice.minorUnits * quantity, currency: unitPrice.currency)
    }
}
