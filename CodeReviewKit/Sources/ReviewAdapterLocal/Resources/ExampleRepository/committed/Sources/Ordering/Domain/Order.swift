import Foundation

/// The aggregate root: every invariant about an order is enforced here, and nowhere else in this
/// context touches its lines directly once one exists.
public struct Order: Identifiable, Sendable {
    public let id: UUID
    public let customerID: CustomerID
    public private(set) var lines: [OrderLine]
    public private(set) var status: Status

    /// Where a draft can still gain lines, and where it can only be looked at.
    public enum Status: Sendable {
        case draft
        case placed
    }

    public init(id: UUID = UUID(), customerID: CustomerID) {
        self.id = id
        self.customerID = customerID
        lines = []
        status = .draft
    }

    /// Adds one line to the draft. Refused once the order has been placed — the lines an order
    /// billing has already seen do not change under it.
    public mutating func add(_ line: OrderLine) throws {
        guard status == .draft else { throw OrderError.alreadyPlaced }
        lines.append(line)
    }

    /// The sum of every line, in the currency the first one set — an order that mixes
    /// currencies never reaches this far, because ``Money/+(_:_:)`` refuses it line by line.
    public var total: Money {
        lines.reduce(.zero) { $0 + $1.lineTotal }
    }

    public var lineCount: Int {
        lines.count
    }

    /// The invariant that gives this aggregate its name: nothing is placed with nothing on it.
    /// Once this returns, the order is billing's to see — nothing in this type moves it back.
    public mutating func place() throws -> OrderPlaced {
        guard status == .draft else { throw OrderError.alreadyPlaced }
        guard !lines.isEmpty else { throw OrderError.emptyOrder }
        status = .placed
        return OrderPlaced(orderID: id, customerID: customerID, total: total, placedAt: Date())
    }
}

/// What ``Order`` refuses to do, rather than doing it wrong.
public enum OrderError: Error, Equatable {
    case emptyOrder
    case alreadyPlaced
}
