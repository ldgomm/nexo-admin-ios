//
//  AdminSupplierDocumentMapperTests.swift
//  Nexo AdminTests
//
//  Created by José Ruiz on 29/7/26.
//
//  27R.N — Supplier document money, tax, source and audit mapping.
//

import Foundation
import XCTest
@testable import Nexo_Admin

class AdminSupplierDocumentMapperTests: XCTestCase {
    func testDocumentMapsBackendAmountsTaxesLinksAndEvidenceWithoutRecalculation() throws {
        let document = try makeDTO().toDomain()

        XCTAssertEqual(document.documentType, .supplierInvoice)
        XCTAssertEqual(document.status, .confirmed)
        XCTAssertEqual(document.documentNumber, "FAC-001-001-000000123")
        XCTAssertEqual(document.total.amount, Decimal(string: "112.00"))
        XCTAssertEqual(document.payableAmount.amount, Decimal(string: "80.00"))
        XCTAssertEqual(document.sourcePayment?.amount.amount, Decimal(string: "32.00"))
        XCTAssertEqual(document.lines.first?.quantity.value, Decimal(10))
        XCTAssertEqual(document.lines.first?.taxes.first?.rate, Decimal(string: "0.12"))
        XCTAssertEqual(document.purchaseOrderIds, ["po_1"])
        XCTAssertEqual(document.purchaseReceiptIds, ["pr_1"])
        XCTAssertEqual(document.accountingStatus, .futureReview)
    }

    func testMoneyCurrencyMismatchIsRejected() {
        XCTAssertThrowsError(try makeDTO(lineCurrency: "EUR").toDomain())
    }

    func testUnsupportedWireEnumsAreRejected() {
        XCTAssertThrowsError(try makeDTO(documentType: "CREDIT_NOTE").toDomain())
        XCTAssertThrowsError(try makeDTO(status: "POSTED").toDomain())
        XCTAssertThrowsError(try makeDTO(accountingStatus: "APPROVED").toDomain())
    }

    func testNonPositiveQuantityIsRejected() {
        XCTAssertThrowsError(try makeDTO(quantity: "0").toDomain())
    }

    private func makeDTO(
        documentType: String = "SUPPLIER_INVOICE",
        status: String = "CONFIRMED",
        accountingStatus: String = "FUTURE_REVIEW",
        lineCurrency: String = "USD",
        quantity: String = "10",
        orderReferences: [String] = ["po_1"]
    ) -> AdminSupplierDocumentDTO {
        let money: (String, String) -> AdminProcurementMoneyDTO = {
            AdminProcurementMoneyDTO(amount: $0, currency: $1)
        }
        let usd: (String) -> AdminProcurementMoneyDTO = { money($0, "USD") }
        let line = AdminSupplierDocumentLineDTO(
            id: "sdl_1",
            kind: "STOCK_ITEM",
            catalogItemId: "item_1",
            catalogItemSnapshot: AdminPurchaseItemSnapshotDTO(
                catalogItemId: "item_1",
                localName: "Café de prueba",
                sku: "CAF-001",
                unitCode: "UNIT",
                taxProfileId: "tax_1",
                taxProfileVersion: 2
            ),
            purchaseOrderLineId: "pol_1",
            purchaseReceiptLineId: "prl_1",
            descriptionSnapshot: "Café de prueba",
            quantity: AdminPurchaseQuantityDTO(value: quantity, unitCode: "UNIT", allowsDecimal: false),
            unitCost: money("10.00", lineCurrency),
            discountAmount: usd("0.00"),
            priceTaxMode: "TAX_EXCLUSIVE",
            taxProfileId: "tax_1",
            taxProfileVersion: 2,
            taxes: [
                AdminPurchaseTaxDTO(
                    taxCode: "IVA",
                    rateCode: "IVA_12",
                    rate: "0.12",
                    taxableBase: usd("100.00"),
                    amount: usd("12.00")
                )
            ],
            grossAmount: usd("100.00"),
            netAmount: usd("100.00"),
            taxAmount: usd("12.00"),
            lineTotal: usd("112.00"),
            expenseCategoryCode: nil,
            notes: nil
        )

        return AdminSupplierDocumentDTO(
            id: "sdoc_1",
            branchId: "br_1",
            supplierId: "sup_1",
            documentType: documentType,
            status: status,
            documentNumber: "FAC-001-001-000000123",
            documentNumberNormalized: "FAC001001000000123",
            accessKey: "access-key-metadata",
            authorizationNumber: "auth-metadata",
            documentDate: "2026-07-23",
            dueDate: "2026-08-22",
            currency: "USD",
            purchaseOrderIds: orderReferences,
            purchaseReceiptIds: ["pr_1"],
            lines: [line],
            subtotal: usd("100.00"),
            discountTotal: usd("0.00"),
            taxTotal: usd("12.00"),
            total: usd("112.00"),
            sourceTotals: AdminSupplierDocumentSourceTotalsDTO(
                total: usd("112.00"),
                taxTotal: usd("12.00")
            ),
            sourcePayment: AdminSupplierDocumentSourcePaymentDTO(
                amount: usd("32.00"),
                method: "BANK_TRANSFER",
                paymentDate: "2026-07-23",
                reference: "TRX-001"
            ),
            payableAmount: usd("80.00"),
            payableId: "pay_1",
            attachmentIds: ["att_1"],
            accountingStatus: accountingStatus,
            notes: "Documento recibido",
            createdAt: "2026-07-23T14:00:00Z",
            createdBy: "usr_create",
            updatedAt: "2026-07-23T15:00:00Z",
            updatedBy: "usr_confirm",
            confirmedAt: "2026-07-23T15:00:00Z",
            confirmedBy: "usr_confirm",
            cancelledAt: nil,
            cancelledBy: nil,
            cancellationReason: nil,
            version: 3
        )
    }
}

