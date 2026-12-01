/// Orchestrates placing an order: loads it, asks the aggregate to place itself, saves the result,
/// and hands the event to whoever else in the process wants to react — nothing here re-checks an
/// invariant the aggregate already owns.
public struct PlaceOrderService: Sendable {
    private let repository: OrderRepository
    private let onPlaced: @Sendable (OrderPlaced) async -> Void

    public init(
        repository: OrderRepository,
        onPlaced: @escaping @Sendable (OrderPlaced) async -> Void = { _ in }
    ) {
        self.repository = repository
        self.onPlaced = onPlaced
    }

    public func place(_ orderID: Order.ID) async throws {
        guard var order = try await repository.find(orderID) else {
            throw PlaceOrderError.notFound(orderID)
        }
        guard OrderSpecification.isPlaceable(order) else {
            throw OrderError.emptyOrder
        }
        let event = try order.place()
        try await repository.save(order)
        await onPlaced(event)
    }
}

/// What this service refuses to do, as opposed to what ``Order`` itself refuses (``OrderError``).
public enum PlaceOrderError: Error, Equatable {
    case notFound(Order.ID)
}
