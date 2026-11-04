//
//  AdminCatalogViewModelTests.swift
//  Nexo Admin
//
//  Created by José Ruiz on 21/5/26.
//

import XCTest
@testable import Nexo_Admin

@MainActor
class AdminCatalogViewModelTests: XCTestCase {
    func testLoadGetsLocalItemsAndRequests() async {
        let repository = AdminCatalogTestRepository()
        let viewModel = AdminCatalogViewModel(repository: repository)

        await viewModel.load()

        XCTAssertEqual(viewModel.localItems.count, 2)
        XCTAssertEqual(viewModel.requests.count, 1)
        XCTAssertNil(viewModel.errorMessage)
    }

    func testUpdateItemRequiresReason() async {
        let repository = AdminCatalogTestRepository()
        let viewModel = AdminCatalogViewModel(repository: repository)
        await viewModel.load()

        let ok = await viewModel.updateItem(
            SaveAdminCatalogLocalItemInput(
                id: "ocat_cuy_entero",
                localName: "Cuy completo",
                localPrice: nil,
                taxProfileCode: nil,
                identifiers: nil,
                status: nil,
                reason: ""
            )
        )

        XCTAssertFalse(ok)
        XCTAssertNotNil(viewModel.errorMessage)
    }

    func testUpdateItemReplacesLocalItem() async {
        let repository = AdminCatalogTestRepository()
        let viewModel = AdminCatalogViewModel(repository: repository)
        await viewModel.load()

        let ok = await viewModel.updateItem(
            SaveAdminCatalogLocalItemInput(
                id: "ocat_cuy_entero",
                localName: "Cuy completo",
                localPrice: AdminCatalogMoney(amount: 25),
                taxProfileCode: "iva_current_full",
                identifiers: nil,
                status: nil,
                reason: "Cambio de precio"
            )
        )

        XCTAssertTrue(ok)
        XCTAssertEqual(viewModel.localItems.first(where: { $0.id == "ocat_cuy_entero" })?.localName, "Cuy completo")
        XCTAssertEqual(viewModel.successMessage, "Ítem de catálogo actualizado.")
    }

    func testSearchMasterLoadsTemplates() async {
        let repository = AdminCatalogTestRepository()
        let viewModel = AdminCatalogViewModel(repository: repository)

        await viewModel.searchMaster()

        XCTAssertEqual(viewModel.masterTemplates.count, 2)
    }

    func testCopyTemplateAddsLocalItem() async {
        let repository = AdminCatalogTestRepository(localItems: [])
        let viewModel = AdminCatalogViewModel(repository: repository)

        let ok = await viewModel.copyTemplate(
            CopyAdminCatalogTemplateInput(
                templateId: "tpl_cuy_entero",
                branchId: "br_main",
                activityId: "act_restaurant",
                localPrice: AdminCatalogMoney(amount: 24),
                taxProfileCode: "iva_current_full",
                reason: "Preparar menú"
            )
        )

        XCTAssertTrue(ok)
        XCTAssertEqual(viewModel.localItems.count, 1)
        XCTAssertEqual(viewModel.localItems.first?.templateId, "tpl_cuy_entero")
    }

    func testCreateRequestAddsRequest() async {
        let repository = AdminCatalogTestRepository(requests: [])
        let viewModel = AdminCatalogViewModel(repository: repository)

        let ok = await viewModel.createRequest(
            CreateAdminCatalogRequestInput(
                requestedName: "Extreme slide",
                requestedType: "SERVICE",
                description: "Nueva experiencia",
                suggestedCategoryId: nil,
                suggestedTaxProfileCode: "iva_current_full",
                identifiers: []
            )
        )

        XCTAssertTrue(ok)
        XCTAssertEqual(viewModel.requests.count, 1)
        XCTAssertEqual(viewModel.requests.first?.requestedName, "Extreme slide")
    }

    func testStatusTransitionsUpdateItem() async {
        let repository = AdminCatalogTestRepository()
        let viewModel = AdminCatalogViewModel(repository: repository)
        await viewModel.load()
        let item = viewModel.localItems.first!

        let ok = await viewModel.deactivateItem(item, reason: "Pausar temporalmente")

        XCTAssertTrue(ok)
        XCTAssertEqual(viewModel.localItems.first?.status, "PAUSED")
    }

    func testDiagnosticsDetectsReadyCatalogWithKnownSources() async {
        let repository = AdminCatalogTestRepository()
        let viewModel = AdminCatalogViewModel(repository: repository)

        await viewModel.load()

        XCTAssertEqual(viewModel.diagnostics.totalItems, 2)
        XCTAssertEqual(viewModel.diagnostics.activeItems, 1)
        XCTAssertEqual(viewModel.diagnostics.seedItems, 1)
        XCTAssertEqual(viewModel.diagnostics.adoptedItems, 1)
        XCTAssertEqual(viewModel.diagnostics.missingPriceItems, 0)
        XCTAssertEqual(viewModel.diagnostics.missingTaxProfileItems, 0)
        XCTAssertEqual(viewModel.diagnostics.status, .review)
    }

