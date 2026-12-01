import Foundation

/// The aggregate root: every invariant about an order is enforced here, and nowhere else in this
/// context touches its lines directly once one exists.
public struct Order: Identifiable, Sendable {
    public let id: UUID
    public let customerID: CustomerID
    public private(set) var lines: [OrderLine]
    public private(set) var status: Status

    /// Where a draft can still gain lines, where it can only be looked at, and where it has been
    /// withdrawn instead of billed.
    public enum Status: Sendable {
        case draft
        case placed
        case cancelled
    }

    public init(id: UUID = UUID(), customerID: CustomerID) {
        self.id = id
        self.customerID = customerID
        lines = []
        status = .draft
    }

    /// Adds one item to the draft. Refused once the order has been placed — the lines an order
    /// billing has already seen do not change under it.
    public mutating func add(_ item: OrderLine) throws {
        guard status == .draft else { throw OrderError.alreadyPlaced }
        lines.append(item)
    }

    /// The sum of every line, in the currency the first one set — an order that mixes
    /// currencies never reaches this far, because ``Money/+(_:_:)`` refuses it line by line.
    public var total: Money {
        lines.reduce(.zero) { $0 + $1.lineTotal }
    }

    public var lineCount: Int {
        lines.count
    }

    /// The invariant that gives this aggregate its name: nothing is placed with nothing on it,
    /// or for nothing — a line with a zero-value item does not count as one worth billing for.
    public mutating func place() throws -> OrderPlaced {
        guard status == .draft else { throw OrderError.alreadyPlaced }
        guard !lines.isEmpty, total.minorUnits > 0 else { throw OrderError.emptyOrder }
        status = .placed
        return OrderPlaced(orderID: id, customerID: customerID, total: total, placedAt: Date())
    }

    /// Withdraws a placed order before billing acts on it. Once cancelled it stays cancelled —
    /// there is no path back to `draft`, because whatever asked for the cancellation is not this
    /// aggregate's to second-guess.
    public mutating func cancel() throws -> OrderCancelled {
        guard status == .placed else { throw OrderError.notPlaced }
        status = .cancelled
        return OrderCancelled(orderID: id, customerID: customerID)
    }
}

/// Raised once ``Order/cancel()`` succeeds — billing's cue to stop expecting payment for an order
/// it may already have seen.
public struct OrderCancelled: Sendable {
    public let orderID: Order.ID
    public let customerID: CustomerID
}

/// What ``Order`` refuses to do, rather than doing it wrong.
public enum OrderError: Error, Equatable {
    case emptyOrder
    case alreadyPlaced
    case notPlaced
}
