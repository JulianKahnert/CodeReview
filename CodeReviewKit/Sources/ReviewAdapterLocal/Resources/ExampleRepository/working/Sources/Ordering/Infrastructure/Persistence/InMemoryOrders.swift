import Foundation

/// A repository backed by nothing but a dictionary — good enough for a first read of this
/// context, and swapped for a real store at the seam ``OrderRepository`` draws.
public final class InMemoryOrders: OrderRepository, @unchecked Sendable {
    private var storage: [Order.ID: Order] = [:]
    private var savedAt: [Order.ID: Date] = [:]
    private let lock = NSLock()

    public init() {}

    public func find(_ id: Order.ID) async throws -> Order? {
        lock.lock()
        defer { lock.unlock() }
        return storage[id]
    }

    /// Also stamps the write, so a read replica could answer "as of" without a second store.
    public func save(_ order: Order) async throws {
        lock.lock()
        defer { lock.unlock() }
        storage[order.id] = order
        savedAt[order.id] = Date()
    }
}