    func testDiagnosticsBlocksCatalogWithoutPriceOrTaxProfile() async {
        let brokenItem = AdminCatalogLocalItem(
            id: "ocat_broken",
            organizationId: "org_altos",
            branchId: "br_main",
            activityId: "act_restaurant",
            templateId: nil,
            globalCatalogId: nil,
            sourceType: "MANUAL",
            localName: "Producto incompleto",
            searchableText: "producto incompleto",
            type: "PRODUCT",
            status: "ACTIVE",
            localPrice: .zero,
            taxProfileId: "",
            publicDiscoveryStatus: "PRIVATE",
            productFamilyId: nil,
            variantAttributes: [:],
            identifiers: [],
            attributes: [:],
            media: []
        )
        let repository = AdminCatalogTestRepository(localItems: [brokenItem], requests: [])
        let viewModel = AdminCatalogViewModel(repository: repository)

        await viewModel.load()

        XCTAssertEqual(viewModel.diagnostics.status, .incomplete)
        XCTAssertEqual(viewModel.diagnostics.missingPriceItems, 1)
        XCTAssertEqual(viewModel.diagnostics.missingTaxProfileItems, 1)
        XCTAssertFalse(viewModel.diagnostics.blockers.isEmpty)
    }

}

import XCTest
@testable import Nexo_Admin

