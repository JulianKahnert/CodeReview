import Foundation

/// An amount in one currency. Two amounts in different currencies cannot be added — the type
/// refuses rather than silently mixing them, which a bare `Int` never could.
public struct Money: Equatable, Sendable {
    public let minorUnits: Int
    public let currency: Currency

    public init(minorUnits: Int, currency: Currency) {
        self.minorUnits = minorUnits
        self.currency = currency
    }

    public static func + (lhs: Money, rhs: Money) -> Money {
        precondition(lhs.currency == rhs.currency, "Cannot add \(lhs.currency) to \(rhs.currency).")
        return Money(minorUnits: lhs.minorUnits + rhs.minorUnits, currency: lhs.currency)
    }

    public var formatted: String {
        String(format: "%.2f %@", Double(minorUnits) / 100, currency.rawValue.uppercased())
    }

    public static let zero = Money(minorUnits: 0, currency: .eur)
}

/// The currencies this context bills in — small on purpose, since adding one is a business
/// decision, not a code change this file should hide.
public enum Currency: String, Sendable {
    case eur
    case usd
}
