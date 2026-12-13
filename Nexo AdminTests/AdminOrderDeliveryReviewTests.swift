import Foundation
import XCTest
@testable import Nexo_Admin

final class AdminOrderDeliveryReviewTests: XCTestCase {
    private typealias Row = [String: Any]

    private func line(_ id: String = "line_a", unit: String = "EA", ordered: String = "10", accepted: String = "7") -> Row {
        ["id": id, "kind": "STOCK_ITEM", "catalogItemId": "item_one", "descriptionSnapshot": id,
         "catalogItemSnapshot": ["catalogItemId": "item_one", "localName": "Sample", "unitCode": unit, "taxProfileId": "profile", "taxProfileVersion": 1] as Row,
         "orderedQuantity": ["value": ordered, "unitCode": unit, "allowsDecimal": true] as Row,
         "receivedQuantity": accepted, "priceTaxMode": "TAX_EXCLUSIVE", "taxProfileId": "profile", "taxProfileVersion": 1]
    }

    private func order(_ rows: [Row], version: Int = 2, status: String = "PARTIALLY_RECEIVED") throws -> AdminPurchaseOrder {
        let terms = ["mode": "IMMEDIATE"]
        let body: Row = ["id": "po_one", "branchId": "branch", "supplierId": "supplier", "orderNumber": "PO1", "status": status,
            "currency": "USD", "lines": rows, "attachmentIds": [], "version": version, "paymentTermsSnapshot": terms,
            "supplierSnapshot": ["supplierId": "supplier", "legalName": "Sample", "paymentTerms": terms, "defaultCurrency": "USD"] as Row,
            "createdAt": "2026-01-01T00:00:00Z", "updatedAt": "2026-01-01T00:00:00Z", "createdBy": "reader", "updatedBy": "reader"]
        let data = try JSONSerialization.data(withJSONObject: body)
        return try JSONDecoder().decode(AdminPurchaseOrderDTO.self, from: data).toDomain()
    }

    private func received(_ key: String?, delivered: String = "5", accepted: String = "4", rejected: String = "1", unit: String = "EA", id: String = "r_line") -> Row {
        var result: Row = ["id": id, "kind": "STOCK_ITEM", "catalogItemId": "item_one",
            "receivedQuantity": ["value": delivered, "unitCode": unit, "allowsDecimal": true] as Row, "unitCode": unit,
            "acceptedQuantity": accepted, "rejectedQuantity": rejected, "warehouseId": "warehouse", "trackedUnits": [],
            "itemSnapshot": ["catalogItemId":"item_one","localName":"Sample","unitCode":unit]]
        result["purchaseOrderLineId"] = key
        return result
    }

    private func receipt(_ id: String, _ rows: [Row], branch: String = "branch", supplier: String = "supplier",
                         purchase: String = "po_one", status: String = "CONFIRMED", version: Int = 1) throws -> AdminPurchaseReceipt {
        let body: Row = ["id": id, "branchId": branch, "supplierId": supplier, "purchaseOrderId": purchase, "receiptNumber": id,
            "status": status, "warehouseId": "warehouse", "receivedAt": "2026-01-01T00:00:00Z", "lines": rows,
            "attachmentIds": [], "inventoryMovementIds": [], "createdBy": "reader", "updatedBy": "reader", "version": version,
            "createdAt": "2026-01-01T00:00:00Z", "updatedAt": "2026-01-01T00:00:00Z"]
        return try JSONDecoder().decode(AdminPurchaseReceiptDTO.self, from: JSONSerialization.data(withJSONObject: body)).toDomain()
    }

    @MainActor
    private func review(_ document: AdminPurchaseOrder, _ history: [AdminPurchaseReceipt]) async throws -> AdminOrderDeliveryReview {
        try await AdminOrderDeliveryReview.load(id: "po_one", branch: "branch", supplier: "supplier", checkContext: {},
            order: { _ in document }, receipts: { q in
                XCTAssertEqual(q.branchId, "branch"); XCTAssertEqual(q.supplierId, "supplier")
                XCTAssertEqual(q.purchaseOrderId, "po_one"); XCTAssertEqual(q.status, .confirmed)
                return AdminPurchaseReceiptPage(receipts: history, nextCursor: nil, hasMore: false)
            })
    }