private func catalogSample(count: Int=1,more: Bool=false,start: Int=1,history: Bool=false) throws -> Data {
    let rows: [[String:Any]]=(start..<(start+count)).map { n in
        ["id":String(format:"item_%03d",n),"name":"Producto \(n)","localName":"Producto \(n)","sku":NSNull(),
         "type":"PRODUCT","status":"ACTIVE","sourceType":"MANUAL","version":1,
         "priceAmount":"123456789012345678.123456","currency":"USD","branchId":NSNull(),"branchName":NSNull(),
         "activityId":"activity","activityName":"Actividad","unitCode":NSNull(),"templateReference":NSNull(),"globalCatalogId":NSNull(),
         "visibility":"PRIVATE","validFrom":"2026-01-01","validUntil":NSNull(),"effectiveNow":true,"updatedAt":"2026-11-04T00:00:00.123456Z"]
    }
    let prices:[[String:Any]]=history ? [["id":"price_1","oldAmount":"1.000001","newAmount":"2.000001","currency":"USD","reason":"Revisión","changedAt":"2026-11-04T00:00:00.123456Z"]] : []
    return try JSONSerialization.data(withJSONObject:["schemaVersion":1,"organizationId":"org","actorMembershipId":"member","readOnly":true,"canMutate":false,"canViewPriceHistory":true,"items":rows,"hasMore":more,"nextCursor":more ? (rows.last?["id"] ?? NSNull()) : NSNull(),"priceHistory":prices,"priceHistoryTruncated":false])
}
@MainActor private final class CatalogTestRepository: AdminCatalogControlRepository {
    var current="org|user|session"
    var data=try! catalogSample()
    var failure: AdminCatalogControlError?
    var delayed=false
    var pending:[CheckedContinuation<AdminCatalogControlPage,Error>]=[]
    func context(organizationId: String) throws -> String { current }
    func read(organizationId: String,item: String?,query: String,after: String?) async throws -> AdminCatalogControlPage {
        if let failure { throw failure }
        if delayed { return try await withCheckedThrowingContinuation { pending.append($0) } }
        return try JSONDecoder().decode(AdminCatalogControlPage.self,from:data)
    }
}
@MainActor final class AdminCatalogControlTests: XCTestCase {
    private func page(_ data: Data) throws -> AdminCatalogControlPage { try JSONDecoder().decode(AdminCatalogControlPage.self,from:data) }
    private func changed(_ key: String,_ value: Any) throws -> AdminCatalogControlPage {
        var object=try XCTUnwrap(JSONSerialization.jsonObject(with:catalogSample()) as? [String:Any]);object[key]=value
        return try page(JSONSerialization.data(withJSONObject:object))
    }
    func testExactMoneyAndCanonicalIdentitySurviveDecoding() throws {
        let p=try page(catalogSample());try p.validate(organization:"org")
        XCTAssertEqual(p.items[0].priceAmount,"123456789012345678.123456");XCTAssertEqual(p.items[0].id,"item_001")
    }
    func testSchemaAndMutationFlagsFailClosed() throws {
        for (key,value) in [("schemaVersion",2 as Any),("readOnly",false),("canMutate",true)] { XCTAssertThrowsError(try changed(key,value).validate(organization:"org")) }
    }
    func testForeignOrganizationAndWrongDetailRejected() throws {
        XCTAssertThrowsError(try page(catalogSample()).validate(organization:"other"))
        XCTAssertThrowsError(try page(catalogSample()).validate(organization:"org",item:"item_other"))
    }
    func testPaginationRequiresFullPageAndLastCursor() throws {
        try page(catalogSample(count:25,more:true)).validate(organization:"org")
        XCTAssertThrowsError(try page(catalogSample(count:24,more:true)).validate(organization:"org"))
        XCTAssertThrowsError(try page(catalogSample(count:26)).validate(organization:"org"))
        XCTAssertThrowsError(try changed("nextCursor","item_999").validate(organization:"org"))
    }
    func testDuplicateAndUnorderedItemsRejected() throws {
        var object=try XCTUnwrap(JSONSerialization.jsonObject(with:catalogSample(count:2)) as? [String:Any])
        let rows=try XCTUnwrap(object["items"] as? [[String:Any]])
        object["items"]=[rows[0],rows[0]];XCTAssertThrowsError(try page(JSONSerialization.data(withJSONObject:object)).validate(organization:"org"))
        object["items"]=rows.reversed().map { $0 };XCTAssertThrowsError(try page(JSONSerialization.data(withJSONObject:object)).validate(organization:"org"))
    }
    func testCursorCannotRepeatEarlierItems() throws {
        XCTAssertThrowsError(try page(catalogSample()).validate(organization:"org",after:"item_001"))
        XCTAssertThrowsError(try page(catalogSample()).validate(organization:"org",after:"item_099"))
    }
    func testHistoryRequiresDetailAndIndependentPermission() throws {
        let data=try catalogSample(history:true);try page(data).validate(organization:"org",item:"item_001")
        XCTAssertThrowsError(try page(data).validate(organization:"org"))
        var object=try XCTUnwrap(JSONSerialization.jsonObject(with:data) as? [String:Any]);object["canViewPriceHistory"]=false
        XCTAssertThrowsError(try page(JSONSerialization.data(withJSONObject:object)).validate(organization:"org",item:"item_001"))
    }
    func testInvalidDecimalsAndDatesRejected() throws {
        for value in ["-1","NaN","1e10","0.1234567","1,25"] { XCTAssertNil(AdminCatalogControlWire.money(value)) }
        XCTAssertFalse(AdminCatalogControlWire.day("2026-02-30"));XCTAssertFalse(AdminCatalogControlWire.day("2026-2-1"))
        XCTAssertNil(AdminCatalogControlWire.timestamp("not a date"))
    }
    func testTruncatedHistoryMustContainTwentyRows() throws {
        XCTAssertThrowsError(try changed("priceHistoryTruncated",true).validate(organization:"org",item:"item_001"))
    }
    func testModelClearsDataWhenReadIsDenied() async {
        let r=CatalogTestRepository();let m=AdminCatalogControlViewModel(repository:r)
        await m.load(organization:"org");XCTAssertTrue(m.verified)
        r.failure = .rejected(403);await m.load(organization:"org")
        XCTAssertTrue(m.items.isEmpty);XCTAssertNil(m.page);XCTAssertFalse(m.verified);XCTAssertNotNil(m.message)
    }
    func testModelAppendsVerifiedPages() async throws {
        let r=CatalogTestRepository();r.data=try catalogSample(count:25,more:true);let m=AdminCatalogControlViewModel(repository:r)
        await m.load(organization:"org");r.data=try catalogSample(start:26)
        await m.load(organization:"org",more:true);XCTAssertEqual(m.items.count,26);XCTAssertNil(m.nextCursor)
    }
    func testPaginationRejectsSessionSwitch() async throws {
        let r=CatalogTestRepository();r.data=try catalogSample(count:25,more:true);let m=AdminCatalogControlViewModel(repository:r)
        await m.load(organization:"org");r.current="org|other|session"
        await m.load(organization:"org",more:true);XCTAssertTrue(m.items.isEmpty);XCTAssertFalse(m.verified)
    }
    func testPaginationRejectsChangedSearch() async throws {
        let r=CatalogTestRepository();r.data=try catalogSample(count:25,more:true);let m=AdminCatalogControlViewModel(repository:r)
        await m.load(organization:"org",query:"original")
        await m.load(organization:"org",query:"changed",more:true);XCTAssertTrue(m.items.isEmpty);XCTAssertFalse(m.verified)
    }
    func testInvalidationDiscardsLateResponses() async throws {
        let r=CatalogTestRepository();r.delayed=true;let m=AdminCatalogControlViewModel(repository:r)
        let task=Task { await m.load(organization:"org") }
        for _ in 0..<100 where r.pending.isEmpty { await Task.yield() }
        XCTAssertEqual(r.pending.count,1)
        if r.pending.isEmpty { r.delayed=false;task.cancel() }
        m.invalidate()
        if !r.pending.isEmpty { r.pending.removeFirst().resume(returning:try page(catalogSample())) }
        await task.value;XCTAssertTrue(m.items.isEmpty);XCTAssertFalse(m.verified)
    }
    func testContextSwitchDuringResponseDiscardsData() async throws {
        let r=CatalogTestRepository();r.delayed=true;let m=AdminCatalogControlViewModel(repository:r)
        let task=Task { await m.load(organization:"org") }
        for _ in 0..<100 where r.pending.isEmpty { await Task.yield() }
        XCTAssertEqual(r.pending.count,1)
        if r.pending.isEmpty { r.delayed=false;task.cancel() }
        r.current="other|user|session"
        if !r.pending.isEmpty { r.pending.removeFirst().resume(returning:try page(catalogSample())) }
        await task.value;XCTAssertTrue(m.items.isEmpty);XCTAssertFalse(m.verified)
    }
}
