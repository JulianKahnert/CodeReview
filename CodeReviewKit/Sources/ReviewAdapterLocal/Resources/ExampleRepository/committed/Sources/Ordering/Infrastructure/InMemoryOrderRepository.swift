import Foundation

/// A repository backed by nothing but a dictionary — good enough for a first read of this
/// context, and swapped for a real store at the seam ``OrderRepository`` draws.
public final class InMemoryOrderRepository: OrderRepository, @unchecked Sendable {
    private var storage: [Order.ID: Order] = [:]
    private let lock = NSLock()

    public init() {}

    public func find(_ id: Order.ID) async throws -> Order? {
        lock.lock()
        defer { lock.unlock() }
        return storage[id]
    }

    public func save(_ order: Order) async throws {
        lock.lock()
        defer { lock.unlock() }
        storage[order.id] = order
    }
}
