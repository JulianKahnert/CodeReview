/// Where an ``Order`` is found and put back — the aggregate's own persistence boundary, with no
/// hint in its signature of what backs it.
public protocol OrderRepository: Sendable {
    func find(_ id: Order.ID) async throws -> Order?
    func save(_ order: Order) async throws
}
