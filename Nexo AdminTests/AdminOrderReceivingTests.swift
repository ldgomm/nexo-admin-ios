import Foundation
import XCTest
@testable import Nexo_Admin

final class AdminOrderReceivingTests: XCTestCase {
    private func line(ordered: String, accepted: String) -> AdminPurchaseOrderLineDTO {
        .init(id: "pol_test", kind: "SERVICE", catalogItemId: nil, catalogItemSnapshot: nil,
              descriptionSnapshot: "Servicio de prueba",
              orderedQuantity: .init(value: ordered, unitCode: "H", allowsDecimal: true), receivedQuantity: accepted,
              unitCost: nil, discountAmount: nil, priceTaxMode: "TAX_EXCLUSIVE", taxProfileId: "tax_test",
              taxProfileVersion: 1, taxes: nil, grossAmount: nil, netAmount: nil, taxAmount: nil,
              lineTotal: nil, targetWarehouseId: nil, notes: nil)
    }

    func testOrderReceivingOutstandingIsExactThroughTwelveDecimalPlaces() throws {
        let row = try line(ordered: "10.000000000001", accepted: "4.000000000000").toDomain(currency: "USD", costsVisible: false)
        XCTAssertEqual(row.orderedQuantity.formatted, "10.000000000001")
        XCTAssertEqual(row.receivedQuantityFormatted, "4")
        XCTAssertEqual(row.outstandingQuantityFormatted, "6.000000000001")
        let full = try line(ordered: "10", accepted: "10").toDomain(currency: "USD", costsVisible: false)
        XCTAssertEqual(full.outstandingQuantity, 0)
    }

    func testOrderReceivingRejectsOverageAndMalformedWireQuantities() {
        for invalid in ["10.000000000001", "-1", "4x", "4,5", "NaN", "1e-3", "4\n"] {
            XCTAssertThrowsError(try line(ordered: "10", accepted: invalid).toDomain(currency: "USD", costsVisible: false))
        }
    }

    func testOrderReceivingDistinguishesOpenAndClosedShortfallsAndPermissions() {
        XCTAssertEqual(Set(AdminPurchaseOrderStatus.allCases.filter(\.canReceive).map(\.rawValue)), ["SENT", "PARTIALLY_RECEIVED"])
        XCTAssertEqual(AdminPurchaseOrderStatus.closed.outstandingLabel, "Sin recibir al cierre")
        XCTAssertEqual(AdminPurchaseOrderStatus.cancelled.outstandingLabel, "Sin recibir al cierre")
        XCTAssertTrue(AdminPurchaseOrderAccess.canView(["business.full_access"]))
        XCTAssertTrue(AdminPurchaseOrderAccess.canViewCosts(["business.full_access"]))
        XCTAssertTrue(AdminPurchaseOrderAccess.canView(["purchase_orders.view"]))
        XCTAssertFalse(AdminPurchaseOrderAccess.canViewCosts(["purchase_orders.view"]))
    }

    @MainActor func testOrderReceivingDiscardsStaleDetailWhenAccessIsLost() async {
        let repository = AdminProcurementTestRepository()
        let model = AdminPurchaseOrderViewModel(repository: repository, permissions: ["purchase_orders.view"])
        await model.refresh()
        guard let first = model.purchaseOrders.first else { return XCTFail("Falta una orden inicial") }
        repository.purchaseOrderDetailResult = .failure(AppError.forbidden)
        await model.refreshDetail(id: first.id)
        XCTAssertNil(model.order(id: first.id))
        XCTAssertNotNil(model.detailErrorMessage)
    }

    func testOrderReceivingClientBindsBranchQueryAndRejectsSessionSwitch() async throws {
        let transport = OrderTransport()
        let client = AdminPurchaseOrderClient(apiClient: transport)
        let request = AdminPurchaseOrderListRequestDTO(branchId: "br_test", supplierId: nil, status: "SENT", expectedFrom: nil,
            expectedTo: nil, query: "OC+A", limit: 25, cursor: nil)
        let page = try await client.list(request)
        XCTAssertTrue(page.purchaseOrders.isEmpty)
        XCTAssertEqual(transport.endpoint?.method, .get)
        XCTAssertEqual(transport.endpoint?.readContext, transport.origin)
        XCTAssertEqual(transport.endpoint?.queryItems.first(where: { $0.name == "query" })?.value, "OC+A")
        XCTAssertEqual(transport.endpoint?.queryItems.first(where: { $0.name == "branchId" })?.value, "br_test")
        transport.switchSession = true
        do { _ = try await client.list(request); XCTFail("Aceptó la página de una sesión anterior") }
        catch APICommandError.contextChanged {} catch { XCTFail("\(error)") }
    }
}

private final class OrderTransport: APIClient, APIReadContextProviding, @unchecked Sendable {
    var origin = APICommandContext(organizationId: "org_test", userId: "user_test", sessionId: "session_a")
    var endpoint: APIEndpoint?
    var switchSession = false
    func currentReadContext() throws -> APICommandContext { origin }
    func send<Response: Decodable & Sendable>(_ endpoint: APIEndpoint) async throws -> Response {
        self.endpoint = endpoint
        if switchSession { origin = .init(organizationId: "org_other", userId: "user_test", sessionId: "session_b") }
        return try JSONDecoder().decode(Response.self, from: Data(#"{"purchaseOrders":[],"hasMore":false,"nextCursor":null}"#.utf8))
    }
    func send<Body: Encodable & Sendable, Response: Decodable & Sendable>(_ endpoint: APIEndpoint, body: Body) async throws -> Response {
        throw AppError.invalidURL
    }
}
