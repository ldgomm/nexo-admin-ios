import Foundation
import XCTest
@testable import Nexo_Admin

final class AdminReceiptTraceTests: XCTestCase {
    func testReceiptTraceReadsStandaloneSnapshotWithExactFractionalQuantities() throws {
        let data = Data(#"""
        {"id":"prl_1","kind":"STOCK_ITEM","catalogItemId":"item_1",
         "itemSnapshot":{"catalogItemId":"item_1","localName":"Stored name","unitCode":"KG"},
         "receivedQuantity":{"value":"1.000000000001","unitCode":"KG","allowsDecimal":true},
         "acceptedQuantity":"1","rejectedQuantity":"0.000000000001","unitCode":"KG","warehouseId":"wh_1","trackedUnits":[]}
        """#.utf8)
        let row = try JSONDecoder().decode(AdminPurchaseReceiptLineDTO.self,from:data).toDomain()
        XCTAssertNil(row.itemSnapshot?.taxProfileVersion)
        XCTAssertEqual(row.itemSnapshot?.localName,"Stored name")
        XCTAssertEqual(row.receivedQuantity.formatted,"1.000000000001")
        XCTAssertEqual(NSDecimalNumber(decimal:row.rejectedQuantity).stringValue,"0.000000000001")
        let broken = String(decoding:data,as:UTF8.self).replacingOccurrences(of:#""acceptedQuantity":"1""#,with:#""acceptedQuantity":"1x""#)
        XCTAssertThrowsError(try JSONDecoder().decode(AdminPurchaseReceiptLineDTO.self,from:Data(broken.utf8)).toDomain())
    }

    func testReceiptTraceCrossChecksEveryMovementAgainstItsReceiptLine() {
        let receipt = AdminPurchaseReceipt.fixture()
        let matching = AdminPurchaseReceiptInventoryEffects.fixture()
        XCTAssertTrue(matching.corresponds(to:receipt))
        XCTAssertFalse(AdminPurchaseReceiptInventoryEffects.fixture(quantityStatus:.noEffectExpected).corresponds(to:receipt))
        XCTAssertFalse(matching.corresponds(to:.fixture(id:"prcpt_other")))
        XCTAssertFalse(AdminPurchaseReceiptInventoryEffects.fixture(receiptId:"prcpt_other").corresponds(to:receipt))
    }

    @MainActor func testReceiptTraceNormalisesLocalDateFiltersWithoutLosingFractionalSeconds() async {
        let repository=AdminProcurementTestRepository()
        let model=AdminPurchaseReceiptViewModel(repository:repository,permissions:["business.full_access"])
        model.receivedFrom="2026-11-30T20:52:10.0582-05:00"
        model.receivedTo="2026-12-01T01:52:10.058200001Z"
        await model.refresh()
        XCTAssertEqual(repository.purchaseReceiptListQueries.last?.receivedFrom,"2026-12-01T01:52:10.0582Z")
        XCTAssertEqual(repository.purchaseReceiptListQueries.last?.receivedTo,model.receivedTo)
        model.receivedFrom="2026-12-01T01:52:10.058200002+00:00"
        await model.refresh()
        XCTAssertEqual(repository.purchaseReceiptListQueries.count,1)
        XCTAssertNil(AdminReceiptFilterInstant("2026-02-31T00:00:00Z"))
    }

    func testReceiptTraceAllowsFullAccessAndKeepsIndividualGrantsSeparate() {
        let full:Set<String> = ["business.full_access"]
        XCTAssertTrue(AdminPurchaseReceiptAccess.canView(full))
        XCTAssertTrue(AdminPurchaseReceiptAccess.canViewInventoryEffects(full))
        XCTAssertTrue(AdminPurchaseReceiptAccess.canViewCosts(full))
        XCTAssertTrue(AdminPurchaseReceiptAccess.canViewAudit(full))
        XCTAssertFalse(AdminPurchaseReceiptAccess.canViewInventoryEffects(["purchase_receipts.view"]))
        XCTAssertFalse(AdminPurchaseReceiptAccess.canViewInventoryEffects(["inventory.view"]))
        XCTAssertFalse(AdminPurchaseReceiptAccess.canViewCosts(["inventory.view","purchase_receipts.view"]))
    }

    @MainActor func testReceiptTraceLosesCachedDetailAndMovementsAfterDenial() async {
        let repository=AdminProcurementTestRepository()
        let model=AdminPurchaseReceiptViewModel(repository:repository,permissions:["business.full_access"])
        await model.refreshDetail(id:"pr_1")
        XCTAssertNotNil(model.inventoryEffects(receiptId:"pr_1"))
        repository.purchaseReceiptDetailResult = .failure(AppError.forbidden)
        await model.refreshDetail(id:"pr_1")
        XCTAssertNil(model.receipt(id:"pr_1")); XCTAssertNil(model.inventoryEffects(receiptId:"pr_1"))
        XCTAssertNil(model.linkedPurchaseOrder(receiptId:"pr_1")); XCTAssertNotNil(model.detailErrorMessage)
    }

    @MainActor func testReceiptTraceDrillThroughCarriesTheOrderBranch() async {
        let repository=AdminProcurementTestRepository()
        let orders=AdminPurchaseOrderViewModel(repository:repository,permissions:["business.full_access"])
        await orders.refresh()
        guard let first=orders.purchaseOrders.first else { return XCTFail("Missing order") }
        let receipts=orders.makeReceiptViewModel(for:first.id)
        await receipts.refresh()
        XCTAssertEqual(repository.purchaseReceiptListQueries.last?.branchId,first.branchId)
        XCTAssertEqual(repository.purchaseReceiptListQueries.last?.purchaseOrderId,first.id)
    }
}