    @MainActor func testDeliveryReviewAddsSplitDeliveriesAndPreservesOutstanding() async throws {
        let doc = try order([line(), line("line_b", unit: "BOX", ordered: "2", accepted: "0")])
        let a = try receipt("delivery_a", [received("line_a")])
        let b = try receipt("delivery_b", [received("line_a", delivered: "4", accepted: "3", rejected: "1")])
        let report = try await review(doc, [a,b])
        XCTAssertEqual(report.lines.map(\.delivered), [9,0]); XCTAssertEqual(report.lines.map(\.accepted), [7,0])
        XCTAssertEqual(report.lines.map(\.rejected), [2,0]); XCTAssertEqual(report.lines.map(\.outstanding), [3,2])
        XCTAssertEqual(report.receiptCount, 2); XCTAssertFalse(report.needsReview)
    }

    @MainActor func testDeliveryReviewDoesNotAssignByProductOrConvertOtherUnits() async throws {
        let doc = try order([line(accepted: "4")])
        let r = try receipt("delivery", [received(nil), received("line_a", unit: "BOX", id: "other"), received("unknown", id: "unknown")])
        let report = try await review(doc, [r])
        XCTAssertEqual(report.unassignedLines, 3); XCTAssertEqual(report.lines[0].delivered, 0)
        XCTAssertEqual(report.lines[0].difference, 4); XCTAssertTrue(report.needsReview)
    }

    @MainActor func testDeliveryReviewLeavesARejectedDeliveryOutstandingAtClosure() async throws {
        let report = try await review(order([line(accepted: "0")], status: "CLOSED"),
            [receipt("r", [received("line_a", delivered: "6", accepted: "0", rejected: "6")])])
        XCTAssertEqual(report.status, .closed); XCTAssertEqual(report.lines[0].rejected, 6)
        XCTAssertEqual(report.lines[0].outstanding, 10); XCTAssertFalse(report.needsReview)
    }

    @MainActor func testDeliveryReviewRetainsFractionalUnitsExactly() async throws {
        let report = try await review(order([line(unit: "KG", ordered: "1", accepted: "0.000000000002")]),
            [receipt("r", [received("line_a", delivered: "0.000000000003", accepted: "0.000000000002", rejected: "0.000000000001", unit: "KG")])])
        XCTAssertEqual(report.lines[0].rejected, Decimal(string: "0.000000000001"))
        XCTAssertEqual(report.lines[0].outstanding, Decimal(string: "0.999999999998")); XCTAssertFalse(report.needsReview)
    }

    @MainActor func testDeliveryReviewShowsGapWhenNoConfirmedReceiptsAreVisible() async throws {
        let report = try await review(order([line()]), [])
        XCTAssertEqual(report.receiptCount, 0); XCTAssertEqual(report.lines[0].difference, 7)
        XCTAssertEqual(report.lines[0].outstanding, 3); XCTAssertTrue(report.needsReview)
    }

    @MainActor func testDeliveryReviewRejectsWrongOrderBranchSupplierAndReceiptStatus() async throws {
        let doc = try order([line()])
        for wrong in [try receipt("r", [received("line_a")], branch: "elsewhere"),
                      try receipt("r", [received("line_a")], supplier: "other"),
                      try receipt("r", [received("line_a")], purchase: "po_other"),
                      try receipt("r", [received("line_a")], status: "DRAFT"),
                      try receipt("r", [received("line_a")], status: "CANCELLED")] {
            do { _ = try await review(doc, [wrong]); XCTFail("Received a report outside the requested scope") }
            catch AdminOrderDeliveryReview.ReadError.mixedScope { }
        }
    }

    @MainActor func testDeliveryReviewVerifiesEveryPageAndRetriesChangedReceiptVersion() async throws {
        let doc = try order([line(accepted: "8")])
        let a = try receipt("a", [received("line_a")])
        let b = try receipt("b", [received("line_a")])
        let updated = try receipt("b", [received("line_a")], version: 2)
        var calls = 0
        let result = try await AdminOrderDeliveryReview.load(id: doc.id, branch: doc.branchId, supplier: doc.supplierId,
            pageSize: 1, checkContext: {}, order: { _ in doc }, receipts: { query in
                calls += 1
                if query.cursor == nil { return .init(receipts: [a], nextCursor: "more", hasMore: true) }
                XCTAssertEqual(query.cursor, "more")
                return .init(receipts: [calls == 2 ? b : updated], nextCursor: nil, hasMore: false)
            })
        XCTAssertEqual(calls, 8); XCTAssertEqual(result.receiptCount, 2); XCTAssertFalse(result.needsReview)
    }

    @MainActor func testDeliveryReviewDiscardsChangingOrderAndTriesOnceMore() async throws {
        let first = try order([line(accepted: "0")], version: 1)
        let latest = try order([line(accepted: "4")], version: 2)
        let r = try receipt("r", [received("line_a")])
        var reads = 0
        let report = try await AdminOrderDeliveryReview.load(id: first.id, branch: first.branchId, supplier: first.supplierId,
            checkContext: {}, order: { _ in reads += 1; return reads == 1 ? first : latest },
            receipts: { _ in .init(receipts: [r], nextCursor: nil, hasMore: false) })
        XCTAssertEqual(reads, 4); XCTAssertEqual(report.version, 2); XCTAssertFalse(report.needsReview)
    }