extension AdminSupplierDocumentMapperTests {
    func testOrderTermsAreAnOptionalComparisonAndPreserveTheInvoiceDateAndDebt() throws {
        var dto=makeDTO()
        XCTAssertNil(try dto.toDomain().orderTerms)
        for terms in [
            SupplierInvoiceTerms(order:"po_1",mode:"NET_DAYS",version:2,days:30,suggestedDate:"2026-08-22"),
            SupplierInvoiceTerms(order:"po_1",mode:"IMMEDIATE",version:2,days:0,suggestedDate:"2026-07-23"),
            SupplierInvoiceTerms(order:"po_1",mode:"CUSTOM",version:2,days:nil,suggestedDate:nil)
        ] {
            dto.orderTerms=terms
            let result=try dto.toDomain()
            XCTAssertEqual(result.orderTerms,terms)
            XCTAssertEqual(result.dueDate,"2026-08-22")
            XCTAssertEqual(result.payableAmount.amount,80)
        }
    }

    func testRejectsInconsistentOrderAndCalendarReferences() {
        var dto=makeDTO()
        for terms in [
            SupplierInvoiceTerms(order:"po_other",mode:"NET_DAYS",version:2,days:30,suggestedDate:"2026-08-22"),
            SupplierInvoiceTerms(order:"po_1",mode:"NET_DAYS",version:0,days:30,suggestedDate:"2026-08-22"),
            SupplierInvoiceTerms(order:"po_1",mode:"NET_DAYS",version:2,days:365,suggestedDate:"2026-08-22"),
            SupplierInvoiceTerms(order:"po_1",mode:"NET_DAYS",version:2,days:366,suggestedDate:"2027-07-24"),
            SupplierInvoiceTerms(order:"po_1",mode:"IMMEDIATE",version:2,days:1,suggestedDate:"2026-07-24"),
            SupplierInvoiceTerms(order:"po_1",mode:"CUSTOM",version:2,days:0,suggestedDate:nil),
            SupplierInvoiceTerms(order:"po_1",mode:"UNKNOWN",version:2,days:nil,suggestedDate:nil)
        ] {
            dto.orderTerms=terms
            XCTAssertThrowsError(try dto.toDomain())
        }
        for invalid in ["2025-02-29","2026-09-31","2026-02-01\n","2026-2-1",""] {
            XCTAssertNil(SupplierInvoiceTerms.date(invalid))
        }
        XCTAssertNotNil(SupplierInvoiceTerms.date("2028-02-29"))
    }

    func testPagesRespectFiltersAndRequireUniqueIdentitiesAndAnAdvancingCursor() {
        let dto=makeDTO()
        func request(_ branch:String="br_1",_ due:String="2026-08-22",_ query:String="fac-001") -> AdminSupplierDocumentListRequestDTO {
            .init(branchId:branch,supplierId:"sup_1",documentType:"SUPPLIER_INVOICE",status:"CONFIRMED",
                documentDateFrom:"2026-07-23",documentDateTo:"2026-07-23",dueDateFrom:due,dueDateTo:"2026-08-30",
                query:query,limit:1,cursor:"first")
        }
        let page=AdminSupplierDocumentListResponseDTO(supplierDocuments:[dto],nextCursor:"second",hasMore:true)
        XCTAssertTrue(page.matches(request()))
        XCTAssertFalse(page.matches(request("br_2")))
        XCTAssertFalse(page.matches(request("br_1","2026-08-23")))
        XCTAssertFalse(page.matches(request("br_1","2026-08-20","not-a-match")))
        for cursor in [nil,"","first"] as [String?] {
            XCTAssertFalse(AdminSupplierDocumentListResponseDTO(supplierDocuments:[dto],nextCursor:cursor,hasMore:true).matches(request()))
        }
        XCTAssertFalse(AdminSupplierDocumentListResponseDTO(supplierDocuments:[dto,dto],nextCursor:nil,hasMore:false).matches(request()))
    }

