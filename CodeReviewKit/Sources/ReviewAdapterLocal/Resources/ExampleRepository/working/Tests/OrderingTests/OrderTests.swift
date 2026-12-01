import Testing

@testable import Ordering

@Suite("Order")
struct OrderTests {
    @Test("An order with no lines cannot be placed")
    func refusesAnEmptyOrder() throws {
        var order = Order(customerID: CustomerID("test-customer"))
        #expect(throws: OrderError.emptyOrder) {
            try order.place()
        }
    }

    @Test("A placed order can be cancelled, and not placed again")
    func cancelsAPlacedOrder() throws {
        var order = Order(customerID: CustomerID("test-customer"))
        try order.add(OrderLine(productID: "widget", quantity: 1, unitPrice: Money(minorUnits: 500, currency: .eur)))
        _ = try order.place()

        _ = try order.cancel()
        #expect(order.status == .cancelled)
        #expect(throws: OrderError.alreadyPlaced) {
            try order.add(OrderLine(productID: "widget", quantity: 1, unitPrice: .zero))
        }
    }
}