    @MainActor func testDeliveryReviewRejectsDuplicateReceiptsAndCursorCycles() async throws {
        let doc = try order([line()])
        let a = try receipt("a", [received("line_a")])
        let b = try receipt("b", [received("line_a")])
        do { _ = try await review(doc, [a,a]); XCTFail("Duplicate receipt counted") }
        catch AdminOrderDeliveryReview.ReadError.changed { }
        do {
            _ = try await AdminOrderDeliveryReview.load(id: doc.id, branch: doc.branchId, supplier: doc.supplierId, pageSize: 1,
                checkContext: {}, order: { _ in doc }, receipts: { q in
                    .init(receipts: [q.cursor == nil ? a : b], nextCursor: "loop", hasMore: true)
                }); XCTFail("Repeated cursor accepted")
        } catch AdminOrderDeliveryReview.ReadError.invalidPage { }
    }

    @MainActor func testDeliveryReviewStopsOnSessionChangeOrAccessDenial() async throws {
        let doc = try order([line()])
        var readable = true, orderReads = 0
        do {
            _ = try await AdminOrderDeliveryReview.load(id: doc.id, branch: doc.branchId, supplier: doc.supplierId,
                checkContext: { if !readable { throw AppError.unauthorized } }, order: { _ in orderReads += 1; return doc },
                receipts: { _ in readable = false; return .init(receipts: [], nextCursor: nil, hasMore: false) })
            XCTFail("Exposed a previous session's report")
        } catch AppError.unauthorized { }
        XCTAssertEqual(orderReads, 1)
        do {
            _ = try await AdminOrderDeliveryReview.load(id: doc.id, branch: doc.branchId, supplier: doc.supplierId,
                checkContext: {}, order: { _ in doc }, receipts: { _ in throw AppError.forbidden })
            XCTFail("Reported zero receipts for a denied user")
        } catch AppError.forbidden { }
    }

    @MainActor func testDeliveryReviewFromOrderScreenChecksBothPermissionsAndPassesItsBranch() async throws {
        let repository = AdminProcurementTestRepository()
        let screen = AdminPurchaseOrderViewModel(repository: repository, permissions: ["business.full_access"])
        await screen.refresh()
        let selected = try XCTUnwrap(screen.purchaseOrders.first)
        let result = try await screen.deliveryReview(for: selected)
        XCTAssertEqual(result.orderId, selected.id)
        XCTAssertEqual(repository.purchaseReceiptListQueries.last?.purchaseOrderId, selected.id)
        XCTAssertEqual(repository.purchaseReceiptListQueries.last?.branchId, selected.branchId)
        let calls = repository.purchaseReceiptListQueries.count
        let restricted = AdminPurchaseOrderViewModel(repository: repository, permissions: ["purchase_orders.view"])
        do { _ = try await restricted.deliveryReview(for: selected); XCTFail("Opened receipts without permission") }
        catch AppError.forbidden { }
        XCTAssertEqual(repository.purchaseReceiptListQueries.count, calls)
    }
}

extension AdminOrderDeliveryReviewTests {
    private func toleranceData(_ changes: Row=[:],group: Row=[:]) throws -> ReceiptOrderTolerance {
        let quantities: Row=["orderLine":"line_a","unit":"EA","ordered":"10","previous":"7",
            "delivered":"6","accepted":"4","rejected":"2","outstanding":"3","excess":"1","remaining":"0"]
        let source: Row=["order":"po_one","orderVersion":2,"receipt":"receipt_a","receiptVersion":1,
            "state":"EXCESS","allowedExcess":"0","lines":[quantities.merging(group) { _,v in v }]]
        return try JSONDecoder().decode(ReceiptOrderTolerance.self,from:JSONSerialization.data(withJSONObject:source.merging(changes) { _,v in v }))
    }

    private func draftReceipt(branch: String="branch",supplier: String="supplier",version: Int=1,status: String="DRAFT") throws -> AdminPurchaseReceipt {
        try receipt("receipt_a",[received("line_a",delivered:"6",accepted:"4",rejected:"2")],
            branch:branch,supplier:supplier,status:status,version:version)
    }