    @MainActor func testLosingReadAccessClearsTheInvoiceListAndAnyPendingPage() async {
        let repository=AdminProcurementTestRepository()
        repository.supplierDocumentPageResults=[.success(.init(supplierDocuments:[.fixture(id:"sdoc_1")],nextCursor:"more",hasMore:true))]
        repository.supplierDocumentDetailResult = .failure(AppError.forbidden)
        let model=AdminSupplierDocumentViewModel(repository:repository,permissions:["business.full_access"])
        await model.refresh()
        XCTAssertEqual(model.supplierDocuments.count,1)
        XCTAssertTrue(model.hasMore)
        await model.refreshDetail(id:"sdoc_1")
        XCTAssertTrue(model.supplierDocuments.isEmpty)
        XCTAssertFalse(model.hasMore)
        XCTAssertNotNil(model.detailErrorMessage)
        await model.loadNextPage()
        XCTAssertEqual(repository.supplierDocumentListQueries.count,1)
    }
}

extension AdminSupplierDocumentMapperTests {
    func testOriginalSupplierTermsRemainSeparateFromTheAgreedDateAndPayment() throws {
        var row=makeDTO(orderReferences:[])
        XCTAssertNil(try row.toDomain().invoiceTerms)
        for value in [
            SupplierDocumentTerms(document:"sdoc_1",supplier:"sup_1",source:.supplier,order:nil,
                version:1,mode:"NET_DAYS",days:10,suggestedDate:"2026-08-02"),
            SupplierDocumentTerms(document:"sdoc_1",supplier:"sup_1",source:.supplier,order:nil,
                version:3,mode:"CUSTOM",days:nil,suggestedDate:nil)
        ] {
            row.invoiceTerms=value
            let document=try row.toDomain()
            XCTAssertEqual(document.invoiceTerms,value)
            XCTAssertEqual(document.dueDate,"2026-08-22")
            XCTAssertEqual(document.payableAmount.amount,80)
        }
    }

    func testOrderVersionMayAdvanceWithoutRewritingCapturedTerms() throws {
        var row=makeDTO()
        row.orderTerms = .init(order:"po_1",mode:"NET_DAYS",version:6,days:30,suggestedDate:"2026-08-22")
        row.invoiceTerms = .init(document:"sdoc_1",supplier:"sup_1",source:.purchaseOrder,
            order:"po_1",version:2,mode:"IMMEDIATE",days:0,suggestedDate:"2026-07-23")
        let document=try row.toDomain()
        XCTAssertEqual(document.invoiceTerms?.version,2)
        XCTAssertEqual(document.invoiceTerms?.days,0)
        XCTAssertEqual(document.orderTerms?.days,30)
        XCTAssertEqual(document.dueDate,"2026-08-22")
        row.orderTerms=nil
        XCTAssertThrowsError(try row.toDomain())
    }

    func testOriginalTermsRejectWrongDocumentSupplierOrderVersionAndDate() throws {
        var row=makeDTO()
        row.orderTerms = .init(order:"po_1",mode:"NET_DAYS",version:2,days:30,suggestedDate:"2026-08-22")
        func value(_ doc:String="sdoc_1",_ supplier:String="sup_1",_ order:String="po_1",_ version:Int64=2,
                   _ days:Int=30,_ date:String="2026-08-22") -> SupplierDocumentTerms {
            .init(document:doc,supplier:supplier,source:.purchaseOrder,order:order,version:version,
                mode:"NET_DAYS",days:days,suggestedDate:date)
        }
        row.invoiceTerms=value()
        XCTAssertEqual(try row.toDomain().invoiceTerms,value())
        for invalid in [value("sdoc_2"),value("sdoc_1","sup_other"),value("sdoc_1","sup_1","po_2"),
            value("sdoc_1","sup_1","po_1",3),value("sdoc_1","sup_1","po_1",0),
            value("sdoc_1","sup_1","po_1",2,29,"2026-08-21"),value("sdoc_1","sup_1","po_1",1,31),
            SupplierDocumentTerms(document:"sdoc_1",supplier:"sup_1",source:.supplier,order:nil,
                version:1,mode:"IMMEDIATE",days:0,suggestedDate:"2026-07-23")] {
            row.invoiceTerms=invalid
            XCTAssertThrowsError(try row.toDomain())
        }
    }
}