    func testPurchaseToleranceAppliesPriorReceiptsAndExcludesRejectionsFromTheExcess() throws {
        let draft=try draftReceipt(),check=try toleranceData(),purchase=try order([line()])
        XCTAssertTrue(check.matches(draft,purchase))
        XCTAssertEqual(check.lines.first?.excess,"1")
        let limit=try toleranceData(["state":"WITHIN_LIMIT"],group:["previous":"6","outstanding":"4","excess":"0"])
        XCTAssertTrue(try limit.matches(draft,order([line(accepted:"6")])))
        XCTAssertFalse(limit.matches(draft,purchase))
        let exact=try toleranceData(["state":"WITHIN_LIMIT"],group:["previous":"5.999999999999","outstanding":"4.000000000001",
            "remaining":"0.000000000001","excess":"0"])
        XCTAssertTrue(try exact.matches(draft,order([line(accepted:"5.999999999999")])))
    }

    func testPurchaseToleranceRejectsNewOrderVersionsSwitchedBranchesAndFinalReceipts() throws {
        let draft=try draftReceipt(),check=try toleranceData(),purchase=try order([line()])
        XCTAssertFalse(try check.matches(draft,order([line()],version:3)))
        XCTAssertFalse(try check.matches(draft,order([line(unit:"BOX")])))
        XCTAssertFalse(try check.matches(draft,order([line()],status:"CLOSED")))
        XCTAssertFalse(try check.matches(draftReceipt(branch:"other"),purchase))
        XCTAssertFalse(try check.matches(draftReceipt(supplier:"other"),purchase))
        XCTAssertFalse(try check.matches(draftReceipt(version:2),purchase))
        XCTAssertFalse(try check.matches(draftReceipt(status:"CONFIRMED"),purchase))
        let closed=try toleranceData(["state":"ORDER_NOT_OPEN"])
        XCTAssertTrue(try closed.matches(draft,order([line()],status:"CLOSED")))
    }

    func testPurchaseToleranceRejectsFabricatedAllowancesTotalsUnitsAndDuplicateGroups() throws {
        let draft=try draftReceipt()
        for change: Row in [["receipt":"other"],["order":"other"],["allowedExcess":"1"],["state":"WITHIN_LIMIT"],
            ["lines":[]],["orderVersion":0],["receiptVersion":2]] {
            XCTAssertFalse(try toleranceData(change).matches(draft))
        }
        for change: Row in [["ordered":"10.0"],["previous":"0"],["outstanding":"4"],["accepted":"3"],
            ["delivered":"2"],["rejected":"3"],["excess":"2"],["remaining":"1"],["unit":"KG"],["orderLine":"line_b"]] {
            XCTAssertFalse(try toleranceData(group:change).matches(draft))
        }
        let check=try toleranceData(),row=try XCTUnwrap(check.lines.first)
        let duplicate=ReceiptOrderTolerance(receipt:check.receipt,order:check.order,allowedExcess:"0",receiptVersion:1,
            orderVersion:2,state:.excess,lines:[row,row])
        XCTAssertFalse(duplicate.matches(draft))
        let repeated=try receipt("receipt_a",[received("line_a",delivered:"4",accepted:"3",rejected:"1"),
            received("line_a",delivered:"2",accepted:"1",rejected:"1",id:"r_second")],status:"DRAFT")
        XCTAssertFalse(check.matches(repeated))
        XCTAssertTrue(try toleranceData(["state":"REVIEW","lines":[]]).matches(draft))
    }

    func testPurchaseToleranceDecoderBindsTheOptionalReportToItsOwnDraft() throws {
        var body: Row=["id":"receipt_a","branchId":"branch","supplierId":"supplier","purchaseOrderId":"po_one",
            "receiptNumber":"REC-1","status":"DRAFT","warehouseId":"warehouse","receivedAt":"2026-01-01T00:00:00Z",
            "lines":[received("line_a")],"attachmentIds":[],"inventoryMovementIds":[],"createdBy":"reader","updatedBy":"reader",
            "version":1,"createdAt":"2026-01-01T00:00:00Z","updatedAt":"2026-01-01T00:00:00Z"]
        func read() throws -> AdminPurchaseReceipt {
            try JSONDecoder().decode(AdminPurchaseReceiptDTO.self,from:JSONSerialization.data(withJSONObject:body)).toDomain()
        }
        XCTAssertNil(try read().orderTolerance)
        body["orderTolerance"]=["order":"po_one","orderVersion":2,"receipt":"receipt_a","receiptVersion":1,
           "state":"EXCESS","allowedExcess":"0","lines":[["orderLine":"line_a","unit":"EA",
           "ordered":"10","previous":"7","delivered":"5","accepted":"4","rejected":"1","outstanding":"3","remaining":"0","excess":"1"] as Row]] as Row
        XCTAssertEqual(try read().orderTolerance?.state,.excess)
        body["version"]=2
        XCTAssertThrowsError(try read())
    }
}
