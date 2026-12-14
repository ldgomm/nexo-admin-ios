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
    private func discoverySample(_ states: [String], start: Int = 1, more: Bool = false,
                                 membership: String = "member") throws -> Data {
        let data = try catalogSample(count: states.count, more: more, start: start)
        var body = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var items = try XCTUnwrap(body["items"] as? [[String: Any]])
        for i in items.indices { items[i]["visibility"] = states[i] }
        body["items"] = items
        body["actorMembershipId"] = membership
        return try JSONSerialization.data(withJSONObject: body)
    }

    func testDiscoveryQueueSelectsOnlyPendingReviewAmongAllSixStates() async throws {
        let repository = CatalogTestRepository()
        let states = ["PUBLIC", "ARCHIVED", "PRIVATE", "SUSPENDED_BY_PLATFORM",
                      "PUBLIC_PENDING_REVIEW", "HIDDEN_TEMPORARILY", "PUBLIC_PENDING_REVIEW"]
        repository.data = try discoverySample(states)
        let model = AdminCatalogControlViewModel(repository: repository)
        await model.load(organization: "org")
        XCTAssertTrue(model.verified)
        let review = AdminCatalogDiscoveryReview(items: model.items, hasMore: model.nextCursor != nil)
        XCTAssertEqual(review.pending.map(\.id), ["item_005", "item_007"])
        XCTAssertNil(review.emptyMessage)
        XCTAssertFalse(review.hasMore)
        XCTAssertEqual(Set(AdminCatalogDiscoveryStatus.allCases.map(\.rawValue)), Set(states))
        XCTAssertEqual(Set(AdminCatalogDiscoveryStatus.allCases.map(\.title)).count, 6)
    }

    func testDiscoveryPrivatePageCanBeFollowedByPendingEntry() async throws {
        let repository = CatalogTestRepository()
        repository.data = try discoverySample(Array(repeating: "PRIVATE", count: 25), more: true)
        let model = AdminCatalogControlViewModel(repository: repository)
        await model.load(organization: "org")
        XCTAssertEqual(model.nextCursor, "item_025")
        let first = AdminCatalogDiscoveryReview(items: model.items, hasMore: model.nextCursor != nil)
        XCTAssertTrue(first.pending.isEmpty)
        XCTAssertTrue(first.hasMore)
        XCTAssertNotEqual(first.emptyMessage, AdminCatalogDiscoveryReview(items: [], hasMore: false).emptyMessage)

        repository.data = try discoverySample(["PUBLIC_PENDING_REVIEW"], start: 26)
        await model.load(organization: "org", more: true)
        XCTAssertTrue(model.verified)
        let last = AdminCatalogDiscoveryReview(items: model.items, hasMore: model.nextCursor != nil)
        XCTAssertEqual(last.pending.map(\.id), ["item_026"])
        XCTAssertFalse(last.hasMore)
    }

    func testDiscoveryRefreshDropsResolvedItemsAndHandlesEmptyCatalogue() async throws {
        let repository = CatalogTestRepository()
        let model = AdminCatalogControlViewModel(repository: repository)
        repository.data = try discoverySample(["PUBLIC_PENDING_REVIEW"])
        await model.load(organization: "org")
        XCTAssertEqual(AdminCatalogDiscoveryReview(items: model.items, hasMore: false).pending.count, 1)
        for states in [["PUBLIC"], []] {
            repository.data = try discoverySample(states)
            await model.load(organization: "org")
            XCTAssertTrue(model.verified)
            let review = AdminCatalogDiscoveryReview(items: model.items, hasMore: model.nextCursor != nil)
            XCTAssertTrue(review.pending.isEmpty)
            XCTAssertFalse(review.hasMore)
            XCTAssertNotNil(review.emptyMessage)
        }
    }

    func testDiscoveryQueueClearsOnMembershipChangeOrPermissionDenial() async throws {
        let repository = CatalogTestRepository()
        let model = AdminCatalogControlViewModel(repository: repository)
        repository.data = try discoverySample(Array(repeating: "PUBLIC_PENDING_REVIEW", count: 25), more: true)
        await model.load(organization: "org")
        XCTAssertEqual(model.items.count, 25)
        repository.data = try discoverySample(["PUBLIC_PENDING_REVIEW"], start: 26, membership: "other")
        await model.load(organization: "org", more: true)
        XCTAssertFalse(model.verified)
        XCTAssertTrue(model.items.isEmpty)
        XCTAssertNil(model.nextCursor)
        repository.failure = .rejected(403)
        await model.load(organization: "org")
        XCTAssertFalse(model.verified)
        XCTAssertTrue(model.items.isEmpty)
        XCTAssertNotNil(model.message)
    }

    func testDiscoveryRejectsUnrecognizedVisibilityBeforeDisplayingAQueue() async throws {
        let repository = CatalogTestRepository()
        repository.data = try discoverySample(["PUBLISHED_LOCALLY"])
        let model = AdminCatalogControlViewModel(repository: repository)
        await model.load(organization: "org")
        XCTAssertFalse(model.verified)
        XCTAssertTrue(model.items.isEmpty)
        XCTAssertNotNil(model.message)
    }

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

import Foundation
import XCTest
@testable import Nexo_Admin

private let priceTestKey="00000000-0000-4000-8000-000000000001"
private func priceTestTime(_ seconds:TimeInterval=240)->String {
    let f=ISO8601DateFormatter();f.formatOptions=[.withInternetDateTime,.withFractionalSeconds]
    return f.string(from:Date().addingTimeInterval(seconds)).replacingOccurrences(of:"Z",with:"000Z")
}
private func priceTestItem() throws -> AdminCatalogControlItem {
    var object=try XCTUnwrap(JSONSerialization.jsonObject(with:catalogSample()) as? [String:Any])
    var rows=try XCTUnwrap(object["items"] as? [[String:Any]]);rows[0]["priceAmount"]="0.000000";object["items"]=rows
    return try JSONDecoder().decode(AdminCatalogControlPage.self,from:JSONSerialization.data(withJSONObject:object)).items[0]
}
private func priceTestProposal()->AdminCatalogPriceProposal { .init(expectedVersion:1,newAmount:"7.250000",currency:"USD",reason:"Reviewed price") }
private func priceTestPreview(expiry:String?=nil)->AdminCatalogPricePreview {
    .init(schemaVersion:1,organizationId:"org",previewId:priceTestKey,previewHash:String(repeating:"a",count:64),expiresAt:expiry ?? priceTestTime(),
          candidate:.init(itemId:"item_001",name:"Producto 1",expectedVersion:1,nextVersion:2,oldAmount:"0.000000",newAmount:"7.250000",currency:"USD",reason:"Reviewed price",effectiveMode:"ON_CONFIRMATION",sourceHash:String(repeating:"b",count:64),scopeHash:String(repeating:"c",count:64)),priceApplied:false)
}
private func priceTestReceipt(_ preview:AdminCatalogPricePreview,key:String)->AdminCatalogPriceReceipt {
    .init(schemaVersion:1,organizationId:"org",itemId:preview.candidate.itemId,previewId:preview.previewId,previewHash:preview.previewHash,requestKey:key,
          commandId:priceTestKey,auditId:priceTestKey,priceHistoryId:"price_1",catalogRevision:"price:1:"+String(repeating:"a",count:32),catalogRevisionId:priceTestKey,
          previousVersion:1,version:2,oldAmount:"0.000000",newAmount:"7.250000",currency:"USD",reason:"Reviewed price",effectiveMode:"ON_CONFIRMATION",effectiveAt:priceTestTime(-1),priceApplied:true)
}
@MainActor private final class PriceTestRepository:AdminCatalogPriceRepository {
    var current="org|actor|session";var keys:[String]=[];var previewCalls=0
    var failure:AdminCatalogPriceError?;var delayed=false;var pending:CheckedContinuation<AdminCatalogPricePreview,Error>?
    var value=priceTestPreview()
    func context(organizationId:String) throws -> String { current }
    func preview(organizationId:String,item:AdminCatalogControlItem,proposal:AdminCatalogPriceProposal) async throws -> AdminCatalogPricePreview {
        previewCalls+=1
        if delayed { return try await withCheckedThrowingContinuation { pending=$0 } }
        if let failure { throw failure };return value
    }
    func confirm(organizationId:String,itemId:String,preview:AdminCatalogPricePreview,key:String) async throws -> AdminCatalogPriceReceipt {
        keys.append(key);if let failure { throw failure };return priceTestReceipt(preview,key:key)
    }
}
private final class PriceTestURLProtocol:URLProtocol,@unchecked Sendable {
    @MainActor static var handler:((URLRequest)throws->(Int,Data,[String:String]))?
    override class func canInit(with request:URLRequest)->Bool { true }
    override class func canonicalRequest(for request:URLRequest)->URLRequest { request }
    override func startLoading() {
        Task { @MainActor in
            do {
                let (status,body,headers)=try XCTUnwrap(Self.handler)(request)
                let response=try XCTUnwrap(HTTPURLResponse(url:XCTUnwrap(request.url),statusCode:status,httpVersion:"HTTP/1.1",headerFields:headers))
                client?.urlProtocol(self,didReceive:response,cacheStoragePolicy:.notAllowed);client?.urlProtocol(self,didLoad:body);client?.urlProtocolDidFinishLoading(self)
            } catch { client?.urlProtocol(self,didFailWithError:error) }
        }
    }
    override func stopLoading() {}
}
@MainActor final class AdminCatalogPriceTests:XCTestCase {
    private func altered<T:Codable>(_ object:T,_ key:String,_ value:Any)throws->T {
        var data=try XCTUnwrap(JSONSerialization.jsonObject(with:JSONEncoder().encode(object)) as? [String:Any]);data[key]=value
        return try JSONDecoder().decode(T.self,from:JSONSerialization.data(withJSONObject:data))
    }
    func testExactDecimalNormalizationDoesNotRound() {
        XCTAssertEqual(AdminCatalogPriceWire.inputAmount("0007,25"),"7.250000")
        XCTAssertEqual(AdminCatalogPriceWire.amount("12345678901234567890123456789012.123456"),"12345678901234567890123456789012.123456")
        for value in ["-1","1e2","NaN","1.1234567","1,234.56",".5","1."] { XCTAssertNil(AdminCatalogPriceWire.amount(value)) }
    }
    func testReasonAndVersionValidationRejectsInvalidProposal() {
        for reason in ["","ab","a\nb",String(repeating:"a",count:2049)] {
            XCTAssertThrowsError(try AdminCatalogPriceProposal(expectedVersion:1,newAmount:"1",currency:"USD",reason:reason).validate())
        }
        XCTAssertThrowsError(try AdminCatalogPriceProposal(expectedVersion:Int.max,newAmount:"1",currency:"USD",reason:"test").validate())
    }
    func testPreviewIsBoundToOrganizationVersionAndAmounts() throws {
        let preview=priceTestPreview();let item=try priceTestItem();let proposal=priceTestProposal()
        try preview.validate(organization:"org",item:item,proposal:proposal)
        XCTAssertThrowsError(try preview.validate(organization:"other",item:item,proposal:proposal))
        XCTAssertThrowsError(try preview.validate(organization:"org",item:item,proposal:.init(expectedVersion:2,newAmount:"7.250000",currency:"USD",reason:"Reviewed price")))
        XCTAssertThrowsError(try preview.validate(organization:"org",item:item,proposal:.init(expectedVersion:1,newAmount:"9",currency:"USD",reason:"Reviewed price")))
    }
    func testPreviewRejectsAppliedUnknownSchemaAndInvalidExpiry() throws {
        let item=try priceTestItem(),proposal=priceTestProposal()
        for (key,value) in [("schemaVersion",2 as Any),("priceApplied",true),("previewHash","bad"),("expiresAt",priceTestTime(-60)),("expiresAt",priceTestTime(900))] {
            XCTAssertThrowsError(try altered(priceTestPreview(),key,value).validate(organization:"org",item:item,proposal:proposal))
        }
    }
    func testReceiptMustMatchKeyPreviewPriceVersionAndCanonicalReferences() throws {
        let preview=priceTestPreview();let receipt=priceTestReceipt(preview,key:priceTestKey)
        try receipt.validate(organization:"org",preview:preview,key:priceTestKey)
        for (key,value) in [("requestKey",UUID().uuidString.lowercased() as Any),("newAmount","8.000000"),("version",3),("priceApplied",false),("auditId","bad"),("effectiveMode","SCHEDULED"),("catalogRevision","bad")] {
            XCTAssertThrowsError(try altered(receipt,key,value).validate(organization:"org",preview:preview,key:priceTestKey))
        }
    }
    func testSuccessfulReviewAndConfirmationShowsVerifiedReceipt() async throws {
        let r=PriceTestRepository()
        let model=AdminCatalogPriceViewModel(repository:r,attempts:AdminCatalogPriceAttempts()),item=try priceTestItem()
        await model.prepare(organization:"org",item:item,amount:"7,25",reason:"Reviewed price")
        XCTAssertEqual(model.phase,.review);XCTAssertNotNil(model.preview);XCTAssertNil(model.receipt)
        await model.confirm(organization:"org",item:item);XCTAssertEqual(model.phase,.receipt);XCTAssertNotNil(model.receipt);XCTAssertEqual(r.keys.count,1)
    }
    func testLostResponseRetriesSameKeyWithoutRepreparing() async throws {
        let r=PriceTestRepository(),item=try priceTestItem();let model=AdminCatalogPriceViewModel(repository:r,attempts:AdminCatalogPriceAttempts())
        await model.prepare(organization:"org",item:item,amount:"7.25",reason:"Reviewed price")
        r.failure = .unavailable;await model.confirm(organization:"org",item:item)
        XCTAssertEqual(model.phase,.uncertain);XCTAssertNil(model.receipt)
        await model.prepare(organization:"org",item:item,amount:"8",reason:"different");model.edit()
        XCTAssertEqual(r.previewCalls,1);XCTAssertEqual(model.phase,.uncertain)
        r.failure=nil;await model.confirm(organization:"org",item:item)
        XCTAssertEqual(model.phase,.receipt);XCTAssertEqual(r.keys.count,2);XCTAssertEqual(r.keys.first,r.keys.last)
    }
    func testPendingAttemptSurvivesViewRecreationWithinSession() async throws {
        let r=PriceTestRepository(),item=try priceTestItem(),attempts=AdminCatalogPriceAttempts()
        let first=AdminCatalogPriceViewModel(repository:r,attempts:attempts)
        await first.prepare(organization:"org",item:item,amount:"7.25",reason:"Reviewed price")
        r.failure = .unavailable;await first.confirm(organization:"org",item:item)
        let second=AdminCatalogPriceViewModel(repository:r,attempts:attempts);second.restore(organization:"org",item:item)
        XCTAssertEqual(second.phase,.uncertain);XCTAssertEqual(first.key,second.key)
        r.failure=nil;await second.confirm(organization:"org",item:item);XCTAssertEqual(second.phase,.receipt);XCTAssertTrue(attempts.values.isEmpty)
    }
    func testKnownConflictClearsProposalAndRequiresRefresh() async throws {
        let r=PriceTestRepository(),item=try priceTestItem();let model=AdminCatalogPriceViewModel(repository:r,attempts:AdminCatalogPriceAttempts())
        await model.prepare(organization:"org",item:item,amount:"7.25",reason:"Reviewed price")
        r.failure = .rejected(409);await model.confirm(organization:"org",item:item)
        XCTAssertEqual(model.phase,.blocked);XCTAssertNil(model.preview);XCTAssertNil(model.key);XCTAssertNil(model.receipt)
    }
    func testUnverifiedServerResponseKeepsSameAttempt() async throws {
        let r=PriceTestRepository(),item=try priceTestItem();let model=AdminCatalogPriceViewModel(repository:r,attempts:AdminCatalogPriceAttempts())
        await model.prepare(organization:"org",item:item,amount:"7.25",reason:"Reviewed price");let key=model.key
        r.failure = .invalidResponse;await model.confirm(organization:"org",item:item)
        XCTAssertEqual(model.phase,.uncertain);XCTAssertEqual(model.key,key);XCTAssertNil(model.receipt)
    }
    func testChangedSessionBeforeConfirmationPreventsDispatch() async throws {
        let r=PriceTestRepository(),item=try priceTestItem();let model=AdminCatalogPriceViewModel(repository:r,attempts:AdminCatalogPriceAttempts())
        await model.prepare(organization:"org",item:item,amount:"7.25",reason:"Reviewed price")
        r.current="org|actor|replacement";await model.confirm(organization:"org",item:item)
        XCTAssertEqual(model.phase,.blocked);XCTAssertTrue(r.keys.isEmpty);XCTAssertNil(model.preview)
    }
    func testLatePreviewCannotSurviveChangedContext() async throws {
        let r=PriceTestRepository(),item=try priceTestItem();r.delayed=true
        let model=AdminCatalogPriceViewModel(repository:r,attempts:AdminCatalogPriceAttempts())
        let task=Task { await model.prepare(organization:"org",item:item,amount:"7.25",reason:"Reviewed price") }
        for _ in 0..<1000 where r.pending==nil { await Task.yield() }
        XCTAssertNotNil(r.pending);r.current="other|actor|session"
        if let pending=r.pending { pending.resume(returning:r.value);r.pending=nil } else { r.delayed=false;task.cancel() }
        await task.value;XCTAssertEqual(model.phase,.blocked);XCTAssertNil(model.preview)
    }
    func testInvalidAndNoOpInputNeverDispatchesPreview() async throws {
        let r=PriceTestRepository(),item=try priceTestItem();let model=AdminCatalogPriceViewModel(repository:r,attempts:AdminCatalogPriceAttempts())
        for amount in ["0","NaN","-2","1.1234567"] { await model.prepare(organization:"org",item:item,amount:amount,reason:"Reviewed price") }
        XCTAssertEqual(r.previewCalls,0);XCTAssertEqual(model.phase,.editing)
    }
    private func tokens(session:String="session")->SessionTokens {
        let end=ISO8601DateFormatter().string(from:Date().addingTimeInterval(3600))
        return SessionTokens(accessToken:UUID().uuidString,accessTokenExpiresAt:end,refreshToken:UUID().uuidString,refreshTokenExpiresAt:end,sessionId:session,userId:"actor",mustChangePassword:false)
    }
    private func remote(_ store:InMemoryAuthTokenStore,_ org:InMemoryOrganizationSelectionStore)->RemoteAdminCatalogPriceRepository {
        .init(baseURL:URL(string:"https://nexo.example.invalid")!,tokenStore:store,organizationStore:org,protocolClasses:[PriceTestURLProtocol.self])
    }
    private let headers=["Content-Type":"application/json","Cache-Control":"no-store"]
    func testNetworkUsesExactPathsKeyScopeAndNoCookies() async throws {
        let store=InMemoryAuthTokenStore(tokens:tokens()),org=InMemoryOrganizationSelectionStore(selectedOrganizationId:"org"),item=try priceTestItem(),preview=priceTestPreview()
        PriceTestURLProtocol.handler={ request in
            XCTAssertEqual(request.httpMethod,"POST");XCTAssertEqual(request.value(forHTTPHeaderField:"X-Organization-Id"),"org")
            XCTAssertEqual(request.cachePolicy,.reloadIgnoringLocalCacheData);XCTAssertFalse(request.httpShouldHandleCookies)
            for name in ["X-Branch-Id","X-Activity-Id","X-Resource-Id","X-Field-Id","Cookie"] { XCTAssertNil(request.value(forHTTPHeaderField:name)) }
            if request.url?.path.hasSuffix("price-previews")==true {
                XCTAssertNil(request.value(forHTTPHeaderField:"Idempotency-Key"));return (200,try JSONEncoder().encode(preview),self.headers)
            }
            XCTAssertEqual(request.url?.path,"/api/v1/admin/catalog/control/items/item_001/price-confirmations")
            XCTAssertEqual(request.value(forHTTPHeaderField:"Idempotency-Key"),priceTestKey)
            return (200,try JSONEncoder().encode(priceTestReceipt(preview,key:priceTestKey)),self.headers)
        }
        let client=remote(store,org);_ = try await client.preview(organizationId:"org",item:item,proposal:priceTestProposal())
        _ = try await client.confirm(organizationId:"org",itemId:item.id,preview:preview,key:priceTestKey)
    }
    func testNetworkRejectsMalformedMissingNoStoreAndRedirects() async {
        let store=InMemoryAuthTokenStore(tokens:tokens()),org=InMemoryOrganizationSelectionStore(selectedOrganizationId:"org"),preview=priceTestPreview()
        for (status,headers) in [(200,self.headers),(200,["Content-Type":"application/json"]),(307,["Location":"https://other.example.invalid"]),(403,self.headers)] {
            var count=0;PriceTestURLProtocol.handler={ _ in count+=1;return (status,Data("{}".utf8),headers) }
            do { _ = try await remote(store,org).confirm(organizationId:"org",itemId:"item_001",preview:preview,key:priceTestKey);XCTFail("Unverified confirmation") } catch {}
            XCTAssertEqual(count,1)
        }
    }
    func testNetworkDiscardsResponseWhenSessionChanges() async {
        let store=InMemoryAuthTokenStore(tokens:tokens()),org=InMemoryOrganizationSelectionStore(selectedOrganizationId:"org"),preview=priceTestPreview()
        PriceTestURLProtocol.handler={ _ in try store.saveTokens(self.tokens(session:"replacement"));return (200,try JSONEncoder().encode(priceTestReceipt(preview,key:priceTestKey)),self.headers) }
        do { _ = try await remote(store,org).confirm(organizationId:"org",itemId:"item_001",preview:preview,key:priceTestKey);XCTFail("Changed context") }
        catch { if case AdminCatalogPriceError.contextChanged=error {} else { XCTFail("Wrong failure") } }
    }
}

import Foundation
import XCTest
@testable import Nexo_Admin

private let adoptionTestKey="00000000-0000-4000-8000-000000000001"
private func adoptionTestTime(_ seconds:TimeInterval=240)->String {
    let f=ISO8601DateFormatter();f.formatOptions=[.withInternetDateTime,.withFractionalSeconds]
    return f.string(from:Date().addingTimeInterval(seconds)).replacingOccurrences(of:"Z",with:"000Z")
}
private func adoptionTestItem() throws -> AdminCatalogMasterItem { .init(id:"item_001",name:"Producto 1",version:1,unitName:"Unidad",alreadyAdopted:false) }
private func adoptionTestProposal()->AdminCatalogAdoptionProposal { .init(expectedVersion:1,branchId:"branch",taxProfileId:"tax",newAmount:"7.250000",currency:"USD",reason:"Reviewed adoption") }
private func adoptionTestPreview(expiry:String?=nil)->AdminCatalogAdoptionPreview {
    .init(schemaVersion:1,organizationId:"org",previewId:adoptionTestKey,previewHash:String(repeating:"a",count:64),expiresAt:expiry ?? adoptionTestTime(),
          candidate:.init(templateId:"item_001",name:"Producto 1",expectedVersion:1,globalCatalogId:"global",unitName:"Unidad",branchId:"branch",branchName:"Sucursal",activityId:"activity",taxProfileId:"tax",taxProfileName:"Perfil",newAmount:"7.250000",currency:"USD",reason:"Reviewed adoption",status:"DRAFT",visibility:"PRIVATE",sourceHash:String(repeating:"b",count:64),scopeHash:String(repeating:"c",count:64)),adopted:false)
}
private func adoptionTestReceipt(_ preview:AdminCatalogAdoptionPreview,key:String)->AdminCatalogAdoptionReceipt {
    .init(schemaVersion:1,organizationId:"org",itemId:"item_"+String(repeating:"a",count:32),templateId:preview.candidate.templateId,previewId:preview.previewId,previewHash:preview.previewHash,requestKey:key,
          commandId:adoptionTestKey,auditId:adoptionTestKey,catalogRevision:"adoption:1:"+String(repeating:"a",count:32),catalogRevisionId:adoptionTestKey,
          version:1,candidate:preview.candidate,effectiveAt:adoptionTestTime(-1),adopted:true)
}
private func adoptionTestOptions()->AdminCatalogAdoptionOptions {
 .init(schemaVersion:1,organizationId:"org",currency:"USD",items:[try! adoptionTestItem()],nextCursor:nil,branches:[.init(id:"branch",name:"Sucursal",activityId:"activity")],taxProfiles:[.init(id:"tax",name:"Perfil")])
}
@MainActor private final class AdoptionTestRepository:AdminCatalogAdoptionRepository {
    var current="org|actor|session";var keys:[String]=[];var previewCalls=0
    var failure:AdminCatalogAdoptionError?;var delayed=false;var pending:CheckedContinuation<AdminCatalogAdoptionPreview,Error>?
    var value=adoptionTestPreview()
    func context(organizationId:String) throws -> String { current }
    func options(organizationId:String,after:String) async throws -> AdminCatalogAdoptionOptions { adoptionTestOptions() }
    func preview(organizationId:String,item:AdminCatalogMasterItem,proposal:AdminCatalogAdoptionProposal) async throws -> AdminCatalogAdoptionPreview {
        previewCalls+=1
        if delayed { return try await withCheckedThrowingContinuation { pending=$0 } }
        if let failure { throw failure };return value
    }
    func confirm(organizationId:String,itemId:String,preview:AdminCatalogAdoptionPreview,key:String) async throws -> AdminCatalogAdoptionReceipt {
        keys.append(key);if let failure { throw failure };return adoptionTestReceipt(preview,key:key)
    }
}
private final class AdoptionTestURLProtocol:URLProtocol,@unchecked Sendable {
    @MainActor static var handler:((URLRequest)throws->(Int,Data,[String:String]))?
    override class func canInit(with request:URLRequest)->Bool { true }
    override class func canonicalRequest(for request:URLRequest)->URLRequest { request }
    override func startLoading() {
        Task { @MainActor in
            do {
                let (status,body,headers)=try XCTUnwrap(Self.handler)(request)
                let response=try XCTUnwrap(HTTPURLResponse(url:XCTUnwrap(request.url),statusCode:status,httpVersion:"HTTP/1.1",headerFields:headers))
                client?.urlProtocol(self,didReceive:response,cacheStoragePolicy:.notAllowed);client?.urlProtocol(self,didLoad:body);client?.urlProtocolDidFinishLoading(self)
            } catch { client?.urlProtocol(self,didFailWithError:error) }
        }
    }
    override func stopLoading() {}
}
@MainActor final class AdminCatalogAdoptionTests:XCTestCase {
    private func altered<T:Codable>(_ object:T,_ key:String,_ value:Any)throws->T {
        var data=try XCTUnwrap(JSONSerialization.jsonObject(with:JSONEncoder().encode(object)) as? [String:Any]);data[key]=value
        return try JSONDecoder().decode(T.self,from:JSONSerialization.data(withJSONObject:data))
    }
    func testExactDecimalNormalizationDoesNotRound() {
        XCTAssertEqual(AdminCatalogPriceWire.inputAmount("0007,25"),"7.250000")
        XCTAssertEqual(AdminCatalogPriceWire.amount("12345678901234567890123456789012.123456"),"12345678901234567890123456789012.123456")
        for value in ["-1","1e2","NaN","1.1234567","1,234.56",".5","1."] { XCTAssertNil(AdminCatalogPriceWire.amount(value)) }
    }
    func testReasonAndVersionValidationRejectsInvalidProposal() {
        for reason in ["","ab","a\nb",String(repeating:"a",count:2049)] {
            XCTAssertThrowsError(try AdminCatalogAdoptionProposal(expectedVersion:1,branchId:"branch",taxProfileId:"tax",newAmount:"1",currency:"USD",reason:reason).validate())
        }
        XCTAssertThrowsError(try AdminCatalogAdoptionProposal(expectedVersion:0,branchId:"branch",taxProfileId:"tax",newAmount:"1",currency:"USD",reason:"test").validate())
    }
    func testPreviewIsBoundToOrganizationVersionAndAmounts() throws {
        let preview=adoptionTestPreview();let item=try adoptionTestItem();let proposal=adoptionTestProposal()
        try preview.validate(organization:"org",item:item,proposal:proposal)
        XCTAssertThrowsError(try preview.validate(organization:"other",item:item,proposal:proposal))
        XCTAssertThrowsError(try preview.validate(organization:"org",item:item,proposal:.init(expectedVersion:2,branchId:"branch",taxProfileId:"tax",newAmount:"7.250000",currency:"USD",reason:"Reviewed adoption")))
        XCTAssertThrowsError(try preview.validate(organization:"org",item:item,proposal:.init(expectedVersion:1,branchId:"branch",taxProfileId:"tax",newAmount:"9",currency:"USD",reason:"Reviewed adoption")))
    }
    func testPreviewRejectsAppliedUnknownSchemaAndInvalidExpiry() throws {
        let item=try adoptionTestItem(),proposal=adoptionTestProposal()
        for (key,value) in [("schemaVersion",2 as Any),("adopted",true),("previewHash","bad"),("expiresAt",adoptionTestTime(-60)),("expiresAt",adoptionTestTime(900))] {
            XCTAssertThrowsError(try altered(adoptionTestPreview(),key,value).validate(organization:"org",item:item,proposal:proposal))
        }
    }
    func testReceiptMustMatchKeyPreviewPriceVersionAndCanonicalReferences() throws {
        let preview=adoptionTestPreview();let receipt=adoptionTestReceipt(preview,key:adoptionTestKey)
        try receipt.validate(organization:"org",preview:preview,key:adoptionTestKey)
        for (key,value) in [("requestKey",UUID().uuidString.lowercased() as Any),("templateId","wrong"),("version",3),("adopted",false),("auditId","bad"),("itemId","invalid"),("catalogRevision","bad")] {
            XCTAssertThrowsError(try altered(receipt,key,value).validate(organization:"org",preview:preview,key:adoptionTestKey))
        }
    }
    func testSuccessfulReviewAndConfirmationShowsVerifiedReceipt() async throws {
        let r=AdoptionTestRepository()
        let model=AdminCatalogAdoptionViewModel(repository:r,attempts:AdminCatalogAdoptionAttempts()),item=try adoptionTestItem()
        await model.prepare(organization:"org",item:item,branch:"branch",profile:"tax",currency:"USD",amount:"7,25",reason:"Reviewed adoption")
        XCTAssertEqual(model.phase,.review);XCTAssertNotNil(model.preview);XCTAssertNil(model.receipt)
        await model.confirm(organization:"org",item:item);XCTAssertEqual(model.phase,.receipt);XCTAssertNotNil(model.receipt);XCTAssertEqual(r.keys.count,1)
    }
    func testLostResponseRetriesSameKeyWithoutRepreparing() async throws {
        let r=AdoptionTestRepository(),item=try adoptionTestItem();let model=AdminCatalogAdoptionViewModel(repository:r,attempts:AdminCatalogAdoptionAttempts())
        await model.prepare(organization:"org",item:item,branch:"branch",profile:"tax",currency:"USD",amount:"7.25",reason:"Reviewed adoption")
        r.failure = .unavailable;await model.confirm(organization:"org",item:item)
        XCTAssertEqual(model.phase,.uncertain);XCTAssertNil(model.receipt)
        await model.prepare(organization:"org",item:item,branch:"branch",profile:"tax",currency:"USD",amount:"8",reason:"different");model.edit()
        XCTAssertEqual(r.previewCalls,1);XCTAssertEqual(model.phase,.uncertain)
        r.failure=nil;await model.confirm(organization:"org",item:item)
        XCTAssertEqual(model.phase,.receipt);XCTAssertEqual(r.keys.count,2);XCTAssertEqual(r.keys.first,r.keys.last)
    }
    func testPendingAttemptSurvivesViewRecreationWithinSession() async throws {
        let r=AdoptionTestRepository(),item=try adoptionTestItem(),attempts=AdminCatalogAdoptionAttempts()
        let first=AdminCatalogAdoptionViewModel(repository:r,attempts:attempts)
        await first.prepare(organization:"org",item:item,branch:"branch",profile:"tax",currency:"USD",amount:"7.25",reason:"Reviewed adoption")
        r.failure = .unavailable;await first.confirm(organization:"org",item:item)
        let second=AdminCatalogAdoptionViewModel(repository:r,attempts:attempts);second.restore(organization:"org",item:item)
        XCTAssertEqual(second.phase,.uncertain);XCTAssertEqual(first.key,second.key)
        r.failure=nil;await second.confirm(organization:"org",item:item);XCTAssertEqual(second.phase,.receipt);XCTAssertTrue(attempts.values.isEmpty)
    }
    func testKnownConflictClearsProposalAndRequiresRefresh() async throws {
        let r=AdoptionTestRepository(),item=try adoptionTestItem();let model=AdminCatalogAdoptionViewModel(repository:r,attempts:AdminCatalogAdoptionAttempts())
        await model.prepare(organization:"org",item:item,branch:"branch",profile:"tax",currency:"USD",amount:"7.25",reason:"Reviewed adoption")
        r.failure = .rejected(409);await model.confirm(organization:"org",item:item)
        XCTAssertEqual(model.phase,.blocked);XCTAssertNil(model.preview);XCTAssertNil(model.key);XCTAssertNil(model.receipt)
    }
    func testUnverifiedServerResponseKeepsSameAttempt() async throws {
        let r=AdoptionTestRepository(),item=try adoptionTestItem();let model=AdminCatalogAdoptionViewModel(repository:r,attempts:AdminCatalogAdoptionAttempts())
        await model.prepare(organization:"org",item:item,branch:"branch",profile:"tax",currency:"USD",amount:"7.25",reason:"Reviewed adoption");let key=model.key
        r.failure = .invalidResponse;await model.confirm(organization:"org",item:item)
        XCTAssertEqual(model.phase,.uncertain);XCTAssertEqual(model.key,key);XCTAssertNil(model.receipt)
    }
    func testChangedSessionBeforeConfirmationPreventsDispatch() async throws {
        let r=AdoptionTestRepository(),item=try adoptionTestItem();let model=AdminCatalogAdoptionViewModel(repository:r,attempts:AdminCatalogAdoptionAttempts())
        await model.prepare(organization:"org",item:item,branch:"branch",profile:"tax",currency:"USD",amount:"7.25",reason:"Reviewed adoption")
        r.current="org|actor|replacement";await model.confirm(organization:"org",item:item)
        XCTAssertEqual(model.phase,.blocked);XCTAssertTrue(r.keys.isEmpty);XCTAssertNil(model.preview)
    }
    func testLatePreviewCannotSurviveChangedContext() async throws {
        let r=AdoptionTestRepository(),item=try adoptionTestItem();r.delayed=true
        let model=AdminCatalogAdoptionViewModel(repository:r,attempts:AdminCatalogAdoptionAttempts())
        let task=Task { await model.prepare(organization:"org",item:item,branch:"branch",profile:"tax",currency:"USD",amount:"7.25",reason:"Reviewed adoption") }
        for _ in 0..<1000 where r.pending==nil { await Task.yield() }
        XCTAssertNotNil(r.pending);r.current="other|actor|session"
        if let pending=r.pending { pending.resume(returning:r.value);r.pending=nil } else { r.delayed=false;task.cancel() }
        await task.value;XCTAssertEqual(model.phase,.blocked);XCTAssertNil(model.preview)
    }
    func testInvalidInputNeverDispatchesPreview() async throws {
        let r=AdoptionTestRepository(),item=try adoptionTestItem();let model=AdminCatalogAdoptionViewModel(repository:r,attempts:AdminCatalogAdoptionAttempts())
        for amount in ["NaN","-2","1.1234567"] { await model.prepare(organization:"org",item:item,branch:"branch",profile:"tax",currency:"USD",amount:amount,reason:"Reviewed adoption") }
        XCTAssertEqual(r.previewCalls,0);XCTAssertEqual(model.phase,.editing)
    }
    func testPublicOrActiveCandidateIsRejected() throws {
        let value=adoptionTestPreview().candidate
        for (key,field) in [("status","ACTIVE"),("visibility","PUBLIC"),("sourceHash","invalid")] {
            XCTAssertThrowsError(try altered(value,key,field).validate())
        }
    }
    func testOptionsRejectWrongTenantDuplicateItemsAndInvalidCursor() throws {
        let value=adoptionTestOptions();try value.validate(organization:"org")
        XCTAssertThrowsError(try value.validate(organization:"other"))
        XCTAssertThrowsError(try altered(value,"nextCursor","item_001").validate(organization:"org"))
        let item=try JSONSerialization.jsonObject(with:JSONEncoder().encode(value.items[0]))
        XCTAssertThrowsError(try altered(value,"items",[item,item]).validate(organization:"org"))
    }
    func testMasterReadUsesGETAndEncodedCursor() async throws {
        let store=InMemoryAuthTokenStore(tokens:tokens()),org=InMemoryOrganizationSelectionStore(selectedOrganizationId:"org")
        AdoptionTestURLProtocol.handler={ request in
            XCTAssertEqual(request.httpMethod,"GET");XCTAssertNil(request.httpBody)
            XCTAssertEqual(request.url?.path,"/api/v1/admin/catalog/control/templates")
            XCTAssertEqual(request.url?.query,"after=aaa")
            XCTAssertNil(request.value(forHTTPHeaderField:"Idempotency-Key"))
            return (200,try JSONEncoder().encode(adoptionTestOptions()),self.headers)
        }
        _ = try await remote(store,org).options(organizationId:"org",after:"aaa")
    }
    private func tokens(session:String="session")->SessionTokens {
        let end=ISO8601DateFormatter().string(from:Date().addingTimeInterval(3600))
        return SessionTokens(accessToken:UUID().uuidString,accessTokenExpiresAt:end,refreshToken:UUID().uuidString,refreshTokenExpiresAt:end,sessionId:session,userId:"actor",mustChangePassword:false)
    }
    private func remote(_ store:InMemoryAuthTokenStore,_ org:InMemoryOrganizationSelectionStore)->RemoteAdminCatalogAdoptionRepository {
        .init(baseURL:URL(string:"https://nexo.example.invalid")!,tokenStore:store,organizationStore:org,protocolClasses:[AdoptionTestURLProtocol.self])
    }
    private let headers=["Content-Type":"application/json","Cache-Control":"no-store"]
    func testNetworkUsesExactPathsKeyScopeAndNoCookies() async throws {
        let store=InMemoryAuthTokenStore(tokens:tokens()),org=InMemoryOrganizationSelectionStore(selectedOrganizationId:"org"),item=try adoptionTestItem(),preview=adoptionTestPreview()
        AdoptionTestURLProtocol.handler={ request in
            XCTAssertEqual(request.httpMethod,"POST");XCTAssertEqual(request.value(forHTTPHeaderField:"X-Organization-Id"),"org")
            XCTAssertEqual(request.cachePolicy,.reloadIgnoringLocalCacheData);XCTAssertFalse(request.httpShouldHandleCookies)
            for name in ["X-Branch-Id","X-Activity-Id","X-Resource-Id","X-Field-Id","Cookie"] { XCTAssertNil(request.value(forHTTPHeaderField:name)) }
            if request.url?.path.hasSuffix("adoption-previews")==true {
                XCTAssertNil(request.value(forHTTPHeaderField:"Idempotency-Key"));return (200,try JSONEncoder().encode(preview),self.headers)
            }
            XCTAssertEqual(request.url?.path,"/api/v1/admin/catalog/control/templates/item_001/adoption-confirmations")
            XCTAssertEqual(request.value(forHTTPHeaderField:"Idempotency-Key"),adoptionTestKey)
            return (200,try JSONEncoder().encode(adoptionTestReceipt(preview,key:adoptionTestKey)),self.headers)
        }
        let client=remote(store,org);_ = try await client.preview(organizationId:"org",item:item,proposal:adoptionTestProposal())
        _ = try await client.confirm(organizationId:"org",itemId:item.id,preview:preview,key:adoptionTestKey)
    }
    func testNetworkRejectsMalformedMissingNoStoreAndRedirects() async {
        let store=InMemoryAuthTokenStore(tokens:tokens()),org=InMemoryOrganizationSelectionStore(selectedOrganizationId:"org"),preview=adoptionTestPreview()
        for (status,headers) in [(200,self.headers),(200,["Content-Type":"application/json"]),(307,["Location":"https://other.example.invalid"]),(403,self.headers)] {
            var count=0;AdoptionTestURLProtocol.handler={ _ in count+=1;return (status,Data("{}".utf8),headers) }
            do { _ = try await remote(store,org).confirm(organizationId:"org",itemId:"item_001",preview:preview,key:adoptionTestKey);XCTFail("Unverified confirmation") } catch {}
            XCTAssertEqual(count,1)
        }
    }
    func testNetworkDiscardsResponseWhenSessionChanges() async {
        let store=InMemoryAuthTokenStore(tokens:tokens()),org=InMemoryOrganizationSelectionStore(selectedOrganizationId:"org"),preview=adoptionTestPreview()
        AdoptionTestURLProtocol.handler={ _ in try store.saveTokens(self.tokens(session:"replacement"));return (200,try JSONEncoder().encode(adoptionTestReceipt(preview,key:adoptionTestKey)),self.headers) }
        do { _ = try await remote(store,org).confirm(organizationId:"org",itemId:"item_001",preview:preview,key:adoptionTestKey);XCTFail("Changed context") }
        catch { if case AdminCatalogAdoptionError.contextChanged=error {} else { XCTFail("Wrong failure") } }
    }
}

import Foundation
import XCTest
@testable import Nexo_Admin

private let publicationTestKey="00000000-0000-4000-8000-000000000001"
private func publicationTestTime(_ seconds:TimeInterval=240)->String {
    let f=ISO8601DateFormatter();f.formatOptions=[.withInternetDateTime,.withFractionalSeconds]
    return f.string(from:Date().addingTimeInterval(seconds)).replacingOccurrences(of:"Z",with:"000Z")
}
private func publicationTestItem() throws -> AdminCatalogControlItem {
    var object=try XCTUnwrap(JSONSerialization.jsonObject(with:catalogSample()) as? [String:Any])
    var rows=try XCTUnwrap(object["items"] as? [[String:Any]])
    rows[0]["priceAmount"]="7.250000";rows[0]["status"]="DRAFT";rows[0]["sourceType"]="ADOPTED";rows[0]["visibility"]="PRIVATE"
    rows[0]["templateReference"]=publicationTestKey;rows[0]["branchId"]="branch";rows[0]["branchName"]="Sucursal";rows[0]["activityId"]="activity";rows[0]["effectiveNow"]=true
    rows[0]["localName"]="Producto 1";object["items"]=rows
    return try JSONDecoder().decode(AdminCatalogControlPage.self,from:JSONSerialization.data(withJSONObject:object)).items[0]
}
private func publicationTestProposal()->AdminCatalogPublicationProposal { .init(expectedVersion:1,reason:"Reviewed publication") }
private func publicationTestPreview(expiry:String?=nil)->AdminCatalogPublicationPreview {
    .init(schemaVersion:1,organizationId:"org",previewId:publicationTestKey,previewHash:String(repeating:"a",count:64),expiresAt:expiry ?? publicationTestTime(),
          candidate:.init(itemId:"item_001",name:"Producto 1",expectedVersion:1,nextVersion:2,templateId:"template",templateVersion:1,unitName:"Unidad",branchId:"branch",branchName:"Sucursal",activityId:"activity",taxProfileId:"profile",taxProfileName:"Perfil",amount:"7.250000",currency:"USD",reason:"Reviewed publication",previousStatus:"DRAFT",status:"ACTIVE",visibility:"PRIVATE",effectiveMode:"ON_CONFIRMATION",sourceHash:String(repeating:"b",count:64),scopeHash:String(repeating:"c",count:64)),published:false)
}
private func publicationTestReceipt(_ preview:AdminCatalogPublicationPreview,key:String)->AdminCatalogPublicationReceipt {
    .init(schemaVersion:1,organizationId:"org",itemId:preview.candidate.itemId,previewId:preview.previewId,previewHash:preview.previewHash,requestKey:key,
          commandId:publicationTestKey,auditId:publicationTestKey,catalogRevision:"publication:1:"+String(repeating:"a",count:32),catalogRevisionId:publicationTestKey,
          previousVersion:1,version:2,candidate:preview.candidate,effectiveAt:publicationTestTime(-1),published:true)
}
@MainActor private final class PublicationTestRepository:AdminCatalogPublicationRepository {
    var current="org|actor|session";var keys:[String]=[];var previewCalls=0
    var failure:AdminCatalogPublicationError?;var delayed=false;var pending:CheckedContinuation<AdminCatalogPublicationPreview,Error>?
    var value=publicationTestPreview()
    func context(organizationId:String) throws -> String { current }
    func preview(organizationId:String,item:AdminCatalogControlItem,proposal:AdminCatalogPublicationProposal) async throws -> AdminCatalogPublicationPreview {
        previewCalls+=1
        if delayed { return try await withCheckedThrowingContinuation { pending=$0 } }
        if let failure { throw failure };return value
    }
    func confirm(organizationId:String,itemId:String,preview:AdminCatalogPublicationPreview,key:String) async throws -> AdminCatalogPublicationReceipt {
        keys.append(key);if let failure { throw failure };return publicationTestReceipt(preview,key:key)
    }
}
private final class PublicationTestURLProtocol:URLProtocol,@unchecked Sendable {
    @MainActor static var handler:((URLRequest)throws->(Int,Data,[String:String]))?
    override class func canInit(with request:URLRequest)->Bool { true }
    override class func canonicalRequest(for request:URLRequest)->URLRequest { request }
    override func startLoading() {
        Task { @MainActor in
            do {
                let (status,body,headers)=try XCTUnwrap(Self.handler)(request)
                let response=try XCTUnwrap(HTTPURLResponse(url:XCTUnwrap(request.url),statusCode:status,httpVersion:"HTTP/1.1",headerFields:headers))
                client?.urlProtocol(self,didReceive:response,cacheStoragePolicy:.notAllowed);client?.urlProtocol(self,didLoad:body);client?.urlProtocolDidFinishLoading(self)
            } catch { client?.urlProtocol(self,didFailWithError:error) }
        }
    }
    override func stopLoading() {}
}
@MainActor final class AdminCatalogPublicationTests:XCTestCase {
    private func altered<T:Codable>(_ object:T,_ key:String,_ value:Any)throws->T {
        var data=try XCTUnwrap(JSONSerialization.jsonObject(with:JSONEncoder().encode(object)) as? [String:Any]);data[key]=value
        return try JSONDecoder().decode(T.self,from:JSONSerialization.data(withJSONObject:data))
    }
    func testReasonAndVersionValidationRejectsInvalidProposal() {
        for reason in ["","ab","a\nb",String(repeating:"a",count:2049)] {
            XCTAssertThrowsError(try AdminCatalogPublicationProposal(expectedVersion:1,reason:reason).validate())
        }
        XCTAssertThrowsError(try AdminCatalogPublicationProposal(expectedVersion:Int.max,reason:"test").validate())
    }
    func testPreviewIsBoundToOrganizationVersionAndAmounts() throws {
        let preview=publicationTestPreview();let item=try publicationTestItem();let proposal=publicationTestProposal()
        try preview.validate(organization:"org",item:item,proposal:proposal)
        XCTAssertThrowsError(try preview.validate(organization:"other",item:item,proposal:proposal))
        XCTAssertThrowsError(try preview.validate(organization:"org",item:item,proposal:.init(expectedVersion:2,reason:"Reviewed publication")))
        XCTAssertThrowsError(try preview.validate(organization:"org",item:item,proposal:.init(expectedVersion:1,reason:"Different reason")))
    }
    func testPreviewRejectsAppliedUnknownSchemaAndInvalidExpiry() throws {
        let item=try publicationTestItem(),proposal=publicationTestProposal()
        for (key,value) in [("schemaVersion",2 as Any),("published",true),("previewHash","bad"),("expiresAt",publicationTestTime(-60)),("expiresAt",publicationTestTime(900))] {
            XCTAssertThrowsError(try altered(publicationTestPreview(),key,value).validate(organization:"org",item:item,proposal:proposal))
        }
    }
    func testReceiptMustMatchKeyPreviewPublicationVersionAndCanonicalReferences() throws {
        let preview=publicationTestPreview();let receipt=publicationTestReceipt(preview,key:publicationTestKey)
        try receipt.validate(organization:"org",preview:preview,key:publicationTestKey)
        for (key,value) in [("requestKey",UUID().uuidString.lowercased() as Any),("version",3),("published",false),("auditId","bad"),("catalogRevision","bad")] {
            XCTAssertThrowsError(try altered(receipt,key,value).validate(organization:"org",preview:preview,key:publicationTestKey))
        }
    }
    func testSuccessfulReviewAndConfirmationShowsVerifiedReceipt() async throws {
        let r=PublicationTestRepository()
        let model=AdminCatalogPublicationViewModel(repository:r,attempts:AdminCatalogPublicationAttempts()),item=try publicationTestItem()
        await model.prepare(organization:"org",item:item,reason:"Reviewed publication")
        XCTAssertEqual(model.phase,.review);XCTAssertNotNil(model.preview);XCTAssertNil(model.receipt)
        await model.confirm(organization:"org",item:item);XCTAssertEqual(model.phase,.receipt);XCTAssertNotNil(model.receipt);XCTAssertEqual(r.keys.count,1)
    }
    func testLostResponseRetriesSameKeyWithoutRepreparing() async throws {
        let r=PublicationTestRepository(),item=try publicationTestItem();let model=AdminCatalogPublicationViewModel(repository:r,attempts:AdminCatalogPublicationAttempts())
        await model.prepare(organization:"org",item:item,reason:"Reviewed publication")
        r.failure = .unavailable;await model.confirm(organization:"org",item:item)
        XCTAssertEqual(model.phase,.uncertain);XCTAssertNil(model.receipt)
        await model.prepare(organization:"org",item:item,reason:"different");model.edit()
        XCTAssertEqual(r.previewCalls,1);XCTAssertEqual(model.phase,.uncertain)
        r.failure=nil;await model.confirm(organization:"org",item:item)
        XCTAssertEqual(model.phase,.receipt);XCTAssertEqual(r.keys.count,2);XCTAssertEqual(r.keys.first,r.keys.last)
    }
    func testPendingAttemptSurvivesViewRecreationWithinSession() async throws {
        let r=PublicationTestRepository(),item=try publicationTestItem(),attempts=AdminCatalogPublicationAttempts()
        let first=AdminCatalogPublicationViewModel(repository:r,attempts:attempts)
        await first.prepare(organization:"org",item:item,reason:"Reviewed publication")
        r.failure = .unavailable;await first.confirm(organization:"org",item:item)
        let second=AdminCatalogPublicationViewModel(repository:r,attempts:attempts);second.restore(organization:"org",item:item)
        XCTAssertEqual(second.phase,.uncertain);XCTAssertEqual(first.key,second.key)
        r.failure=nil;await second.confirm(organization:"org",item:item);XCTAssertEqual(second.phase,.receipt);XCTAssertTrue(attempts.values.isEmpty)
    }
    func testKnownConflictClearsProposalAndRequiresRefresh() async throws {
        let r=PublicationTestRepository(),item=try publicationTestItem();let model=AdminCatalogPublicationViewModel(repository:r,attempts:AdminCatalogPublicationAttempts())
        await model.prepare(organization:"org",item:item,reason:"Reviewed publication")
        r.failure = .rejected(409);await model.confirm(organization:"org",item:item)
        XCTAssertEqual(model.phase,.blocked);XCTAssertNil(model.preview);XCTAssertNil(model.key);XCTAssertNil(model.receipt)
    }
    func testUnverifiedServerResponseKeepsSameAttempt() async throws {
        let r=PublicationTestRepository(),item=try publicationTestItem();let model=AdminCatalogPublicationViewModel(repository:r,attempts:AdminCatalogPublicationAttempts())
        await model.prepare(organization:"org",item:item,reason:"Reviewed publication");let key=model.key
        r.failure = .invalidResponse;await model.confirm(organization:"org",item:item)
        XCTAssertEqual(model.phase,.uncertain);XCTAssertEqual(model.key,key);XCTAssertNil(model.receipt)
    }
    func testChangedSessionBeforeConfirmationPreventsDispatch() async throws {
        let r=PublicationTestRepository(),item=try publicationTestItem();let model=AdminCatalogPublicationViewModel(repository:r,attempts:AdminCatalogPublicationAttempts())
        await model.prepare(organization:"org",item:item,reason:"Reviewed publication")
        r.current="org|actor|replacement";await model.confirm(organization:"org",item:item)
        XCTAssertEqual(model.phase,.blocked);XCTAssertTrue(r.keys.isEmpty);XCTAssertNil(model.preview)
    }
    func testLatePreviewCannotSurviveChangedContext() async throws {
        let r=PublicationTestRepository(),item=try publicationTestItem();r.delayed=true
        let model=AdminCatalogPublicationViewModel(repository:r,attempts:AdminCatalogPublicationAttempts())
        let task=Task { await model.prepare(organization:"org",item:item,reason:"Reviewed publication") }
        for _ in 0..<1000 where r.pending==nil { await Task.yield() }
        XCTAssertNotNil(r.pending);r.current="other|actor|session"
        if let pending=r.pending { pending.resume(returning:r.value);r.pending=nil } else { r.delayed=false;task.cancel() }
        await task.value;XCTAssertEqual(model.phase,.blocked);XCTAssertNil(model.preview)
    }
    func testInvalidReasonNeverDispatchesPreview() async throws {
        let r=PublicationTestRepository(),item=try publicationTestItem();let model=AdminCatalogPublicationViewModel(repository:r,attempts:AdminCatalogPublicationAttempts())
        for reason in ["","ab","a\nb"] { await model.prepare(organization:"org",item:item,reason:reason) }
        XCTAssertEqual(r.previewCalls,0);XCTAssertEqual(model.phase,.editing)
    }
    func testPublicOrDraftTargetAndWrongPriceRejected() throws {
        let c=publicationTestPreview().candidate
        for (field,value) in [("visibility","PUBLIC"),("status","DRAFT"),("previousStatus","ACTIVE"),("amount","7.25")] {
            XCTAssertThrowsError(try altered(c,field,value).validate())
        }
        let item=try publicationTestItem(),proposal=publicationTestProposal()
        let wrong=try altered(c,"amount","9.000000")
        var object=try XCTUnwrap(JSONSerialization.jsonObject(with:JSONEncoder().encode(publicationTestPreview())) as? [String:Any])
        object["candidate"]=try JSONSerialization.jsonObject(with:JSONEncoder().encode(wrong))
        let preview=try JSONDecoder().decode(AdminCatalogPublicationPreview.self,from:JSONSerialization.data(withJSONObject:object))
        XCTAssertThrowsError(try preview.validate(organization:"org",item:item,proposal:proposal))
    }
    private func tokens(session:String="session")->SessionTokens {
        let end=ISO8601DateFormatter().string(from:Date().addingTimeInterval(3600))
        return SessionTokens(accessToken:UUID().uuidString,accessTokenExpiresAt:end,refreshToken:UUID().uuidString,refreshTokenExpiresAt:end,sessionId:session,userId:"actor",mustChangePassword:false)
    }
    private func remote(_ store:InMemoryAuthTokenStore,_ org:InMemoryOrganizationSelectionStore)->RemoteAdminCatalogPublicationRepository {
        .init(baseURL:URL(string:"https://nexo.example.invalid")!,tokenStore:store,organizationStore:org,protocolClasses:[PublicationTestURLProtocol.self])
    }
    private let headers=["Content-Type":"application/json","Cache-Control":"no-store"]
    func testNetworkUsesExactPathsKeyScopeAndNoCookies() async throws {
        let store=InMemoryAuthTokenStore(tokens:tokens()),org=InMemoryOrganizationSelectionStore(selectedOrganizationId:"org"),item=try publicationTestItem(),preview=publicationTestPreview()
        PublicationTestURLProtocol.handler={ request in
            XCTAssertEqual(request.httpMethod,"POST");XCTAssertEqual(request.value(forHTTPHeaderField:"X-Organization-Id"),"org")
            XCTAssertEqual(request.cachePolicy,.reloadIgnoringLocalCacheData);XCTAssertFalse(request.httpShouldHandleCookies)
            for name in ["X-Branch-Id","X-Activity-Id","X-Resource-Id","X-Field-Id","Cookie"] { XCTAssertNil(request.value(forHTTPHeaderField:name)) }
            if request.url?.path.hasSuffix("publication-previews")==true {
                XCTAssertNil(request.value(forHTTPHeaderField:"Idempotency-Key"));return (200,try JSONEncoder().encode(preview),self.headers)
            }
            XCTAssertEqual(request.url?.path,"/api/v1/admin/catalog/control/items/item_001/publication-confirmations")
            XCTAssertEqual(request.value(forHTTPHeaderField:"Idempotency-Key"),publicationTestKey)
            return (200,try JSONEncoder().encode(publicationTestReceipt(preview,key:publicationTestKey)),self.headers)
        }
        let client=remote(store,org);_ = try await client.preview(organizationId:"org",item:item,proposal:publicationTestProposal())
        _ = try await client.confirm(organizationId:"org",itemId:item.id,preview:preview,key:publicationTestKey)
    }
    func testNetworkRejectsMalformedMissingNoStoreAndRedirects() async {
        let store=InMemoryAuthTokenStore(tokens:tokens()),org=InMemoryOrganizationSelectionStore(selectedOrganizationId:"org"),preview=publicationTestPreview()
        for (status,headers) in [(200,self.headers),(200,["Content-Type":"application/json"]),(307,["Location":"https://other.example.invalid"]),(403,self.headers)] {
            var count=0;PublicationTestURLProtocol.handler={ _ in count+=1;return (status,Data("{}".utf8),headers) }
            do { _ = try await remote(store,org).confirm(organizationId:"org",itemId:"item_001",preview:preview,key:publicationTestKey);XCTFail("Unverified confirmation") } catch {}
            XCTAssertEqual(count,1)
        }
    }
    func testNetworkDiscardsResponseWhenSessionChanges() async {
        let store=InMemoryAuthTokenStore(tokens:tokens()),org=InMemoryOrganizationSelectionStore(selectedOrganizationId:"org"),preview=publicationTestPreview()
        PublicationTestURLProtocol.handler={ _ in try store.saveTokens(self.tokens(session:"replacement"));return (200,try JSONEncoder().encode(publicationTestReceipt(preview,key:publicationTestKey)),self.headers) }
        do { _ = try await remote(store,org).confirm(organizationId:"org",itemId:"item_001",preview:preview,key:publicationTestKey);XCTFail("Changed context") }
        catch { if case AdminCatalogPublicationError.contextChanged=error {} else { XCTFail("Wrong failure") } }
    }
}

// E341 reviewed operational retirement
import Foundation
import XCTest
@testable import Nexo_Admin

private let archiveTestKey="00000000-0000-4000-8000-000000000001"
private func archiveTestTime(_ seconds:TimeInterval=240)->String {
    let f=ISO8601DateFormatter();f.formatOptions=[.withInternetDateTime,.withFractionalSeconds]
    return f.string(from:Date().addingTimeInterval(seconds)).replacingOccurrences(of:"Z",with:"000Z")
}
private func archiveTestItem(status:String="ACTIVE",source:String="ADOPTED",effective:Bool=true,branch:String?="branch",branchName:String?="Sucursal",type:String="SERVICE") throws -> AdminCatalogControlItem {
    var object=try XCTUnwrap(JSONSerialization.jsonObject(with:catalogSample()) as? [String:Any])
    var rows=try XCTUnwrap(object["items"] as? [[String:Any]])
    rows[0]["priceAmount"]="7.250000";rows[0]["status"]=status;rows[0]["sourceType"]=source;rows[0]["type"]=type;rows[0]["visibility"]="PRIVATE"
    rows[0]["templateReference"]=source=="ADOPTED" ? archiveTestKey : nil;rows[0]["branchId"]=branch;rows[0]["branchName"]=branchName;rows[0]["activityId"]="activity";rows[0]["effectiveNow"]=effective
    rows[0]["localName"]="Producto 1";object["items"]=rows
    return try JSONDecoder().decode(AdminCatalogControlPage.self,from:JSONSerialization.data(withJSONObject:object)).items[0]
}
private func archiveTestProposal()->AdminCatalogArchiveProposal { .init(expectedVersion:1,reason:"Reviewed archive") }
private func archiveTestPreview(expiry:String?=nil)->AdminCatalogArchivePreview {
    .init(schemaVersion:1,organizationId:"org",previewId:archiveTestKey,previewHash:String(repeating:"a",count:64),expiresAt:expiry ?? archiveTestTime(),
          candidate:.init(itemId:"item_001",name:"Producto 1",expectedVersion:1,nextVersion:2,branchId:"branch",branchName:"Sucursal",activityId:"activity",amount:"7.250000",currency:"USD",reason:"Reviewed archive",previousStatus:"ACTIVE",status:"ARCHIVED",visibility:"PRIVATE",effectiveMode:"ON_CONFIRMATION",sourceHash:String(repeating:"b",count:64),scopeHash:String(repeating:"c",count:64)),archived:false)
}
private func archiveTestReceipt(_ preview:AdminCatalogArchivePreview,key:String)->AdminCatalogArchiveReceipt {
    .init(schemaVersion:1,organizationId:"org",itemId:preview.candidate.itemId,previewId:preview.previewId,previewHash:preview.previewHash,requestKey:key,
          commandId:archiveTestKey,auditId:archiveTestKey,catalogRevision:"archive:1:"+String(repeating:"a",count:32),catalogRevisionId:archiveTestKey,
          previousVersion:1,version:2,candidate:preview.candidate,effectiveAt:archiveTestTime(-1),archived:true)
}
@MainActor private final class ArchiveTestRepository:AdminCatalogArchiveRepository {
    var current="org|actor|session";var keys:[String]=[];var previewCalls=0
    var failure:AdminCatalogArchiveError?;var delayed=false;var pending:CheckedContinuation<AdminCatalogArchivePreview,Error>?
    var value=archiveTestPreview()
    func context(organizationId:String) throws -> String { current }
    func preview(organizationId:String,item:AdminCatalogControlItem,proposal:AdminCatalogArchiveProposal) async throws -> AdminCatalogArchivePreview {
        previewCalls+=1
        if delayed { return try await withCheckedThrowingContinuation { pending=$0 } }
        if let failure { throw failure };return value
    }
    func confirm(organizationId:String,itemId:String,preview:AdminCatalogArchivePreview,key:String) async throws -> AdminCatalogArchiveReceipt {
        keys.append(key);if let failure { throw failure };return archiveTestReceipt(preview,key:key)
    }
}
private final class ArchiveTestURLProtocol:URLProtocol,@unchecked Sendable {
    @MainActor static var handler:((URLRequest)throws->(Int,Data,[String:String]))?
    override class func canInit(with request:URLRequest)->Bool { true }
    override class func canonicalRequest(for request:URLRequest)->URLRequest { request }
    override func startLoading() {
        Task { @MainActor in
            do {
                let (status,body,headers)=try XCTUnwrap(Self.handler)(request)
                let response=try XCTUnwrap(HTTPURLResponse(url:XCTUnwrap(request.url),statusCode:status,httpVersion:"HTTP/1.1",headerFields:headers))
                client?.urlProtocol(self,didReceive:response,cacheStoragePolicy:.notAllowed);client?.urlProtocol(self,didLoad:body);client?.urlProtocolDidFinishLoading(self)
            } catch { client?.urlProtocol(self,didFailWithError:error) }
        }
    }
    override func stopLoading() {}
}
@MainActor final class AdminCatalogArchiveTests:XCTestCase {
    private func altered<T:Codable>(_ object:T,_ key:String,_ value:Any)throws->T {
        var data=try XCTUnwrap(JSONSerialization.jsonObject(with:JSONEncoder().encode(object)) as? [String:Any]);data[key]=value
        return try JSONDecoder().decode(T.self,from:JSONSerialization.data(withJSONObject:data))
    }
    func testReasonAndVersionValidationRejectsInvalidProposal() {
        for reason in ["","ab","a\nb",String(repeating:"a",count:2049)] {
            XCTAssertThrowsError(try AdminCatalogArchiveProposal(expectedVersion:1,reason:reason).validate())
        }
        XCTAssertThrowsError(try AdminCatalogArchiveProposal(expectedVersion:Int.max,reason:"test").validate())
    }
    func testPreviewIsBoundToOrganizationVersionAndAmounts() throws {
        let preview=archiveTestPreview();let item=try archiveTestItem();let proposal=archiveTestProposal()
        try preview.validate(organization:"org",item:item,proposal:proposal)
        XCTAssertThrowsError(try preview.validate(organization:"other",item:item,proposal:proposal))
        XCTAssertThrowsError(try preview.validate(organization:"org",item:item,proposal:.init(expectedVersion:2,reason:"Reviewed archive")))
        XCTAssertThrowsError(try preview.validate(organization:"org",item:item,proposal:.init(expectedVersion:1,reason:"Different reason")))
    }
    func testPreviewRejectsAppliedUnknownSchemaAndInvalidExpiry() throws {
        let item=try archiveTestItem(),proposal=archiveTestProposal()
        for (key,value) in [("schemaVersion",2 as Any),("archived",true),("previewHash","bad"),("expiresAt",archiveTestTime(-60)),("expiresAt",archiveTestTime(900))] {
            XCTAssertThrowsError(try altered(archiveTestPreview(),key,value).validate(organization:"org",item:item,proposal:proposal))
        }
    }
    func testReceiptMustMatchKeyPreviewArchiveVersionAndCanonicalReferences() throws {
        let preview=archiveTestPreview();let receipt=archiveTestReceipt(preview,key:archiveTestKey)
        try receipt.validate(organization:"org",preview:preview,key:archiveTestKey)
        for (key,value) in [("requestKey",UUID().uuidString.lowercased() as Any),("version",3),("archived",false),("auditId","bad"),("catalogRevision","bad")] {
            XCTAssertThrowsError(try altered(receipt,key,value).validate(organization:"org",preview:preview,key:archiveTestKey))
        }
    }
    func testSuccessfulReviewAndConfirmationShowsVerifiedReceipt() async throws {
        let r=ArchiveTestRepository()
        let model=AdminCatalogArchiveViewModel(repository:r,attempts:AdminCatalogArchiveAttempts()),item=try archiveTestItem()
        await model.prepare(organization:"org",item:item,reason:"Reviewed archive")
        XCTAssertEqual(model.phase,.review);XCTAssertNotNil(model.preview);XCTAssertNil(model.receipt)
        await model.confirm(organization:"org",item:item);XCTAssertEqual(model.phase,.receipt);XCTAssertNotNil(model.receipt);XCTAssertEqual(r.keys.count,1)
    }
    func testLostResponseRetriesSameKeyWithoutRepreparing() async throws {
        let r=ArchiveTestRepository(),item=try archiveTestItem();let model=AdminCatalogArchiveViewModel(repository:r,attempts:AdminCatalogArchiveAttempts())
        await model.prepare(organization:"org",item:item,reason:"Reviewed archive")
        r.failure = .unavailable;await model.confirm(organization:"org",item:item)
        XCTAssertEqual(model.phase,.uncertain);XCTAssertNil(model.receipt)
        await model.prepare(organization:"org",item:item,reason:"different");model.edit()
        XCTAssertEqual(r.previewCalls,1);XCTAssertEqual(model.phase,.uncertain)
        r.failure=nil;await model.confirm(organization:"org",item:item)
        XCTAssertEqual(model.phase,.receipt);XCTAssertEqual(r.keys.count,2);XCTAssertEqual(r.keys.first,r.keys.last)
    }
    func testPendingAttemptSurvivesViewRecreationWithinSession() async throws {
        let r=ArchiveTestRepository(),item=try archiveTestItem(),attempts=AdminCatalogArchiveAttempts()
        let first=AdminCatalogArchiveViewModel(repository:r,attempts:attempts)
        await first.prepare(organization:"org",item:item,reason:"Reviewed archive")
        r.failure = .unavailable;await first.confirm(organization:"org",item:item)
        let second=AdminCatalogArchiveViewModel(repository:r,attempts:attempts);second.restore(organization:"org",item:item)
        XCTAssertEqual(second.phase,.uncertain);XCTAssertEqual(first.key,second.key)
        r.failure=nil;await second.confirm(organization:"org",item:item);XCTAssertEqual(second.phase,.receipt);XCTAssertTrue(attempts.values.isEmpty)
    }
    func testKnownConflictClearsProposalAndRequiresRefresh() async throws {
        let r=ArchiveTestRepository(),item=try archiveTestItem();let model=AdminCatalogArchiveViewModel(repository:r,attempts:AdminCatalogArchiveAttempts())
        await model.prepare(organization:"org",item:item,reason:"Reviewed archive")
        r.failure = .rejected(409);await model.confirm(organization:"org",item:item)
        XCTAssertEqual(model.phase,.blocked);XCTAssertNil(model.preview);XCTAssertNil(model.key);XCTAssertNil(model.receipt)
    }
    func testUnverifiedServerResponseKeepsSameAttempt() async throws {
        let r=ArchiveTestRepository(),item=try archiveTestItem();let model=AdminCatalogArchiveViewModel(repository:r,attempts:AdminCatalogArchiveAttempts())
        await model.prepare(organization:"org",item:item,reason:"Reviewed archive");let key=model.key
        r.failure = .invalidResponse;await model.confirm(organization:"org",item:item)
        XCTAssertEqual(model.phase,.uncertain);XCTAssertEqual(model.key,key);XCTAssertNil(model.receipt)
    }
    func testChangedSessionBeforeConfirmationPreventsDispatch() async throws {
        let r=ArchiveTestRepository(),item=try archiveTestItem();let model=AdminCatalogArchiveViewModel(repository:r,attempts:AdminCatalogArchiveAttempts())
        await model.prepare(organization:"org",item:item,reason:"Reviewed archive")
        r.current="org|actor|replacement";await model.confirm(organization:"org",item:item)
        XCTAssertEqual(model.phase,.blocked);XCTAssertTrue(r.keys.isEmpty);XCTAssertNil(model.preview)
    }
    func testLatePreviewCannotSurviveChangedContext() async throws {
        let r=ArchiveTestRepository(),item=try archiveTestItem();r.delayed=true
        let model=AdminCatalogArchiveViewModel(repository:r,attempts:AdminCatalogArchiveAttempts())
        let task=Task { await model.prepare(organization:"org",item:item,reason:"Reviewed archive") }
        for _ in 0..<1000 where r.pending==nil { await Task.yield() }
        XCTAssertNotNil(r.pending);r.current="other|actor|session"
        if let pending=r.pending { pending.resume(returning:r.value);r.pending=nil } else { r.delayed=false;task.cancel() }
        await task.value;XCTAssertEqual(model.phase,.blocked);XCTAssertNil(model.preview)
    }
    func testInvalidReasonNeverDispatchesPreview() async throws {
        let r=ArchiveTestRepository(),item=try archiveTestItem();let model=AdminCatalogArchiveViewModel(repository:r,attempts:AdminCatalogArchiveAttempts())
        for reason in ["","ab","a\nb"] { await model.prepare(organization:"org",item:item,reason:reason) }
        XCTAssertEqual(r.previewCalls,0);XCTAssertEqual(model.phase,.editing)
    }
    func testPublicOrActiveTargetAndWrongPriceRejected() throws {
        let c=archiveTestPreview().candidate
        for (field,value) in [("visibility","PUBLIC"),("status","ACTIVE"),("previousStatus","ARCHIVED"),("amount","7.25")] {
            XCTAssertThrowsError(try altered(c,field,value).validate())
        }
        let item=try archiveTestItem(),proposal=archiveTestProposal()
        let wrong=try altered(c,"amount","9.000000")
        var object=try XCTUnwrap(JSONSerialization.jsonObject(with:JSONEncoder().encode(archiveTestPreview())) as? [String:Any])
        object["candidate"]=try JSONSerialization.jsonObject(with:JSONEncoder().encode(wrong))
        let preview=try JSONDecoder().decode(AdminCatalogArchivePreview.self,from:JSONSerialization.data(withJSONObject:object))
        XCTAssertThrowsError(try preview.validate(organization:"org",item:item,proposal:proposal))
    }
    func testManualAndNonCurrentItemsCanBeRetiredFromAllOperationalStates() throws {
        for status in AdminCatalogArchiveWire.statuses {
            let item=try archiveTestItem(status:status,source:"MANUAL",effective:false)
            let candidate=try altered(archiveTestPreview().candidate,"previousStatus",status)
            let preview=try altered(archiveTestPreview(),"candidate",JSONSerialization.jsonObject(with:JSONEncoder().encode(candidate)))
            try preview.validate(organization:"org",item:item,proposal:archiveTestProposal())
        }
    }
    func testOrganizationWideItemAllowsNoBranchAndBindsPreviousStatus() throws {
        let item=try archiveTestItem(branch:nil,branchName:nil)
        var candidate=try altered(archiveTestPreview().candidate,"branchId",NSNull())
        XCTAssertThrowsError(try candidate.validate())
        candidate=try altered(candidate,"branchName",NSNull())
        let preview=try altered(archiveTestPreview(),"candidate",JSONSerialization.jsonObject(with:JSONEncoder().encode(candidate)))
        try preview.validate(organization:"org",item:item,proposal:archiveTestProposal())
        XCTAssertThrowsError(try preview.validate(organization:"org",item:archiveTestItem(status:"PAUSED",branch:nil,branchName:nil),proposal:archiveTestProposal()))
    }
    func testArchivedRemovedAndCompositeItemsNeverDispatchPreview() async throws {
        for (status,type) in [("ARCHIVED","SERVICE"),("REMOVED_FROM_ACCOUNT","PRODUCT"),("ACTIVE","PACKAGE"),("ACTIVE","KIT"),("ACTIVE","COMBO")] {
            let repository=ArchiveTestRepository()
            let model=AdminCatalogArchiveViewModel(repository:repository,attempts:AdminCatalogArchiveAttempts())
            await model.prepare(organization:"org",item:try archiveTestItem(status:status,type:type),reason:"Reviewed archive")
            XCTAssertEqual(repository.previewCalls,0);XCTAssertNil(model.preview)
        }
    }
    private func tokens(session:String="session")->SessionTokens {
        let end=ISO8601DateFormatter().string(from:Date().addingTimeInterval(3600))
        return SessionTokens(accessToken:UUID().uuidString,accessTokenExpiresAt:end,refreshToken:UUID().uuidString,refreshTokenExpiresAt:end,sessionId:session,userId:"actor",mustChangePassword:false)
    }
    private func remote(_ store:InMemoryAuthTokenStore,_ org:InMemoryOrganizationSelectionStore)->RemoteAdminCatalogArchiveRepository {
        .init(baseURL:URL(string:"https://nexo.example.invalid")!,tokenStore:store,organizationStore:org,protocolClasses:[ArchiveTestURLProtocol.self])
    }
    private let headers=["Content-Type":"application/json","Cache-Control":"no-store"]
    func testNetworkUsesExactPathsKeyScopeAndNoCookies() async throws {
        let store=InMemoryAuthTokenStore(tokens:tokens()),org=InMemoryOrganizationSelectionStore(selectedOrganizationId:"org"),item=try archiveTestItem(),preview=archiveTestPreview()
        ArchiveTestURLProtocol.handler={ request in
            XCTAssertEqual(request.httpMethod,"POST");XCTAssertEqual(request.value(forHTTPHeaderField:"X-Organization-Id"),"org")
            XCTAssertEqual(request.cachePolicy,.reloadIgnoringLocalCacheData);XCTAssertFalse(request.httpShouldHandleCookies)
            for name in ["X-Branch-Id","X-Activity-Id","X-Resource-Id","X-Field-Id","Cookie"] { XCTAssertNil(request.value(forHTTPHeaderField:name)) }
            if request.url?.path.hasSuffix("archive-previews")==true {
                XCTAssertNil(request.value(forHTTPHeaderField:"Idempotency-Key"));return (200,try JSONEncoder().encode(preview),self.headers)
            }
            XCTAssertEqual(request.url?.path,"/api/v1/admin/catalog/control/items/item_001/archive-confirmations")
            XCTAssertEqual(request.value(forHTTPHeaderField:"Idempotency-Key"),archiveTestKey)
            return (200,try JSONEncoder().encode(archiveTestReceipt(preview,key:archiveTestKey)),self.headers)
        }
        let client=remote(store,org);_ = try await client.preview(organizationId:"org",item:item,proposal:archiveTestProposal())
        _ = try await client.confirm(organizationId:"org",itemId:item.id,preview:preview,key:archiveTestKey)
    }
    func testNetworkRejectsMalformedMissingNoStoreAndRedirects() async {
        let store=InMemoryAuthTokenStore(tokens:tokens()),org=InMemoryOrganizationSelectionStore(selectedOrganizationId:"org"),preview=archiveTestPreview()
        for (status,headers) in [(200,self.headers),(200,["Content-Type":"application/json"]),(307,["Location":"https://other.example.invalid"]),(403,self.headers)] {
            var count=0;ArchiveTestURLProtocol.handler={ _ in count+=1;return (status,Data("{}".utf8),headers) }
            do { _ = try await remote(store,org).confirm(organizationId:"org",itemId:"item_001",preview:preview,key:archiveTestKey);XCTFail("Unverified confirmation") } catch {}
            XCTAssertEqual(count,1)
        }
    }
    func testNetworkDiscardsResponseWhenSessionChanges() async {
        let store=InMemoryAuthTokenStore(tokens:tokens()),org=InMemoryOrganizationSelectionStore(selectedOrganizationId:"org"),preview=archiveTestPreview()
        ArchiveTestURLProtocol.handler={ _ in try store.saveTokens(self.tokens(session:"replacement"));return (200,try JSONEncoder().encode(archiveTestReceipt(preview,key:archiveTestKey)),self.headers) }
        do { _ = try await remote(store,org).confirm(organizationId:"org",itemId:"item_001",preview:preview,key:archiveTestKey);XCTFail("Changed context") }
        catch { if case AdminCatalogArchiveError.contextChanged=error {} else { XCTFail("Wrong failure") } }
    }
}

// Canonical category references and tenant usage
import Foundation
import XCTest
@testable import Nexo_Admin

private func categorySample(count:Int=1,more:Bool=false,start:Int=1) throws -> Data {
    let rows:[[String:Any]]=(start..<(start+count)).map { n in
        ["id":String(format:"category_%03d",n),"code":"CAT_\(n)","name":"Categoría \(n)","description":NSNull(),
         "status":"ACTIVE","version":1,"parentId":NSNull(),"ancestors":[],"hierarchyState":"VALID","activePath":true,
         "assignedItemCount":2,"updatedAt":"2026-11-09T20:00:00.123456Z"]
    }
    return try JSONSerialization.data(withJSONObject:["schemaVersion":1,"organizationId":"org","actorMembershipId":"member",
        "readOnly":true,"canMutate":false,"referenceScope":"PLATFORM","usageScope":"ORGANIZATION",
        "items":rows,"hasMore":more,"nextCursor":more ? (rows.last?["id"] ?? NSNull()) : NSNull()])
}
@MainActor private final class CategoryTestRepository:AdminCatalogCategoryRepository {
    var current="org|user|session";var data=try! categorySample();var failure:AdminCatalogControlError?
    var delayed=false;var pending:[CheckedContinuation<AdminCatalogCategoryPage,Error>]=[]
    func context(organizationId:String) throws -> String { current }
    func read(organizationId:String,item:String?,query:String,after:String?) async throws -> AdminCatalogCategoryPage {
        if let failure { throw failure }
        if delayed { return try await withCheckedThrowingContinuation { pending.append($0) } }
        return try JSONDecoder().decode(AdminCatalogCategoryPage.self,from:data)
    }
}
@MainActor final class AdminCatalogCategoryTests:XCTestCase {
    private func page(_ data:Data) throws -> AdminCatalogCategoryPage { try JSONDecoder().decode(AdminCatalogCategoryPage.self,from:data) }
    private func changed(_ key:String,_ value:Any) throws -> AdminCatalogCategoryPage {
        var object=try XCTUnwrap(JSONSerialization.jsonObject(with:categorySample()) as? [String:Any]);object[key]=value
        return try page(JSONSerialization.data(withJSONObject:object))
    }
    private func category(_ changes:[String:Any]) throws -> AdminCatalogCategory {
        var object=try XCTUnwrap(JSONSerialization.jsonObject(with:categorySample()) as? [String:Any])
        var rows=try XCTUnwrap(object["items"] as? [[String:Any]])
        for (key,value) in changes { rows[0][key]=value };object["items"]=rows
        return try page(JSONSerialization.data(withJSONObject:object)).items[0]
    }
    func testCanonicalCategoryAndTenantCountDecode() throws {
        let p=try page(categorySample());try p.validate(organization:"org")
        XCTAssertEqual(p.items[0].name,"Categoría 1");XCTAssertEqual(p.items[0].assignedItemCount,2);XCTAssertTrue(p.items[0].activePath)
    }
    func testReadOnlyAndReferenceScopesMustBeExact() throws {
        for (key,value) in [("schemaVersion",2 as Any),("readOnly",false),("canMutate",true),("referenceScope","ORGANIZATION"),("usageScope","PLATFORM")] {
            XCTAssertThrowsError(try changed(key,value).validate(organization:"org"))
        }
    }
    func testForeignOrganizationAndWrongDetailRejected() throws {
        XCTAssertThrowsError(try page(categorySample()).validate(organization:"other"))
        XCTAssertThrowsError(try page(categorySample()).validate(organization:"org",item:"category_other"))
    }
    func testPaginationRequiresFullPageAndLastCursor() throws {
        try page(categorySample(count:25,more:true)).validate(organization:"org")
        XCTAssertThrowsError(try page(categorySample(count:24,more:true)).validate(organization:"org"))
        XCTAssertThrowsError(try page(categorySample(count:26)).validate(organization:"org"))
        XCTAssertThrowsError(try changed("nextCursor","category_999").validate(organization:"org"))
    }
    func testDuplicateUnorderedAndRepeatedCursorRejected() throws {
        let rows=try XCTUnwrap(JSONSerialization.jsonObject(with:categorySample(count:2)) as? [String:Any])["items"] as! [[String:Any]]
        XCTAssertThrowsError(try changed("items",[rows[0],rows[0]]).validate(organization:"org"))
        XCTAssertThrowsError(try changed("items",Array(rows.reversed())).validate(organization:"org"))
        XCTAssertThrowsError(try page(categorySample()).validate(organization:"org",after:"category_001"))
    }
    func testInvalidCountsVersionsDatesAndStatusRejected() throws {
        for (key,value) in [("assignedItemCount",-1 as Any),("version",0),("updatedAt","bad"),("status","DELETED"),("id","has space"),("hierarchyState","UNKNOWN")] {
            XCTAssertThrowsError(try category([key:value]).validate())
        }
    }
    func testParentChainAndInactiveAncestorAreVerified() throws {
        let parent:[String:Any]=["id":"parent","name":"Superior","status":"PAUSED","parentId":NSNull(),"version":1]
        try category(["parentId":"parent","ancestors":[parent],"activePath":false]).validate()
        XCTAssertThrowsError(try category(["parentId":"parent","ancestors":[parent],"activePath":true]).validate())
        XCTAssertThrowsError(try category(["parentId":"other","ancestors":[parent],"activePath":false]).validate())
        XCTAssertThrowsError(try category(["parentId":"parent","ancestors":[],"activePath":true]).validate())
    }
    func testCycleExplainedWithoutClaimingActiveHierarchy() throws {
        let parent:[String:Any]=["id":"parent","name":"Superior","status":"ACTIVE","parentId":"category_001","version":1]
        try category(["parentId":"parent","ancestors":[parent],"hierarchyState":"CYCLE","activePath":false]).validate()
        XCTAssertThrowsError(try category(["parentId":"parent","ancestors":[parent],"hierarchyState":"CYCLE","activePath":true]).validate())
        XCTAssertThrowsError(try category(["hierarchyState":"CYCLE","activePath":false]).validate())
    }
    func testDepthLimitRequiresSixteenLinkedAncestors() throws {
        let chain:[[String:Any]]=(1...16).map { n in ["id":"parent_\(n)","name":"Superior","status":"ACTIVE","parentId":"parent_\(n+1)","version":1] }
        try category(["parentId":"parent_1","ancestors":chain,"hierarchyState":"DEPTH_LIMIT","activePath":false]).validate()
        XCTAssertThrowsError(try category(["parentId":"parent_1","ancestors":Array(chain.prefix(15)),"hierarchyState":"DEPTH_LIMIT","activePath":false]).validate())
    }
    func testArchivedCategoryRemainsVisibleWithInactivePath() throws {
        let value=try category(["status":"ARCHIVED","activePath":false]);try value.validate();XCTAssertEqual(value.statusTitle,"Archivada")
        XCTAssertThrowsError(try category(["status":"ARCHIVED","activePath":true]).validate())
    }
    func testDeniedReadClearsPreviousData() async {
        let r=CategoryTestRepository()
        let model=AdminCatalogCategoryViewModel(repository:r);await model.load(organization:"org");XCTAssertTrue(model.verified)
        r.failure = .rejected(403);await model.load(organization:"org");XCTAssertTrue(model.items.isEmpty);XCTAssertFalse(model.verified);XCTAssertNotNil(model.message)
    }
    func testVerifiedPagesAppend() async throws {
        let r=CategoryTestRepository();r.data=try categorySample(count:25,more:true);let model=AdminCatalogCategoryViewModel(repository:r)
        await model.load(organization:"org");r.data=try categorySample(start:26)
        await model.load(organization:"org",more:true);XCTAssertEqual(model.items.count,26);XCTAssertNil(model.nextCursor)
    }
    func testChangedContextBlocksPaginationAndClearsRows() async throws {
        let r=CategoryTestRepository();r.data=try categorySample(count:25,more:true);let model=AdminCatalogCategoryViewModel(repository:r)
        await model.load(organization:"org");r.current="other|user|session"
        await model.load(organization:"org",more:true);XCTAssertTrue(model.items.isEmpty);XCTAssertFalse(model.verified)
    }
    func testChangedSearchCannotReuseCursor() async throws {
        let r=CategoryTestRepository();r.data=try categorySample(count:25,more:true);let model=AdminCatalogCategoryViewModel(repository:r)
        await model.load(organization:"org",query:"first");await model.load(organization:"org",query:"second",more:true)
        XCTAssertTrue(model.items.isEmpty);XCTAssertFalse(model.verified)
    }
    func testChangedMembershipCannotAppend() async throws {
        let r=CategoryTestRepository();r.data=try categorySample(count:25,more:true);let model=AdminCatalogCategoryViewModel(repository:r)
        await model.load(organization:"org")
        var object=try XCTUnwrap(JSONSerialization.jsonObject(with:categorySample(start:26)) as? [String:Any]);object["actorMembershipId"]="replacement"
        r.data=try JSONSerialization.data(withJSONObject:object);await model.load(organization:"org",more:true)
        XCTAssertTrue(model.items.isEmpty);XCTAssertFalse(model.verified)
    }
    func testLateResponseCannotRestoreInvalidatedView() async throws {
        let r=CategoryTestRepository();r.delayed=true;let model=AdminCatalogCategoryViewModel(repository:r)
        let task=Task { await model.load(organization:"org") }
        for _ in 0..<1000 where r.pending.isEmpty { await Task.yield() }
        XCTAssertEqual(r.pending.count,1);model.invalidate()
        if !r.pending.isEmpty { r.pending.removeFirst().resume(returning:try page(categorySample())) } else { r.delayed=false;task.cancel() }
        await task.value;XCTAssertTrue(model.items.isEmpty);XCTAssertFalse(model.verified)
    }
    func testNetworkUsesCategoryGetAndOrganizationOnly() async throws {
        let store=InMemoryAuthTokenStore(tokens:tokens()),org=InMemoryOrganizationSelectionStore(selectedOrganizationId:"org")
        CategoryTestURLProtocol.handler={ request in
            XCTAssertEqual(request.httpMethod,"GET");XCTAssertNil(request.httpBody);XCTAssertEqual(request.url?.path,"/api/v1/admin/catalog/control/categories")
            XCTAssertEqual(request.value(forHTTPHeaderField:"X-Organization-Id"),"org");XCTAssertFalse(request.httpShouldHandleCookies)
            for name in ["Idempotency-Key","X-Branch-Id","X-Activity-Id","Cookie"] { XCTAssertNil(request.value(forHTTPHeaderField:name)) }
            return (200,try categorySample(),["Content-Type":"application/json","Cache-Control":"no-store"])
        }
        defer { CategoryTestURLProtocol.handler=nil }
        let value=try await remote(store,org).read(organizationId:"org",item:nil,query:"pan & arroz",after:nil);XCTAssertEqual(value.items.count,1)
    }
    func testNetworkRejectsCachingAndWrongScope() async throws {
        let store=InMemoryAuthTokenStore(tokens:tokens()),org=InMemoryOrganizationSelectionStore(selectedOrganizationId:"org")
        CategoryTestURLProtocol.handler={ _ in (200,try categorySample(),["Content-Type":"application/json"]) }
        defer { CategoryTestURLProtocol.handler=nil }
        do { _=try await remote(store,org).read(organizationId:"org",item:nil,query:"",after:nil);XCTFail("Expected invalid response") } catch {}
        let other=InMemoryOrganizationSelectionStore(selectedOrganizationId:"other")
        do { _=try await remote(store,other).read(organizationId:"org",item:nil,query:"",after:nil);XCTFail("Expected changed context") } catch {}
    }
    private func tokens()->SessionTokens {
        let end=ISO8601DateFormatter().string(from:Date().addingTimeInterval(3600))
        return SessionTokens(accessToken:UUID().uuidString,accessTokenExpiresAt:end,refreshToken:UUID().uuidString,refreshTokenExpiresAt:end,sessionId:"session",userId:"actor",mustChangePassword:false)
    }
    private func remote(_ store:InMemoryAuthTokenStore,_ org:InMemoryOrganizationSelectionStore)->RemoteAdminCatalogCategoryRepository {
        .init(baseURL:URL(string:"https://nexo.example.invalid")!,tokenStore:store,organizationStore:org,protocolClasses:[CategoryTestURLProtocol.self])
    }
}
private final class CategoryTestURLProtocol:URLProtocol,@unchecked Sendable {
    @MainActor static var handler:((URLRequest)throws->(Int,Data,[String:String]))?
    override class func canInit(with request:URLRequest)->Bool { true }
    override class func canonicalRequest(for request:URLRequest)->URLRequest { request }
    override func startLoading() {
        Task { @MainActor in
            do {
                let (status,body,headers)=try XCTUnwrap(Self.handler)(request)
                let response=try XCTUnwrap(HTTPURLResponse(url:XCTUnwrap(request.url),statusCode:status,httpVersion:"HTTP/1.1",headerFields:headers))
                client?.urlProtocol(self,didReceive:response,cacheStoragePolicy:.notAllowed);client?.urlProtocol(self,didLoad:body);client?.urlProtocolDidFinishLoading(self)
            } catch { client?.urlProtocol(self,didFailWithError:error) }
        }
    }
    override func stopLoading() {}
}

// Reviewed category assignment for simple manual items
import Foundation
import XCTest
@testable import Nexo_Admin

private let classificationTestKey="00000000-0000-4000-8000-000000000001"
private func classificationTestTime(_ seconds:TimeInterval=240)->String {
    let f=ISO8601DateFormatter();f.formatOptions=[.withInternetDateTime,.withFractionalSeconds]
    return f.string(from:Date().addingTimeInterval(seconds)).replacingOccurrences(of:"Z",with:"000Z")
}
private func classificationTestItem(status:String="ACTIVE",source:String="MANUAL",effective:Bool=true,branch:String?="branch",branchName:String?="Sucursal",type:String="SERVICE") throws -> AdminCatalogControlItem {
    var object=try XCTUnwrap(JSONSerialization.jsonObject(with:catalogSample()) as? [String:Any])
    var rows=try XCTUnwrap(object["items"] as? [[String:Any]])
    rows[0]["priceAmount"]="7.250000";rows[0]["status"]=status;rows[0]["sourceType"]=source;rows[0]["type"]=type;rows[0]["visibility"]="PRIVATE"
    rows[0]["globalCatalogId"]=nil;rows[0]["templateReference"]=source=="ADOPTED" ? classificationTestKey : nil;rows[0]["branchId"]=branch;rows[0]["branchName"]=branchName;rows[0]["activityId"]="activity";rows[0]["effectiveNow"]=effective
    rows[0]["localName"]="Producto 1";object["items"]=rows
    return try JSONDecoder().decode(AdminCatalogControlPage.self,from:JSONSerialization.data(withJSONObject:object)).items[0]
}
private func classificationTestCategory()->AdminCatalogCategory {
    .init(id:"category_new",code:"NEW",name:"Nueva",description:nil,status:"ACTIVE",version:1,parentId:nil,ancestors:[],hierarchyState:"VALID",activePath:true,assignedItemCount:0,updatedAt:classificationTestTime(-1))
}
private func classificationTestProposal()->AdminCatalogClassificationProposal { .init(expectedVersion:1,categoryId:"category_new",categoryVersion:1,reason:"Reviewed classification") }
private func classificationTestPreview(expiry:String?=nil)->AdminCatalogClassificationPreview {
    .init(schemaVersion:1,organizationId:"org",previewId:classificationTestKey,previewHash:String(repeating:"a",count:64),expiresAt:expiry ?? classificationTestTime(),
          candidate:.init(itemId:"item_001",name:"Producto 1",expectedVersion:1,nextVersion:2,branchId:"branch",branchName:"Sucursal",activityId:"activity",amount:"7.250000",currency:"USD",reason:"Reviewed classification",status:"ACTIVE",visibility:"PRIVATE",effectiveMode:"ON_CONFIRMATION",sourceHash:String(repeating:"b",count:64),scopeHash:String(repeating:"c",count:64),categoryHash:String(repeating:"d",count:64),previousCategory:.init(id:"category_old",code:"OLD",name:"Anterior",status:"ACTIVE",version:1),category:.init(id:"category_new",code:"NEW",name:"Nueva",status:"ACTIVE",version:1),categoryPath:[.init(id:"category_new",code:"NEW",name:"Nueva",status:"ACTIVE",version:1)]),assigned:false)
}
private func classificationTestReceipt(_ preview:AdminCatalogClassificationPreview,key:String)->AdminCatalogClassificationReceipt {
    .init(schemaVersion:1,organizationId:"org",itemId:preview.candidate.itemId,previewId:preview.previewId,previewHash:preview.previewHash,requestKey:key,
          commandId:classificationTestKey,auditId:classificationTestKey,catalogRevision:"category:1:"+String(repeating:"a",count:32),catalogRevisionId:classificationTestKey,
          previousVersion:1,version:2,candidate:preview.candidate,effectiveAt:classificationTestTime(-1),assigned:true)
}
@MainActor private final class ClassificationTestRepository:AdminCatalogClassificationRepository {
    var current="org|actor|session";var keys:[String]=[];var previewCalls=0
    var failure:AdminCatalogClassificationError?;var delayed=false;var pending:CheckedContinuation<AdminCatalogClassificationPreview,Error>?
    var value=classificationTestPreview()
    func context(organizationId:String) throws -> String { current }
    func preview(organizationId:String,item:AdminCatalogControlItem,proposal:AdminCatalogClassificationProposal) async throws -> AdminCatalogClassificationPreview {
        previewCalls+=1
        if delayed { return try await withCheckedThrowingContinuation { pending=$0 } }
        if let failure { throw failure };return value
    }
    func confirm(organizationId:String,itemId:String,preview:AdminCatalogClassificationPreview,key:String) async throws -> AdminCatalogClassificationReceipt {
        keys.append(key);if let failure { throw failure };return classificationTestReceipt(preview,key:key)
    }
}
private final class ClassificationTestURLProtocol:URLProtocol,@unchecked Sendable {
    @MainActor static var handler:((URLRequest)throws->(Int,Data,[String:String]))?
    override class func canInit(with request:URLRequest)->Bool { true }
    override class func canonicalRequest(for request:URLRequest)->URLRequest { request }
    override func startLoading() {
        Task { @MainActor in
            do {
                let (status,body,headers)=try XCTUnwrap(Self.handler)(request)
                let response=try XCTUnwrap(HTTPURLResponse(url:XCTUnwrap(request.url),statusCode:status,httpVersion:"HTTP/1.1",headerFields:headers))
                client?.urlProtocol(self,didReceive:response,cacheStoragePolicy:.notAllowed);client?.urlProtocol(self,didLoad:body);client?.urlProtocolDidFinishLoading(self)
            } catch { client?.urlProtocol(self,didFailWithError:error) }
        }
    }
    override func stopLoading() {}
}
@MainActor final class AdminCatalogClassificationTests:XCTestCase {
    private func altered<T:Codable>(_ object:T,_ key:String,_ value:Any)throws->T {
        var data=try XCTUnwrap(JSONSerialization.jsonObject(with:JSONEncoder().encode(object)) as? [String:Any]);data[key]=value
        return try JSONDecoder().decode(T.self,from:JSONSerialization.data(withJSONObject:data))
    }
    func testReasonAndVersionValidationRejectsInvalidProposal() {
        for reason in ["","ab","a\nb",String(repeating:"a",count:2049)] {
            XCTAssertThrowsError(try AdminCatalogClassificationProposal(expectedVersion:1,categoryId:"category_new",categoryVersion:1,reason:reason).validate())
        }
        XCTAssertThrowsError(try AdminCatalogClassificationProposal(expectedVersion:Int.max,categoryId:"category_new",categoryVersion:1,reason:"test").validate())
    }
    func testPreviewIsBoundToOrganizationVersionAndAmounts() throws {
        let preview=classificationTestPreview();let item=try classificationTestItem();let proposal=classificationTestProposal()
        try preview.validate(organization:"org",item:item,proposal:proposal)
        XCTAssertThrowsError(try preview.validate(organization:"other",item:item,proposal:proposal))
        XCTAssertThrowsError(try preview.validate(organization:"org",item:item,proposal:.init(expectedVersion:2,categoryId:"category_new",categoryVersion:1,reason:"Reviewed classification")))
        XCTAssertThrowsError(try preview.validate(organization:"org",item:item,proposal:.init(expectedVersion:1,categoryId:"category_new",categoryVersion:1,reason:"Different reason")))
    }
    func testPreviewRejectsAppliedUnknownSchemaAndInvalidExpiry() throws {
        let item=try classificationTestItem(),proposal=classificationTestProposal()
        for (key,value) in [("schemaVersion",2 as Any),("assigned",true),("previewHash","bad"),("expiresAt",classificationTestTime(-60)),("expiresAt",classificationTestTime(900))] {
            XCTAssertThrowsError(try altered(classificationTestPreview(),key,value).validate(organization:"org",item:item,proposal:proposal))
        }
    }
    func testReceiptMustMatchKeyPreviewClassificationVersionAndCanonicalReferences() throws {
        let preview=classificationTestPreview();let receipt=classificationTestReceipt(preview,key:classificationTestKey)
        try receipt.validate(organization:"org",preview:preview,key:classificationTestKey)
        for (key,value) in [("requestKey",UUID().uuidString.lowercased() as Any),("version",3),("assigned",false),("auditId","bad"),("catalogRevision","bad")] {
            XCTAssertThrowsError(try altered(receipt,key,value).validate(organization:"org",preview:preview,key:classificationTestKey))
        }
    }
    func testSuccessfulReviewAndConfirmationShowsVerifiedReceipt() async throws {
        let r=ClassificationTestRepository()
        let model=AdminCatalogClassificationViewModel(repository:r,attempts:AdminCatalogClassificationAttempts()),item=try classificationTestItem()
        await model.prepare(organization:"org",item:item,category:classificationTestCategory(),reason:"Reviewed classification")
        XCTAssertEqual(model.phase,.review);XCTAssertNotNil(model.preview);XCTAssertNil(model.receipt)
        await model.confirm(organization:"org",item:item);XCTAssertEqual(model.phase,.receipt);XCTAssertNotNil(model.receipt);XCTAssertEqual(r.keys.count,1)
    }
    func testLostResponseRetriesSameKeyWithoutRepreparing() async throws {
        let r=ClassificationTestRepository(),item=try classificationTestItem();let model=AdminCatalogClassificationViewModel(repository:r,attempts:AdminCatalogClassificationAttempts())
        await model.prepare(organization:"org",item:item,category:classificationTestCategory(),reason:"Reviewed classification")
        r.failure = .unavailable;await model.confirm(organization:"org",item:item)
        XCTAssertEqual(model.phase,.uncertain);XCTAssertNil(model.receipt)
        await model.prepare(organization:"org",item:item,category:classificationTestCategory(),reason:"different");model.edit()
        XCTAssertEqual(r.previewCalls,1);XCTAssertEqual(model.phase,.uncertain)
        r.failure=nil;await model.confirm(organization:"org",item:item)
        XCTAssertEqual(model.phase,.receipt);XCTAssertEqual(r.keys.count,2);XCTAssertEqual(r.keys.first,r.keys.last)
    }
    func testPendingAttemptSurvivesViewRecreationWithinSession() async throws {
        let r=ClassificationTestRepository(),item=try classificationTestItem(),attempts=AdminCatalogClassificationAttempts()
        let first=AdminCatalogClassificationViewModel(repository:r,attempts:attempts)
        await first.prepare(organization:"org",item:item,category:classificationTestCategory(),reason:"Reviewed classification")
        r.failure = .unavailable;await first.confirm(organization:"org",item:item)
        let second=AdminCatalogClassificationViewModel(repository:r,attempts:attempts);second.restore(organization:"org",item:item)
        XCTAssertEqual(second.phase,.uncertain);XCTAssertEqual(first.key,second.key)
        r.failure=nil;await second.confirm(organization:"org",item:item);XCTAssertEqual(second.phase,.receipt);XCTAssertTrue(attempts.values.isEmpty)
    }
    func testKnownConflictClearsProposalAndRequiresRefresh() async throws {
        let r=ClassificationTestRepository(),item=try classificationTestItem();let model=AdminCatalogClassificationViewModel(repository:r,attempts:AdminCatalogClassificationAttempts())
        await model.prepare(organization:"org",item:item,category:classificationTestCategory(),reason:"Reviewed classification")
        r.failure = .rejected(409);await model.confirm(organization:"org",item:item)
        XCTAssertEqual(model.phase,.blocked);XCTAssertNil(model.preview);XCTAssertNil(model.key);XCTAssertNil(model.receipt)
    }
    func testUnverifiedServerResponseKeepsSameAttempt() async throws {
        let r=ClassificationTestRepository(),item=try classificationTestItem();let model=AdminCatalogClassificationViewModel(repository:r,attempts:AdminCatalogClassificationAttempts())
        await model.prepare(organization:"org",item:item,category:classificationTestCategory(),reason:"Reviewed classification");let key=model.key
        r.failure = .invalidResponse;await model.confirm(organization:"org",item:item)
        XCTAssertEqual(model.phase,.uncertain);XCTAssertEqual(model.key,key);XCTAssertNil(model.receipt)
    }
    func testChangedSessionBeforeConfirmationPreventsDispatch() async throws {
        let r=ClassificationTestRepository(),item=try classificationTestItem();let model=AdminCatalogClassificationViewModel(repository:r,attempts:AdminCatalogClassificationAttempts())
        await model.prepare(organization:"org",item:item,category:classificationTestCategory(),reason:"Reviewed classification")
        r.current="org|actor|replacement";await model.confirm(organization:"org",item:item)
        XCTAssertEqual(model.phase,.blocked);XCTAssertTrue(r.keys.isEmpty);XCTAssertNil(model.preview)
    }
    func testLatePreviewCannotSurviveChangedContext() async throws {
        let r=ClassificationTestRepository(),item=try classificationTestItem();r.delayed=true
        let model=AdminCatalogClassificationViewModel(repository:r,attempts:AdminCatalogClassificationAttempts())
        let task=Task { await model.prepare(organization:"org",item:item,category:classificationTestCategory(),reason:"Reviewed classification") }
        for _ in 0..<1000 where r.pending==nil { await Task.yield() }
        XCTAssertNotNil(r.pending);r.current="other|actor|session"
        if let pending=r.pending { pending.resume(returning:r.value);r.pending=nil } else { r.delayed=false;task.cancel() }
        await task.value;XCTAssertEqual(model.phase,.blocked);XCTAssertNil(model.preview)
    }
    func testInvalidReasonNeverDispatchesPreview() async throws {
        let r=ClassificationTestRepository(),item=try classificationTestItem();let model=AdminCatalogClassificationViewModel(repository:r,attempts:AdminCatalogClassificationAttempts())
        for reason in ["","ab","a\nb"] { await model.prepare(organization:"org",item:item,category:classificationTestCategory(),reason:reason) }
        XCTAssertEqual(r.previewCalls,0);XCTAssertEqual(model.phase,.editing)
    }
    func testPublicArchivedTargetInvalidHashAndWrongPriceRejected() throws {
        let c=classificationTestPreview().candidate
        for (field,value) in [("visibility","PUBLIC"),("status","ARCHIVED"),("categoryHash","bad"),("amount","7.25")] {
            XCTAssertThrowsError(try altered(c,field,value).validate())
        }
        let item=try classificationTestItem(),proposal=classificationTestProposal()
        let wrong=try altered(c,"amount","9.000000")
        var object=try XCTUnwrap(JSONSerialization.jsonObject(with:JSONEncoder().encode(classificationTestPreview())) as? [String:Any])
        object["candidate"]=try JSONSerialization.jsonObject(with:JSONEncoder().encode(wrong))
        let preview=try JSONDecoder().decode(AdminCatalogClassificationPreview.self,from:JSONSerialization.data(withJSONObject:object))
        XCTAssertThrowsError(try preview.validate(organization:"org",item:item,proposal:proposal))
    }
    func testManualNonCurrentItemsKeepOperationalStatus() throws {
        for status in AdminCatalogClassificationWire.statuses {
            let item=try classificationTestItem(status:status,source:"MANUAL",effective:false)
            let candidate=try altered(classificationTestPreview().candidate,"status",status)
            let preview=try altered(classificationTestPreview(),"candidate",JSONSerialization.jsonObject(with:JSONEncoder().encode(candidate)))
            try preview.validate(organization:"org",item:item,proposal:classificationTestProposal())
        }
    }
    func testOrganizationWideItemAllowsNoBranchAndBindsCurrentStatus() throws {
        let item=try classificationTestItem(branch:nil,branchName:nil)
        var candidate=try altered(classificationTestPreview().candidate,"branchId",NSNull())
        XCTAssertThrowsError(try candidate.validate())
        candidate=try altered(candidate,"branchName",NSNull())
        let preview=try altered(classificationTestPreview(),"candidate",JSONSerialization.jsonObject(with:JSONEncoder().encode(candidate)))
        try preview.validate(organization:"org",item:item,proposal:classificationTestProposal())
        XCTAssertThrowsError(try preview.validate(organization:"org",item:classificationTestItem(status:"PAUSED",branch:nil,branchName:nil),proposal:classificationTestProposal()))
    }
    func testArchivedRemovedAndCompositeItemsNeverDispatchPreview() async throws {
        for (status,type) in [("ARCHIVED","SERVICE"),("REMOVED_FROM_ACCOUNT","PRODUCT"),("ACTIVE","PACKAGE"),("ACTIVE","KIT"),("ACTIVE","COMBO")] {
            let repository=ClassificationTestRepository()
            let model=AdminCatalogClassificationViewModel(repository:repository,attempts:AdminCatalogClassificationAttempts())
            await model.prepare(organization:"org",item:try classificationTestItem(status:status,type:type),category:classificationTestCategory(),reason:"Reviewed classification")
            XCTAssertEqual(repository.previewCalls,0);XCTAssertNil(model.preview)
        }
    }
    private func tokens(session:String="session")->SessionTokens {
        let end=ISO8601DateFormatter().string(from:Date().addingTimeInterval(3600))
        return SessionTokens(accessToken:UUID().uuidString,accessTokenExpiresAt:end,refreshToken:UUID().uuidString,refreshTokenExpiresAt:end,sessionId:session,userId:"actor",mustChangePassword:false)
    }
    private func remote(_ store:InMemoryAuthTokenStore,_ org:InMemoryOrganizationSelectionStore)->RemoteAdminCatalogClassificationRepository {
        .init(baseURL:URL(string:"https://nexo.example.invalid")!,tokenStore:store,organizationStore:org,protocolClasses:[ClassificationTestURLProtocol.self])
    }
    private let headers=["Content-Type":"application/json","Cache-Control":"no-store"]
    func testNetworkUsesExactPathsKeyScopeAndNoCookies() async throws {
        let store=InMemoryAuthTokenStore(tokens:tokens()),org=InMemoryOrganizationSelectionStore(selectedOrganizationId:"org"),item=try classificationTestItem(),preview=classificationTestPreview()
        ClassificationTestURLProtocol.handler={ request in
            XCTAssertEqual(request.httpMethod,"POST");XCTAssertEqual(request.value(forHTTPHeaderField:"X-Organization-Id"),"org")
            XCTAssertEqual(request.cachePolicy,.reloadIgnoringLocalCacheData);XCTAssertFalse(request.httpShouldHandleCookies)
            for name in ["X-Branch-Id","X-Activity-Id","X-Resource-Id","X-Field-Id","Cookie"] { XCTAssertNil(request.value(forHTTPHeaderField:name)) }
            if request.url?.path.hasSuffix("category-previews")==true {
                XCTAssertNil(request.value(forHTTPHeaderField:"Idempotency-Key"));return (200,try JSONEncoder().encode(preview),self.headers)
            }
            XCTAssertEqual(request.url?.path,"/api/v1/admin/catalog/control/items/item_001/category-confirmations")
            XCTAssertEqual(request.value(forHTTPHeaderField:"Idempotency-Key"),classificationTestKey)
            return (200,try JSONEncoder().encode(classificationTestReceipt(preview,key:classificationTestKey)),self.headers)
        }
        let client=remote(store,org);_ = try await client.preview(organizationId:"org",item:item,proposal:classificationTestProposal())
        _ = try await client.confirm(organizationId:"org",itemId:item.id,preview:preview,key:classificationTestKey)
    }
    func testNetworkRejectsMalformedMissingNoStoreAndRedirects() async {
        let store=InMemoryAuthTokenStore(tokens:tokens()),org=InMemoryOrganizationSelectionStore(selectedOrganizationId:"org"),preview=classificationTestPreview()
        for (status,headers) in [(200,self.headers),(200,["Content-Type":"application/json"]),(307,["Location":"https://other.example.invalid"]),(403,self.headers)] {
            var count=0;ClassificationTestURLProtocol.handler={ _ in count+=1;return (status,Data("{}".utf8),headers) }
            do { _ = try await remote(store,org).confirm(organizationId:"org",itemId:"item_001",preview:preview,key:classificationTestKey);XCTFail("Unverified confirmation") } catch {}
            XCTAssertEqual(count,1)
        }
    }
    func testNetworkDiscardsResponseWhenSessionChanges() async {
        let store=InMemoryAuthTokenStore(tokens:tokens()),org=InMemoryOrganizationSelectionStore(selectedOrganizationId:"org"),preview=classificationTestPreview()
        ClassificationTestURLProtocol.handler={ _ in try store.saveTokens(self.tokens(session:"replacement"));return (200,try JSONEncoder().encode(classificationTestReceipt(preview,key:classificationTestKey)),self.headers) }
        do { _ = try await remote(store,org).confirm(organizationId:"org",itemId:"item_001",preview:preview,key:classificationTestKey);XCTFail("Changed context") }
        catch { if case AdminCatalogClassificationError.contextChanged=error {} else { XCTFail("Wrong failure") } }
    }
    func testWrongCategoryAndVersionNeverAccepted() throws {
        let preview=classificationTestPreview(),item=try classificationTestItem()
        XCTAssertThrowsError(try preview.validate(organization:"org",item:item,proposal:.init(expectedVersion:1,categoryId:"other",categoryVersion:1,reason:"Reviewed classification")))
        XCTAssertThrowsError(try preview.validate(organization:"org",item:item,proposal:.init(expectedVersion:1,categoryId:"category_new",categoryVersion:2,reason:"Reviewed classification")))
    }
    func testInactiveOrCyclicCategoryNeverDispatches() async throws {
        let repository=ClassificationTestRepository(),item=try classificationTestItem()
        let model=AdminCatalogClassificationViewModel(repository:repository,attempts:AdminCatalogClassificationAttempts())
        for category in [try altered(classificationTestCategory(),"status","PAUSED"),try altered(classificationTestCategory(),"hierarchyState","CYCLE")] {
            await model.prepare(organization:"org",item:item,category:category,reason:"Reviewed classification")
        }
        XCTAssertEqual(repository.previewCalls,0);XCTAssertNil(model.preview)
    }
    func testAdoptedItemsAndTemplateReferencesNeverDispatch() async throws {
        let repository=ClassificationTestRepository()
        let model=AdminCatalogClassificationViewModel(repository:repository,attempts:AdminCatalogClassificationAttempts())
        await model.prepare(organization:"org",item:try classificationTestItem(source:"ADOPTED"),category:classificationTestCategory(),reason:"Reviewed classification")
        XCTAssertEqual(repository.previewCalls,0)
    }
    func testUncategorizedItemHasValidFirstAssignment() throws {
        let candidate=try altered(classificationTestPreview().candidate,"previousCategory",NSNull())
        try candidate.validate()
    }
    func testCandidateRejectsRepeatedInactiveAndMissingHierarchy() throws {
        let candidate=classificationTestPreview().candidate
        let node=try JSONSerialization.jsonObject(with:JSONEncoder().encode(candidate.category))
        for nodes in [[Any](),[node,node]] {
            XCTAssertThrowsError(try altered(candidate,"categoryPath",nodes).validate())
        }
        let inactive=try altered(candidate.category,"status","PAUSED")
        XCTAssertThrowsError(try altered(candidate,"categoryPath",[JSONSerialization.jsonObject(with:JSONEncoder().encode(inactive))]).validate())
    }
    func testResponseCannotReplaceSelectedCategoryName() async throws {
        let repository=ClassificationTestRepository(),item=try classificationTestItem()
        let selected=try altered(classificationTestCategory(),"name","Otra categoría")
        let model=AdminCatalogClassificationViewModel(repository:repository,attempts:AdminCatalogClassificationAttempts())
        await model.prepare(organization:"org",item:item,category:selected,reason:"Reviewed classification")
        XCTAssertEqual(model.phase,.editing);XCTAssertNil(model.preview)
    }
}

// Canonical quantity definitions and product packaging consultation
import Foundation
import XCTest
@testable import Nexo_Admin

private func quantityID(_ n:Int)->String { String(format:"00000000-0000-0000-0000-%012d",n) }
private func quantityUnit(_ n:Int=1)->[String:Any] {
    ["id":quantityID(n),"code":"UNIT_\(n)","symbol":"u","category":"COUNT","decimalScale":0,"roundingMode":"UNNECESSARY",
     "status":"ACTIVE","version":1,"validFrom":"2026-01-01T00:00:00.000000Z","validUntil":"2027-01-01T00:00:00.000000Z","effectiveNow":true]
}
private func quantitySample(count:Int=1,more:Bool=false,start:Int=1)->Data {
    let rows=(start..<(start+count)).map { quantityUnit($0) }
    return try! JSONSerialization.data(withJSONObject:["schemaVersion":1,"organizationId":"org","actorMembershipId":"member",
        "readOnly":true,"canMutate":false,"kind":"UNITS","asOf":"2026-11-10T00:00:00.000000Z",
        "units":rows,"packaging":[],"product":NSNull(),"hasMore":more,"nextCursor":more ? (rows.last?["id"] ?? NSNull()) : NSNull()])
}
private func packagingSample()->Data {
    var box=quantityUnit(100);box["category"]="PACKAGING";box["symbol"]="caja"
    let unit=quantityUnit();let conversion:[String:Any]=["id":quantityID(101),"fromUnitId":quantityID(100),"toUnitId":quantityID(1),
        "factor":"6.000000000000","version":1,"scopeType":"CATALOG_ITEM","productId":"product", "validFrom":unit["validFrom"]!,"validUntil":unit["validUntil"]!]
    let row:[String:Any]=["id":quantityID(102),"code":"CAJA_6","productId":"product","version":1,"packagingUnitId":quantityID(100),
        "containedUnitId":quantityID(1),"conversionId":quantityID(101),"packagingUnit":box,"containedUnit":unit,"containedQuantity":"6.000000000000",
        "conversion":conversion,"barcode":"12345678","validFrom":unit["validFrom"]!,"validUntil":unit["validUntil"]!,"issues":[],"effectiveNow":true]
    return try! JSONSerialization.data(withJSONObject:["schemaVersion":1,"organizationId":"org","actorMembershipId":"member",
        "readOnly":true,"canMutate":false,"kind":"PACKAGING","asOf":"2026-11-10T00:00:00.000000Z","units":[],"packaging":[row],
        "product":["id":"product","name":"Producto","status":"ACTIVE","version":1,"catalogUnit":NSNull()],"hasMore":false,"nextCursor":NSNull()])
}
@MainActor private final class QuantityTestRepository:AdminCatalogQuantityRepository {
    var current="org|user|session";var data=quantitySample();var failure:AdminCatalogControlError?
    var delayed=false;var pending:[CheckedContinuation<AdminCatalogQuantityPage,Error>]=[]
    func context(organizationId:String) throws -> String { current }
    func read(organizationId:String,mode:AdminCatalogQuantityMode,query:String,after:String?) async throws -> AdminCatalogQuantityPage {
        if let failure { throw failure }
        if delayed { return try await withCheckedThrowingContinuation { pending.append($0) } }
        return try JSONDecoder().decode(AdminCatalogQuantityPage.self,from:data)
    }
}
@MainActor final class AdminCatalogQuantityTests:XCTestCase {
    private func page(_ data:Data) throws -> AdminCatalogQuantityPage { try JSONDecoder().decode(AdminCatalogQuantityPage.self,from:data) }
    private func changed(_ key:String,_ value:Any,data:Data=quantitySample()) throws -> AdminCatalogQuantityPage {
        var object=try XCTUnwrap(JSONSerialization.jsonObject(with:data) as? [String:Any]);object[key]=value
        return try page(JSONSerialization.data(withJSONObject:object))
    }
    private func unit(_ changes:[String:Any]) throws -> AdminCatalogQuantityPage {
        var row=quantityUnit();for (key,value) in changes { row[key]=value };return try changed("units",[row])
    }
    private func packaging(_ changes:[String:Any]) throws -> AdminCatalogQuantityPage {
        let object=try XCTUnwrap(JSONSerialization.jsonObject(with:packagingSample()) as? [String:Any]);var row=(object["packaging"] as! [[String:Any]])[0]
        for (key,value) in changes { row[key]=value };return try changed("packaging",[row],data:packagingSample())
    }
    func testCanonicalUnitAndPackagingDecode() throws {
        let u=try page(quantitySample());try u.validate(organization:"org");XCTAssertEqual(u.units[0].roundingTitle,"Sin redondeo")
        let p=try page(packagingSample());try p.validate(organization:"org",mode:.packaging("product"))
        XCTAssertEqual(p.packaging[0].quantityTitle,"6");XCTAssertNil(p.product?.catalogUnit)
    }
    func testReadOnlyAndKindMustBeExact() throws {
        for (key,value) in [("schemaVersion",2 as Any),("readOnly",false),("canMutate",true),("kind","PACKAGING"),("asOf","bad")] {
            XCTAssertThrowsError(try changed(key,value).validate(organization:"org"))
        }
    }
    func testForeignOrganizationWrongDetailAndProductRejected() throws {
        XCTAssertThrowsError(try page(quantitySample()).validate(organization:"other"))
        XCTAssertThrowsError(try page(quantitySample()).validate(organization:"org",mode:.unit(quantityID(2))))
        XCTAssertThrowsError(try page(packagingSample()).validate(organization:"org",mode:.packaging("other")))
        XCTAssertThrowsError(try packaging(["productId":"other"]).validate(organization:"org",mode:.packaging("product")))
    }
    func testPaginationRequiresFullPageAndLastCursor() throws {
        try page(quantitySample(count:25,more:true)).validate(organization:"org")
        XCTAssertThrowsError(try page(quantitySample(count:24,more:true)).validate(organization:"org"))
        XCTAssertThrowsError(try page(quantitySample(count:26)).validate(organization:"org"))
        XCTAssertThrowsError(try changed("nextCursor",quantityID(99)).validate(organization:"org"))
    }
    func testDuplicateUnorderedAndRepeatedCursorRejected() throws {
        XCTAssertThrowsError(try changed("units",[quantityUnit(),quantityUnit()]).validate(organization:"org"))
        XCTAssertThrowsError(try changed("units",[quantityUnit(2),quantityUnit(1)]).validate(organization:"org"))
        XCTAssertThrowsError(try page(quantitySample()).validate(organization:"org",after:quantityID(1)))
    }
    func testScaleRoundingDimensionsAndDatesValidated() throws {
        let endBeforeStart="2025-01-01T00:00:00.000000Z"
        XCTAssertNotNil(AdminCatalogControlWire.timestamp(endBeforeStart))
        for (key,value) in [("decimalScale",13 as Any),("roundingMode","APPROXIMATE"),("version",0),("category","UNKNOWN"),("validUntil",endBeforeStart),("id","unit"),("status","DELETED")] {
            XCTAssertThrowsError(try unit([key:value]).validate(organization:"org"))
        }
    }
    func testHistoricalFutureAndInactiveDefinitionsNeverClaimCurrent() throws {
        for status in ["DRAFT","INACTIVE","SUPERSEDED"] {
            try unit(["status":status,"effectiveNow":false]).validate(organization:"org")
            XCTAssertThrowsError(try unit(["status":status,"effectiveNow":true]).validate(organization:"org"))
        }
        let futureStart="2026-12-01T00:00:00.000000Z"
        XCTAssertNotNil(AdminCatalogControlWire.timestamp(futureStart))
        XCTAssertNil(AdminCatalogControlWire.timestamp("2026-12-01T00:00:00Z"))
        try unit(["validFrom":futureStart,"effectiveNow":false]).validate(organization:"org")
        XCTAssertThrowsError(try unit(["validFrom":futureStart,"effectiveNow":true]).validate(organization:"org"))
    }
    func testExactDecimalRetainsAllDigitsWithoutDouble() throws {
        XCTAssertEqual(AdminCatalogQuantityWire.decimal("12345678901234567890123456.123456789012"),"12345678901234567890123456.123456789012")
        XCTAssertEqual(AdminCatalogQuantityWire.decimal("0.000000000001"),"0.000000000001")
        for bad in ["0","0.000","-1","+1","1e3","1.0000000000001","123456789012345678901234567","NaN","6\n"] { XCTAssertNil(AdminCatalogQuantityWire.decimal(bad)) }
    }
    func testFactorMismatchExplainedAndCannotClaimEffective() throws {
        try packaging(["containedQuantity":"7","issues":["FACTOR_MISMATCH"],"effectiveNow":false]).validate(organization:"org",mode:.packaging("product"))
        XCTAssertThrowsError(try packaging(["containedQuantity":"7"]).validate(organization:"org",mode:.packaging("product")))
        XCTAssertThrowsError(try packaging(["containedQuantity":"7","issues":["FACTOR_MISMATCH"],"effectiveNow":true]).validate(organization:"org",mode:.packaging("product")))
    }
    func testMissingReferenceAndDimensionIssuesAreVerified() throws {
        try packaging(["packagingUnit":NSNull(),"issues":["MISSING_REFERENCE"],"effectiveNow":false]).validate(organization:"org",mode:.packaging("product"))
        var box=quantityUnit(100);box["category"]="MASS"
        try packaging(["packagingUnit":box,"issues":["DIMENSION_MISMATCH"],"effectiveNow":false]).validate(organization:"org",mode:.packaging("product"))
        XCTAssertThrowsError(try packaging(["packagingUnit":box]).validate(organization:"org",mode:.packaging("product")))
        XCTAssertThrowsError(try packaging(["issues":["UNKNOWN"],"effectiveNow":false]).validate(organization:"org",mode:.packaging("product")))
    }
    func testConversionScopeAndUnitBindingChecked() throws {
        let o=try XCTUnwrap(JSONSerialization.jsonObject(with:packagingSample()) as? [String:Any]);let row=(o["packaging"] as! [[String:Any]])[0]
        var c=row["conversion"] as! [String:Any];c["productId"]="other"
        try packaging(["conversion":c,"issues":["CONVERSION_SCOPE"],"effectiveNow":false]).validate(organization:"org",mode:.packaging("product"))
        XCTAssertThrowsError(try packaging(["conversion":c]).validate(organization:"org",mode:.packaging("product")))
        XCTAssertThrowsError(try packaging(["containedUnitId":quantityID(3)]).validate(organization:"org",mode:.packaging("product")))
    }
    func testPeriodMismatchRetainsVisibleDefinition() throws {
        let packagingStart="2025-01-01T00:00:00.000000Z"
        XCTAssertNotNil(AdminCatalogControlWire.timestamp(packagingStart))
        let value=try packaging(["validFrom":packagingStart,"issues":["PERIOD_MISMATCH"],"effectiveNow":false])
        try value.validate(organization:"org",mode:.packaging("product"))
        XCTAssertEqual(value.packaging[0].validFrom,packagingStart)
        XCTAssertFalse(value.packaging[0].effectiveNow)
        XCTAssertThrowsError(try packaging(["validFrom":packagingStart]).validate(organization:"org",mode:.packaging("product")))
    }
    func testChangedModeCannotReuseUnitCursor() async throws {
        let r=QuantityTestRepository();r.data=quantitySample(count:25,more:true);let model=AdminCatalogQuantityViewModel(repository:r)
        await model.load(organization:"org");await model.load(organization:"org",mode:.packaging("product"),more:true)
        XCTAssertTrue(model.units.isEmpty);XCTAssertFalse(model.verified)
    }
    func testDeniedReadClearsPreviousData() async {
        let r=QuantityTestRepository()
        let model=AdminCatalogQuantityViewModel(repository:r);await model.load(organization:"org");XCTAssertTrue(model.verified)
        r.failure = .rejected(403);await model.load(organization:"org");XCTAssertTrue(model.units.isEmpty);XCTAssertFalse(model.verified);XCTAssertNotNil(model.message)
    }
    func testVerifiedPagesAppend() async throws {
        let r=QuantityTestRepository();r.data=try quantitySample(count:25,more:true);let model=AdminCatalogQuantityViewModel(repository:r)
        await model.load(organization:"org");r.data=try quantitySample(start:26)
        await model.load(organization:"org",more:true);XCTAssertEqual(model.units.count,26);XCTAssertNil(model.nextCursor)
    }
    func testChangedContextBlocksPaginationAndClearsRows() async throws {
        let r=QuantityTestRepository();r.data=try quantitySample(count:25,more:true);let model=AdminCatalogQuantityViewModel(repository:r)
        await model.load(organization:"org");r.current="other|user|session"
        await model.load(organization:"org",more:true);XCTAssertTrue(model.units.isEmpty);XCTAssertFalse(model.verified)
    }
    func testChangedSearchCannotReuseCursor() async throws {
        let r=QuantityTestRepository();r.data=try quantitySample(count:25,more:true);let model=AdminCatalogQuantityViewModel(repository:r)
        await model.load(organization:"org",query:"first");await model.load(organization:"org",query:"second",more:true)
        XCTAssertTrue(model.units.isEmpty);XCTAssertFalse(model.verified)
    }
    func testChangedMembershipCannotAppend() async throws {
        let r=QuantityTestRepository();r.data=try quantitySample(count:25,more:true);let model=AdminCatalogQuantityViewModel(repository:r)
        await model.load(organization:"org")
        var object=try XCTUnwrap(JSONSerialization.jsonObject(with:quantitySample(start:26)) as? [String:Any]);object["actorMembershipId"]="replacement"
        r.data=try JSONSerialization.data(withJSONObject:object);await model.load(organization:"org",more:true)
        XCTAssertTrue(model.units.isEmpty);XCTAssertFalse(model.verified)
    }
    func testLateResponseCannotRestoreInvalidatedView() async throws {
        let r=QuantityTestRepository();r.delayed=true;let model=AdminCatalogQuantityViewModel(repository:r)
        let task=Task { await model.load(organization:"org") }
        for _ in 0..<1000 where r.pending.isEmpty { await Task.yield() }
        XCTAssertEqual(r.pending.count,1);model.invalidate()
        if !r.pending.isEmpty { r.pending.removeFirst().resume(returning:try page(quantitySample())) } else { r.delayed=false;task.cancel() }
        await task.value;XCTAssertTrue(model.units.isEmpty);XCTAssertFalse(model.verified)
    }
    func testNetworkUsesQuantityGetAndOrganizationOnly() async throws {
        let store=InMemoryAuthTokenStore(tokens:tokens()),org=InMemoryOrganizationSelectionStore(selectedOrganizationId:"org")
        QuantityTestURLProtocol.handler={ request in
            XCTAssertEqual(request.httpMethod,"GET");XCTAssertNil(request.httpBody);XCTAssertEqual(request.url?.path,"/api/v1/admin/catalog/control/units")
            XCTAssertEqual(request.value(forHTTPHeaderField:"X-Organization-Id"),"org");XCTAssertFalse(request.httpShouldHandleCookies)
            for name in ["Idempotency-Key","X-Branch-Id","X-Activity-Id","Cookie"] { XCTAssertNil(request.value(forHTTPHeaderField:name)) }
            return (200,try quantitySample(),["Content-Type":"application/json","Cache-Control":"no-store"])
        }
        defer { QuantityTestURLProtocol.handler=nil }
        let value=try await remote(store,org).read(organizationId:"org",mode:.units,query:"pan & arroz",after:nil);XCTAssertEqual(value.units.count,1)
    }
    func testNetworkRejectsCachingAndWrongScope() async throws {
        let store=InMemoryAuthTokenStore(tokens:tokens()),org=InMemoryOrganizationSelectionStore(selectedOrganizationId:"org")
        QuantityTestURLProtocol.handler={ _ in (200,try quantitySample(),["Content-Type":"application/json"]) }
        defer { QuantityTestURLProtocol.handler=nil }
        do { _=try await remote(store,org).read(organizationId:"org",mode:.units,query:"",after:nil);XCTFail("Expected invalid response") } catch {}
        let other=InMemoryOrganizationSelectionStore(selectedOrganizationId:"other")
        do { _=try await remote(store,other).read(organizationId:"org",mode:.units,query:"",after:nil);XCTFail("Expected changed context") } catch {}
    }
    private func previewData(count:Int=3,status:String="READY",amount:Any="18") throws -> Data {
        var object=try XCTUnwrap(JSONSerialization.jsonObject(with:packagingSample()) as? [String:Any])
        var rows=try XCTUnwrap(object["packaging"] as? [[String:Any]])
        rows[0]["calculation"] = ["status":status,"amount":amount]
        object["packageCount"]=count
        object["packaging"]=rows
        return try JSONSerialization.data(withJSONObject:object)
    }
    func testPackageCountAcceptsOnlyBoundedWholePresentations() {
        for sample in ["1","3","999999"] { XCTAssertEqual(AdminCatalogQuantityWire.packageCount(sample),Int(sample)) }
        for sample in ["", "0", "01", "1.5", "1,5", "-1", "+1","1e2","1000000","１２","1\n"," 2"] {
            XCTAssertNil(AdminCatalogQuantityWire.packageCount(sample))
        }
    }
    func testPreviewBindsCountProductAndOrganization() throws {
        let value=try page(previewData())
        try value.validate(organization:"org",mode:.packagingPreview("product",3))
        XCTAssertEqual(value.packaging.first?.calculation?.amount,"18")
        XCTAssertThrowsError(try value.validate(organization:"org",mode:.packagingPreview("product",2)))
        XCTAssertThrowsError(try value.validate(organization:"org",mode:.packagingPreview("other",3)))
        XCTAssertThrowsError(try value.validate(organization:"other",mode:.packagingPreview("product",3)))
        XCTAssertThrowsError(try value.validate(organization:"org",mode:.packaging("product")))
        XCTAssertThrowsError(try page(packagingSample()).validate(organization:"org",mode:.packagingPreview("product",3)))
    }
    func testPreviewRequiresCanonicalAmountAndTargetPrecision() throws {
        for bad in ["01","1.0","0.1","-1","1e3","100000000000000000000000000"] {
            XCTAssertThrowsError(try page(previewData(amount:bad)).validate(organization:"org",mode:.packagingPreview("product",3)))
        }
        for allowed in ["0","18","99999999999999999999999999"] {
            try page(previewData(amount:allowed)).validate(organization:"org",mode:.packagingPreview("product",3))
        }
        XCTAssertThrowsError(try page(previewData(amount:NSNull())).validate(organization:"org",mode:.packagingPreview("product",3)))
    }
    func testPreviewRejectsContradictoryAvailability() throws {
        let mode=AdminCatalogQuantityMode.packagingPreview("product",3)
        for status in ["ROUNDING_REQUIRED","OUT_OF_RANGE"] {
            try page(previewData(status:status,amount:NSNull())).validate(organization:"org",mode:mode)
            XCTAssertThrowsError(try page(previewData(status:status,amount:"18")).validate(organization:"org",mode:mode))
        }
        XCTAssertThrowsError(try page(previewData(status:"UNAVAILABLE",amount:NSNull())).validate(organization:"org",mode:mode))
        XCTAssertThrowsError(try page(previewData(status:"PRECISION_LIMIT",amount:NSNull())).validate(organization:"org",mode:mode))
        XCTAssertThrowsError(try page(previewData(status:"UNKNOWN",amount:NSNull())))
    }
    func testPreviewUsesTheAuthenticatedPackagingRead() async throws {
        let store=InMemoryAuthTokenStore(tokens:tokens()),org=InMemoryOrganizationSelectionStore(selectedOrganizationId:"org")
        let data=try previewData()
        QuantityTestURLProtocol.handler={ request in
            let address=try XCTUnwrap(request.url)
            let parameters=try XCTUnwrap(URLComponents(url:address,resolvingAgainstBaseURL:false)?.queryItems)
            XCTAssertEqual(parameters.filter { $0.name=="packageCount" }.map(\.value),["3"])
            XCTAssertEqual(address.path,"/api/v1/admin/catalog/control/items/product/packaging")
            XCTAssertEqual(request.httpMethod,"GET")
            XCTAssertNil(request.httpBody)
            XCTAssertEqual(request.value(forHTTPHeaderField:"X-Organization-Id"),"org")
            return (200,data,["Content-Type":"application/json","Cache-Control":"no-store"])
        }
        defer { QuantityTestURLProtocol.handler=nil }
        let result=try await remote(store,org).read(organizationId:"org",mode:.packagingPreview("product",3),query:"",after:nil)
        XCTAssertEqual(result.packageCount,3)
    }
    private func tokens()->SessionTokens {
        let end=ISO8601DateFormatter().string(from:Date().addingTimeInterval(3600))
        return SessionTokens(accessToken:UUID().uuidString,accessTokenExpiresAt:end,refreshToken:UUID().uuidString,refreshTokenExpiresAt:end,sessionId:"session",userId:"actor",mustChangePassword:false)
    }
    private func remote(_ store:InMemoryAuthTokenStore,_ org:InMemoryOrganizationSelectionStore)->RemoteAdminCatalogQuantityRepository {
        .init(baseURL:URL(string:"https://nexo.example.invalid")!,tokenStore:store,organizationStore:org,protocolClasses:[QuantityTestURLProtocol.self])
    }
}
private final class QuantityTestURLProtocol:URLProtocol,@unchecked Sendable {
    @MainActor static var handler:((URLRequest)throws->(Int,Data,[String:String]))?
    override class func canInit(with request:URLRequest)->Bool { true }
    override class func canonicalRequest(for request:URLRequest)->URLRequest { request }
    override func startLoading() {
        Task { @MainActor in
            do {
                let (status,body,headers)=try XCTUnwrap(Self.handler)(request)
                let response=try XCTUnwrap(HTTPURLResponse(url:XCTUnwrap(request.url),statusCode:status,httpVersion:"HTTP/1.1",headerFields:headers))
                client?.urlProtocol(self,didReceive:response,cacheStoragePolicy:.notAllowed);client?.urlProtocol(self,didLoad:body);client?.urlProtocolDidFinishLoading(self)
            } catch { client?.urlProtocol(self,didFailWithError:error) }
        }
    }
    override func stopLoading() {}
}

// E390. A request for moderation is independent of product availability.
private func submissionPreviewFixture(expiry: String? = nil) -> AdminCatalogSubmissionPreview {
    .init(schemaVersion: 1, organizationId: "org", previewId: archiveTestKey,
          previewHash: String(repeating: "a", count: 64), expiresAt: expiry ?? archiveTestTime(),
          candidate: .init(itemId: "item_001", name: "Producto 1", displayName: "Producto 1",
                           expectedVersion: 1, nextVersion: 2, branchId: "branch", branchName: "Sucursal",
                           activityId: "activity", amount: "7.250000", currency: "USD", reason: "Producto revisado",
                           previousVisibility: "PRIVATE", visible: false, searchable: false,
                           previousStatus: "ACTIVE", status: "ACTIVE", visibility: "PUBLIC_PENDING_REVIEW",
                           effectiveMode: "ON_CONFIRMATION", sourceHash: String(repeating: "b", count: 64),
                           scopeHash: String(repeating: "c", count: 64)), submitted: false)
}

private func submissionReceiptFixture(_ preview: AdminCatalogSubmissionPreview, key: String) -> AdminCatalogSubmissionReceipt {
    .init(schemaVersion: 1, organizationId: "org", itemId: preview.candidate.itemId,
          previewId: preview.previewId, previewHash: preview.previewHash, requestKey: key,
          commandId: archiveTestKey, auditId: archiveTestKey,
          catalogRevision: "submission:1:" + archiveTestKey.replacingOccurrences(of: "-", with: ""),
          catalogRevisionId: archiveTestKey, previousVersion: 1, version: 2,
          candidate: preview.candidate, effectiveAt: archiveTestTime(-1), submitted: true)
}

@MainActor
private final class SubmissionTestRepository: AdminCatalogSubmissionRepository {
    var current = "org|operator|session"
    var allowed = true
    var prepared = 0
    var keys: [String] = []
    var lostResponse = false
    func submissionContext(organizationId: String) throws -> String { current }
    func submissionAccess(organizationId: String) async throws -> Bool { allowed }
    func preview(organizationId: String, item: AdminCatalogControlItem,
                 proposal: AdminCatalogSubmissionProposal) async throws -> AdminCatalogSubmissionPreview {
        prepared += 1
        return submissionPreviewFixture()
    }
    func confirm(organizationId: String, itemId: String, preview: AdminCatalogSubmissionPreview,
                 key: String) async throws -> AdminCatalogSubmissionReceipt {
        keys.append(key)
        if lostResponse { throw AdminCatalogSubmissionError.unavailable }
        return submissionReceiptFixture(preview, key: key)
    }
}

@MainActor
final class AdminCatalogSubmissionTests: XCTestCase {
    private func changed<T: Codable>(_ value: T, _ key: String, _ field: Any) throws -> T {
        var dict = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any])
        dict[key] = field
        return try JSONDecoder().decode(T.self, from: JSONSerialization.data(withJSONObject: dict))
    }

    func testSubmissionOnlyOffersPrivateActiveCurrentProducts() throws {
        XCTAssertTrue(AdminCatalogSubmissionWire.canReview(try archiveTestItem(type: "PRODUCT")))
        XCTAssertFalse(AdminCatalogSubmissionWire.canReview(try archiveTestItem()))
        XCTAssertFalse(AdminCatalogSubmissionWire.canReview(try archiveTestItem(effective: false, type: "PRODUCT")))
        for state in ["DRAFT", "PAUSED", "OUT_OF_STOCK", "ARCHIVED", "REMOVED_FROM_ACCOUNT"] {
            XCTAssertFalse(AdminCatalogSubmissionWire.canReview(try archiveTestItem(status: state, type: "PRODUCT")))
        }
        for state in ["PUBLIC_PENDING_REVIEW","PUBLIC","HIDDEN_TEMPORARILY","SUSPENDED_BY_PLATFORM","ARCHIVED"] {
            var object = try XCTUnwrap(JSONSerialization.jsonObject(with: catalogSample()) as? [String: Any])
            var rows = try XCTUnwrap(object["items"] as? [[String:Any]])
            rows[0]["visibility"] = state
            object["items"] = rows
            let page = try JSONDecoder().decode(AdminCatalogControlPage.self, from: JSONSerialization.data(withJSONObject: object))
            XCTAssertFalse(AdminCatalogSubmissionWire.canReview(page.items[0]))
        }
    }

    func testSubmissionAccessFailsClosedForForeignOrPublicationRights() throws {
        let reader = AdminCatalogSubmissionAccess(organizationId: "org", permission: "catalog.discovery.submit",
                                                  canSubmit: false, canPublish: false)
        XCTAssertFalse(try reader.checked(for: "org"))
        XCTAssertThrowsError(try reader.checked(for: "other"))
        let wrong = AdminCatalogSubmissionAccess(organizationId: "org", permission: "catalog.discovery.submit",
                                                 canSubmit: true, canPublish: true)
        XCTAssertThrowsError(try wrong.checked(for: "org"))
    }

    func testSubmissionPreviewRejectsPublicFlagsExpiredAndPriceDrift() throws {
        let preview = submissionPreviewFixture()
        let item = try archiveTestItem(type: "PRODUCT")
        let draft = AdminCatalogSubmissionProposal(expectedVersion: 1, reason: "Producto revisado")
        try preview.validate(organization: "org", item: item, proposal: draft)
        for flag in ["visible","searchable"] {
            XCTAssertThrowsError(try changed(preview.candidate, flag, true).validate())
        }
        XCTAssertThrowsError(try changed(preview.candidate, "visibility", "PUBLIC").validate())
        XCTAssertThrowsError(try changed(preview.candidate, "status", "PAUSED").validate())
        let changedPrice = try changed(preview.candidate, "amount", "9.000000")
        let payload = try JSONSerialization.jsonObject(with: JSONEncoder().encode(changedPrice))
        XCTAssertThrowsError(try changed(preview, "candidate", payload).validate(organization: "org", item: item, proposal: draft))
        let expired = submissionPreviewFixture(expiry: archiveTestTime(-10))
        XCTAssertThrowsError(try expired.validate(organization: "org", item: item, proposal: draft))
    }

    func testSubmissionReceiptRejectsUnrelatedVersionAndRequestKey() throws {
        let preview = submissionPreviewFixture()
        let receipt = submissionReceiptFixture(preview, key: archiveTestKey)
        try receipt.validate(organization: "org", preview: preview, key: archiveTestKey)
        XCTAssertThrowsError(try changed(receipt, "version", 3).validate(organization: "org", preview: preview, key: archiveTestKey))
        XCTAssertThrowsError(try changed(receipt, "submitted", false).validate(organization: "org", preview: preview, key: archiveTestKey))
        XCTAssertThrowsError(try receipt.validate(organization: "org", preview: preview, key: UUID().uuidString.lowercased()))
    }

    func testSubmissionReaderAndChangedSessionCannotConfirm() async throws {
        let repo = SubmissionTestRepository()
        let model = AdminCatalogSubmissionViewModel(repository: repo, attempts: AdminCatalogSubmissionAttempts())
        let item = try archiveTestItem(type: "PRODUCT")
        repo.allowed = false
        await model.prepare(organization: "org", item: item, reason: "Producto revisado")
        XCTAssertEqual(repo.prepared, 0)
        repo.allowed = true
        await model.prepare(organization: "org", item: item, reason: "Producto revisado")
        XCTAssertEqual(model.phase, .review)
        repo.current = "org|operator|later"
        await model.confirm(organization: "org", item: item)
        XCTAssertTrue(repo.keys.isEmpty)
        XCTAssertEqual(model.phase, .blocked)
    }

    func testSubmissionLostResponseReusesOriginalAttempt() async throws {
        let repo = SubmissionTestRepository()
        let attempts = AdminCatalogSubmissionAttempts()
        let model = AdminCatalogSubmissionViewModel(repository: repo, attempts: attempts)
        let item = try archiveTestItem(type: "PRODUCT")
        await model.prepare(organization: "org", item: item, reason: "Producto revisado")
        XCTAssertTrue(repo.keys.isEmpty)
        repo.lostResponse = true
        await model.confirm(organization: "org", item: item)
        XCTAssertEqual(model.phase, .uncertain)
        repo.lostResponse = false
        let restored = AdminCatalogSubmissionViewModel(repository: repo, attempts: attempts)
        restored.restore(organization: "org", item: item)
        await restored.confirm(organization: "org", item: item)
        XCTAssertEqual(restored.phase, .receipt)
        XCTAssertEqual(repo.keys.count, 2)
        XCTAssertEqual(Set(repo.keys).count, 1)
        XCTAssertEqual(repo.prepared, 1)
        XCTAssertTrue(attempts.values.isEmpty)
    }

    func testSubmissionNetworkSeparatesAccessReviewAndConfirmation() async throws {
        let end = ISO8601DateFormatter().string(from: Date().addingTimeInterval(3600))
        let tokens = SessionTokens(accessToken: UUID().uuidString, accessTokenExpiresAt: end,
                                   refreshToken: UUID().uuidString, refreshTokenExpiresAt: end,
                                   sessionId: "session", userId: "actor", mustChangePassword: false)
        let store = InMemoryAuthTokenStore(tokens: tokens)
        let org = InMemoryOrganizationSelectionStore(selectedOrganizationId: "org")
        let remote = RemoteAdminCatalogControlRepository(baseURL: try XCTUnwrap(URL(string: "https://nexo.example.invalid")),
            tokenStore: store, organizationStore: org, protocolClasses: [ArchiveTestURLProtocol.self])
        let preview = submissionPreviewFixture()
        let item = try archiveTestItem(type: "PRODUCT")
        var paths: [String] = []
        defer { ArchiveTestURLProtocol.handler = nil }
        ArchiveTestURLProtocol.handler = { request in
            let path = try XCTUnwrap(request.url?.path)
            paths.append(path)
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Organization-Id"), "org")
            XCTAssertNil(request.value(forHTTPHeaderField: "X-Branch-Id"))
            XCTAssertFalse(request.httpShouldHandleCookies)
            let headers = ["Content-Type":"application/json","Cache-Control":"no-store"]
            let key = request.value(forHTTPHeaderField: "Idempotency-Key")
            if path.hasSuffix("submission-access") {
                XCTAssertEqual(request.httpMethod, "GET")
                XCTAssertNil(key)
                return (200,Data(#"{"organizationId":"org","permission":"catalog.discovery.submit","canSubmit":true,"canPublish":false}"#.utf8),headers)
            }
            XCTAssertEqual(request.httpMethod, "POST")
            if path.hasSuffix("submission-previews") {
                XCTAssertNil(key)
                return (200,try JSONEncoder().encode(preview),headers)
            }
            XCTAssertEqual(key, archiveTestKey)
            return (200,try JSONEncoder().encode(submissionReceiptFixture(preview, key: archiveTestKey)),headers)
        }
        let allowed = try await remote.submissionAccess(organizationId: "org")
        XCTAssertTrue(allowed)
        let result = try await remote.preview(organizationId: "org", item: item,
                                              proposal: .init(expectedVersion: 1, reason: "Producto revisado"))
        _ = try await remote.confirm(organizationId: "org", itemId: item.id, preview: result, key: archiveTestKey)
        XCTAssertEqual(paths, ["/api/v1/admin/catalog/control/discovery-submission-access",
            "/api/v1/admin/catalog/control/items/item_001/discovery-submission-previews",
            "/api/v1/admin/catalog/control/items/item_001/discovery-submission-confirmations"])
    }
}

// E391. Moderation follows a submitted version, never the product name alone.
private func moderationTestItem() throws -> AdminCatalogControlItem {
    var page = try XCTUnwrap(JSONSerialization.jsonObject(with: catalogSample()) as? [String: Any])
    var items = try XCTUnwrap(page["items"] as? [[String: Any]])
    items[0]["priceAmount"] = "7.250000"
    items[0]["visibility"] = "PUBLIC_PENDING_REVIEW"
    items[0]["version"] = 2
    items[0]["effectiveNow"] = true
    page["items"] = items
    return try JSONDecoder().decode(AdminCatalogControlPage.self, from: JSONSerialization.data(withJSONObject: page)).items[0]
}

private func moderationTestState(_ stage: CatalogModerationStage = .pending, reviewer: Bool = true) -> CatalogModerationState {
    .init(schemaVersion: 1, organizationId: "org", itemId: "item_001", version: 2, visibility: "PUBLIC_PENDING_REVIEW",
          permission: "catalog.discovery.moderate", stage: stage, submissionId: archiveTestKey,
          requestReason: reviewer ? "Producto revisado" : nil, feedback: stage == .approved ? "Revisión conforme" : nil,
          canModerate: reviewer, canApprove: reviewer && stage == .pending, canPublish: false)
}

private func moderationTestDraft(_ choice: CatalogModerationChoice = .approve) -> CatalogModerationProposal {
    .init(expectedVersion: 2, submissionId: archiveTestKey, decision: choice, reason: "Revisión conforme")
}

private func moderationTestPreview(_ choice: CatalogModerationChoice = .approve) -> CatalogModerationPreview {
    .init(schemaVersion: 1, organizationId: "org", previewId: archiveTestKey, previewHash: String(repeating: "a", count: 64),
          expiresAt: archiveTestTime(), candidate: .init(itemId: "item_001", name: "Producto 1", expectedVersion: 2,
          nextVersion: choice == .approve ? 2 : 3, submissionId: archiveTestKey, decision: choice, reason: "Revisión conforme",
          amount: "7.250000", currency: "USD", status: "ACTIVE", previousVisibility: "PUBLIC_PENDING_REVIEW",
          visibility: choice.visibility, visible: false, searchable: false,
          sourceHash: String(repeating: "b", count: 64), scopeHash: String(repeating: "c", count: 64)), decided: false)
}

private func moderationTestReceipt(_ p: CatalogModerationPreview, _ key: String) -> CatalogModerationReceipt {
    .init(schemaVersion: 1, organizationId: "org", itemId: "item_001", previewId: p.previewId, previewHash: p.previewHash,
          requestKey: key, commandId: archiveTestKey, auditId: archiveTestKey, decisionId: archiveTestKey,
          version: p.candidate.nextVersion, candidate: p.candidate, effectiveAt: archiveTestTime(-1), decided: true, published: false)
}

@MainActor
private final class ModerationFixture: AdminCatalogModerationRepository {
    var identity = "org|reviewer|session"
    var reviewer = true
    var previews = 0
    var keys: [String] = []
    var lost = false
    func submissionContext(organizationId: String) throws -> String { identity }
    func moderation(org: String, item: AdminCatalogControlItem) async throws -> CatalogModerationState {
        moderationTestState(reviewer: reviewer)
    }
    func previewDecision(org: String, item: AdminCatalogControlItem, state: CatalogModerationState,
                         proposal: CatalogModerationProposal) async throws -> CatalogModerationPreview {
        previews += 1
        return moderationTestPreview(proposal.decision)
    }
    func confirmDecision(org: String, preview: CatalogModerationPreview, key: String) async throws -> CatalogModerationReceipt {
        keys.append(key)
        if lost { throw AdminCatalogSubmissionError.unavailable }
        return moderationTestReceipt(preview, key)
    }
}

@MainActor
final class AdminCatalogModerationTests: XCTestCase {
    private func changed<T: Codable>(_ value: T, _ key: String, _ field: Any) throws -> T {
        var dict = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any])
        dict[key] = field
        return try JSONDecoder().decode(T.self, from: JSONSerialization.data(withJSONObject: dict))
    }

    func testModerationReaderRejectsPublicationAndForeignContext() throws {
        let item = try moderationTestItem()
        let view = moderationTestState(reviewer: false)
        try view.validate(org: "org", item: item)
        XCTAssertThrowsError(try view.validate(org: "other", item: item))
        XCTAssertThrowsError(try changed(view, "canPublish", true).validate(org: "org", item: item))
        XCTAssertThrowsError(try changed(view, "requestReason", "Texto reservado").validate(org: "org", item: item))
        XCTAssertThrowsError(try changed(view, "version", 3).validate(org: "org", item: item))
        let approved = moderationTestState(.approved, reviewer: false)
        try approved.validate(org: "org", item: item)
        XCTAssertFalse(approved.canPublish)
    }

    func testModerationChangedVersionAllowsOnlyReturn() throws {
        let state = moderationTestState(.changed)
        try state.validate(org: "org", item: moderationTestItem())
        XCTAssertThrowsError(try moderationTestDraft().validate(state: state))
        try moderationTestDraft(.reject).validate(state: state)
        XCTAssertThrowsError(try changed(moderationTestDraft(.reject), "reason", " ").validate(state: state))
        XCTAssertThrowsError(try changed(moderationTestDraft(.reject), "submissionId", UUID().uuidString.lowercased()).validate(state: state))
    }

    func testModerationPreviewIsBoundToDecisionAndHiddenProduct() throws {
        let item = try moderationTestItem()
        let draft = moderationTestDraft()
        let state = moderationTestState()
        let p = moderationTestPreview()
        try p.validate(org: "org", item: item, state: state, proposal: draft)
        XCTAssertThrowsError(try p.validate(org: "org", item: item, state: state, proposal: moderationTestDraft(.reject)))
        XCTAssertThrowsError(try changed(p, "expiresAt", archiveTestTime(-10)).validate(org: "org", item: item, state: state, proposal: draft))
        for name in ["visible","searchable"] {
            let c = try changed(p.candidate, name, true)
            let raw = try JSONSerialization.jsonObject(with: JSONEncoder().encode(c))
            XCTAssertThrowsError(try changed(p, "candidate", raw).validate(org: "org", item: item, state: state, proposal: draft))
        }
    }

    func testModerationReceiptMatchesOriginalKeyAndResult() throws {
        let p = moderationTestPreview(.reject)
        let r = moderationTestReceipt(p, archiveTestKey)
        try r.validate(org: "org", preview: p, key: archiveTestKey)
        XCTAssertThrowsError(try changed(r, "published", true).validate(org: "org", preview: p, key: archiveTestKey))
        XCTAssertThrowsError(try changed(r, "version", 2).validate(org: "org", preview: p, key: archiveTestKey))
        XCTAssertThrowsError(try r.validate(org: "org", preview: p, key: UUID().uuidString.lowercased()))
    }

    func testModerationReaderCannotPrepareAndChangedSessionCannotSave() async throws {
        let client = ModerationFixture()
        let item = try moderationTestItem()
        let attempts = CatalogModerationAttempts()
        client.reviewer = false
        let reader = AdminCatalogModerationModel(repository: client, org: "org", item: item, attempts: attempts)
        await reader.load()
        await reader.prepare(.approve, reason: "Revisión conforme")
        XCTAssertEqual(client.previews, 0)
        client.reviewer = true
        let model = AdminCatalogModerationModel(repository: client, org: "org", item: item, attempts: attempts)
        await model.load()
        await model.prepare(.approve, reason: "Revisión conforme")
        XCTAssertEqual(model.phase, .review)
        client.identity += "-changed"
        await model.confirm()
        XCTAssertEqual(model.phase, .blocked)
        XCTAssertTrue(client.keys.isEmpty)
    }

    func testModerationInterruptedResponseReusesOneDecisionKey() async throws {
        let client = ModerationFixture()
        let item = try moderationTestItem()
        let attempts = CatalogModerationAttempts()
        let model = AdminCatalogModerationModel(repository: client, org: "org", item: item, attempts: attempts)
        await model.load()
        await model.prepare(.reject, reason: "Revisión conforme")
        client.lost = true
        await model.confirm()
        XCTAssertEqual(model.phase, .uncertain)
        client.lost = false
        let next = AdminCatalogModerationModel(repository: client, org: "org", item: item, attempts: attempts)
        await next.load()
        await next.confirm()
        XCTAssertEqual(next.phase, .done)
        XCTAssertEqual(client.keys.count, 2)
        XCTAssertEqual(Set(client.keys).count, 1)
        XCTAssertEqual(client.previews, 1)
        XCTAssertTrue(attempts.pending.isEmpty)
    }

    func testModerationTransportKeepsReviewAndConfirmationSeparate() async throws {
        let end = ISO8601DateFormatter().string(from: Date().addingTimeInterval(3600))
        let tokens = SessionTokens(accessToken: UUID().uuidString, accessTokenExpiresAt: end,
                                   refreshToken: UUID().uuidString, refreshTokenExpiresAt: end,
                                   sessionId: "session", userId: "actor", mustChangePassword: false)
        let store = InMemoryAuthTokenStore(tokens: tokens)
        let org = InMemoryOrganizationSelectionStore(selectedOrganizationId: "org")
        let remote = RemoteAdminCatalogControlRepository(baseURL: try XCTUnwrap(URL(string: "https://nexo.example.invalid")),
            tokenStore: store, organizationStore: org, protocolClasses: [ArchiveTestURLProtocol.self])
        let preview = moderationTestPreview()
        let item = try moderationTestItem()
        var paths: [String] = []
        defer { ArchiveTestURLProtocol.handler = nil }
        ArchiveTestURLProtocol.handler = { request in
            let path = try XCTUnwrap(request.url?.path)
            paths.append(path)
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Organization-Id"), "org")
            XCTAssertNil(request.value(forHTTPHeaderField: "X-Branch-Id"))
            XCTAssertFalse(request.httpShouldHandleCookies)
            let headers = ["Content-Type":"application/json","Cache-Control":"no-store"]
            let key = request.value(forHTTPHeaderField: "Idempotency-Key")
            if path.hasSuffix("moderation") {
                XCTAssertEqual(request.httpMethod, "GET")
                XCTAssertNil(key)
                return (200,try JSONEncoder().encode(moderationTestState()),headers)
            }
            XCTAssertEqual(request.httpMethod, "POST")
            if path.hasSuffix("moderation-previews") {
                XCTAssertNil(key)
                return (200,try JSONEncoder().encode(preview),headers)
            }
            XCTAssertEqual(key, archiveTestKey)
            return (200,try JSONEncoder().encode(moderationTestReceipt(preview, archiveTestKey)),headers)
        }
        let state = try await remote.moderation(org: "org", item: item)
        XCTAssertTrue(state.canApprove)
        let value = try await remote.previewDecision(org: "org", item: item, state: state, proposal: moderationTestDraft())
        _ = try await remote.confirmDecision(org: "org", preview: value, key: archiveTestKey)
        let base = "/api/v1/admin/catalog/control/items/item_001/discovery-moderation"
        XCTAssertEqual(paths, [base, base + "-previews", base + "-confirmations"])
    }
}

// E392. The endpoint decides which operations are available to this user.
private func visibilityTestState(reviewer: Bool = true) -> CatalogVisibilityState {
    .init(schemaVersion: 1, organizationId: "org", itemId: "item_001", version: 2,
          visibility: "PUBLIC_PENDING_REVIEW", stage: "APPROVED",
          operations: reviewer ? [.publish, .withdraw] : [], approvalId: reviewer ? archiveTestKey : nil,
          visible: false, searchable: false, card: nil)
}

private func visibilityTestDraft(_ choice: CatalogVisibilityOperation = .publish) -> CatalogVisibilityProposal {
    .init(expectedVersion: 2, approvalId: choice == .publish ? archiveTestKey : nil, operation: choice, reason: "Revisión conforme")
}

private func visibilityTestPreview(_ choice: CatalogVisibilityOperation = .publish) -> CatalogVisibilityPreview {
    .init(schemaVersion: 1, organizationId: "org", previewId: archiveTestKey, previewHash: String(repeating: "a", count: 64),
          expiresAt: archiveTestTime(), candidate: .init(itemId: "item_001", name: "Producto 1", expectedVersion: 2,
          nextVersion: 3, approvalId: choice == .publish ? archiveTestKey : nil, operation: choice, reason: "Revisión conforme",
          amount: "7.250000", currency: "USD", status: "ACTIVE", previousVisibility: "PUBLIC_PENDING_REVIEW",
          visibility: choice.visibility, visible: choice == .publish, searchable: false,
          sourceHash: String(repeating: "b", count: 64), scopeHash: String(repeating: "c", count: 64)), applied: false)
}

private func visibilityTestReceipt(_ p: CatalogVisibilityPreview, _ key: String) -> CatalogVisibilityReceipt {
    .init(schemaVersion: 1, organizationId: "org", itemId: "item_001", previewId: p.previewId, previewHash: p.previewHash,
          requestKey: key, commandId: archiveTestKey, auditId: archiveTestKey, eventId: archiveTestKey,
          version: p.candidate.nextVersion, candidate: p.candidate, effectiveAt: archiveTestTime(-1), applied: true)
}

@MainActor
private final class VisibilityFixture: AdminCatalogVisibilityRepository {
    var identity = "org|reviewer|session"
    var reviewer = true
    var previews = 0
    var keys: [String] = []
    var lost = false
    func submissionContext(organizationId: String) throws -> String { identity }
    func visibility(org: String, item: AdminCatalogControlItem) async throws -> CatalogVisibilityState {
        visibilityTestState(reviewer: reviewer)
    }
    func previewVisibility(org: String, item: AdminCatalogControlItem, state: CatalogVisibilityState,
                         proposal: CatalogVisibilityProposal) async throws -> CatalogVisibilityPreview {
        previews += 1
        return visibilityTestPreview(proposal.operation)
    }
    func confirmVisibility(org: String, preview: CatalogVisibilityPreview, key: String) async throws -> CatalogVisibilityReceipt {
        keys.append(key)
        if lost { throw AdminCatalogSubmissionError.unavailable }
        return visibilityTestReceipt(preview, key)
    }
}

@MainActor
final class AdminCatalogVisibilityTests: XCTestCase {
    private func changed<T: Codable>(_ value: T, _ key: String, _ field: Any) throws -> T {
        var dict = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any])
        dict[key] = field
        return try JSONDecoder().decode(T.self, from: JSONSerialization.data(withJSONObject: dict))
    }

    func testVisibilityReaderHasNoApprovalAndRejectsForeignContexts() throws {
        let item = try moderationTestItem()
        let view = visibilityTestState(reviewer: false)
        try view.validate(org: "org", item: item)
        XCTAssertThrowsError(try view.validate(org: "other", item: item))
        XCTAssertThrowsError(try changed(view, "approvalId", archiveTestKey).validate(org: "org", item: item))
        XCTAssertThrowsError(try changed(view, "visible", true).validate(org: "org", item: item))
        XCTAssertThrowsError(try changed(view, "version", 3).validate(org: "org", item: item))
        XCTAssertThrowsError(try visibilityTestDraft().validate(state: view))
    }

    func testVisibilityAuthorizationExpiresWhenTheReviewChanges() throws {
        let item = try moderationTestItem()
        let state = visibilityTestState()
        try state.validate(org: "org", item: item)
        for stage in ["CHANGED", "PENDING", "OBSOLETE", "UNVERIFIED"] {
            let changedState = try changed(state, "stage", stage)
            XCTAssertThrowsError(try changedState.validate(org: "org", item: item))
            XCTAssertThrowsError(try visibilityTestDraft().validate(state: changedState))
        }
        try visibilityTestDraft(.withdraw).validate(state: state)
        XCTAssertThrowsError(try changed(visibilityTestDraft(), "approvalId", UUID().uuidString.lowercased()).validate(state: state))
        XCTAssertThrowsError(try changed(visibilityTestDraft(.withdraw), "approvalId", archiveTestKey).validate(state: state))
        XCTAssertThrowsError(try visibilityTestDraft(.suspend).validate(state: state))
        XCTAssertThrowsError(try visibilityTestDraft(.release).validate(state: state))
        XCTAssertEqual(CatalogVisibilityOperation.release.visibility, "PRIVATE")
    }

    func testVisibilityPreviewBindsVersionAndExcludesSearch() throws {
        let item = try moderationTestItem()
        let draft = visibilityTestDraft()
        let state = visibilityTestState()
        let p = visibilityTestPreview()
        try p.validate(org: "org", item: item, state: state, proposal: draft)
        XCTAssertThrowsError(try p.validate(org: "org", item: item, state: state, proposal: visibilityTestDraft(.withdraw)))
        XCTAssertThrowsError(try changed(p, "expiresAt", archiveTestTime(-10)).validate(org: "org", item: item, state: state, proposal: draft))
        for (name, value) in [("visible", false), ("searchable", true)] {
            let c = try changed(p.candidate, name, value)
            let raw = try JSONSerialization.jsonObject(with: JSONEncoder().encode(c))
            XCTAssertThrowsError(try changed(p, "candidate", raw).validate(org: "org", item: item, state: state, proposal: draft))
        }
    }

    func testVisibilityReceiptMatchesOriginalKeyAndResult() throws {
        let p = visibilityTestPreview(.withdraw)
        let r = visibilityTestReceipt(p, archiveTestKey)
        try r.validate(org: "org", preview: p, key: archiveTestKey)
        XCTAssertThrowsError(try changed(r, "applied", false).validate(org: "org", preview: p, key: archiveTestKey))
        XCTAssertThrowsError(try changed(r, "version", 2).validate(org: "org", preview: p, key: archiveTestKey))
        XCTAssertThrowsError(try r.validate(org: "org", preview: p, key: UUID().uuidString.lowercased()))
    }

    func testVisibilityReaderCannotPrepareAndChangedSessionCannotSave() async throws {
        let client = VisibilityFixture()
        let item = try moderationTestItem()
        let attempts = CatalogVisibilityAttempts()
        client.reviewer = false
        let reader = AdminCatalogVisibilityModel(repository: client, org: "org", item: item, attempts: attempts)
        await reader.load()
        await reader.prepare(.publish, reason: "Revisión conforme")
        XCTAssertEqual(client.previews, 0)
        client.reviewer = true
        let model = AdminCatalogVisibilityModel(repository: client, org: "org", item: item, attempts: attempts)
        await model.load()
        await model.prepare(.publish, reason: "Revisión conforme")
        XCTAssertEqual(model.phase, .review)
        client.identity += "-changed"
        await model.confirm()
        XCTAssertEqual(model.phase, .blocked)
        XCTAssertTrue(client.keys.isEmpty)
    }

    func testVisibilityInterruptedResponseReusesOneVisibilityKey() async throws {
        let client = VisibilityFixture()
        let item = try moderationTestItem()
        let attempts = CatalogVisibilityAttempts()
        let model = AdminCatalogVisibilityModel(repository: client, org: "org", item: item, attempts: attempts)
        await model.load()
        await model.prepare(.withdraw, reason: "Revisión conforme")
        client.lost = true
        await model.confirm()
        XCTAssertEqual(model.phase, .uncertain)
        client.lost = false
        let next = AdminCatalogVisibilityModel(repository: client, org: "org", item: item, attempts: attempts)
        await next.load()
        await next.confirm()
        XCTAssertEqual(next.phase, .done)
        XCTAssertEqual(client.keys.count, 2)
        XCTAssertEqual(Set(client.keys).count, 1)
        XCTAssertEqual(client.previews, 1)
        XCTAssertTrue(attempts.pending.isEmpty)
    }

    func testVisibilityTransportKeepsReviewAndConfirmationSeparate() async throws {
        let end = ISO8601DateFormatter().string(from: Date().addingTimeInterval(3600))
        let tokens = SessionTokens(accessToken: UUID().uuidString, accessTokenExpiresAt: end,
                                   refreshToken: UUID().uuidString, refreshTokenExpiresAt: end,
                                   sessionId: "session", userId: "actor", mustChangePassword: false)
        let store = InMemoryAuthTokenStore(tokens: tokens)
        let org = InMemoryOrganizationSelectionStore(selectedOrganizationId: "org")
        let remote = RemoteAdminCatalogControlRepository(baseURL: try XCTUnwrap(URL(string: "https://nexo.example.invalid")),
            tokenStore: store, organizationStore: org, protocolClasses: [ArchiveTestURLProtocol.self])
        let preview = visibilityTestPreview()
        let item = try moderationTestItem()
        var paths: [String] = []
        defer { ArchiveTestURLProtocol.handler = nil }
        ArchiveTestURLProtocol.handler = { request in
            let path = try XCTUnwrap(request.url?.path)
            paths.append(path)
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Organization-Id"), "org")
            XCTAssertNil(request.value(forHTTPHeaderField: "X-Branch-Id"))
            XCTAssertFalse(request.httpShouldHandleCookies)
            let headers = ["Content-Type":"application/json","Cache-Control":"no-store"]
            let key = request.value(forHTTPHeaderField: "Idempotency-Key")
            if path.hasSuffix("visibility") {
                XCTAssertEqual(request.httpMethod, "GET")
                XCTAssertNil(key)
                return (200,try JSONEncoder().encode(visibilityTestState()),headers)
            }
            XCTAssertEqual(request.httpMethod, "POST")
            if path.hasSuffix("visibility-previews") {
                XCTAssertNil(key)
                return (200,try JSONEncoder().encode(preview),headers)
            }
            XCTAssertEqual(key, archiveTestKey)
            return (200,try JSONEncoder().encode(visibilityTestReceipt(preview, archiveTestKey)),headers)
        }
        let state = try await remote.visibility(org: "org", item: item)
        XCTAssertTrue(state.operations.contains(.publish))
        let value = try await remote.previewVisibility(org: "org", item: item, state: state, proposal: visibilityTestDraft())
        _ = try await remote.confirmVisibility(org: "org", preview: value, key: archiveTestKey)
        let base = "/api/v1/admin/catalog/control/items/item_001/discovery-visibility"
        XCTAssertEqual(paths, [base, base + "-previews", base + "-confirmations"])
    }
}

// E393. Read-only event history across review and publication.
private func historyTestProduct() throws -> AdminCatalogControlItem {
    var page = try XCTUnwrap(JSONSerialization.jsonObject(with: catalogSample()) as? [String: Any])
    var items = try XCTUnwrap(page["items"] as? [[String: Any]])
    items[0]["version"] = 15
    page["items"] = items
    return try JSONDecoder().decode(AdminCatalogControlPage.self, from: JSONSerialization.data(withJSONObject: page)).items[0]
}

private func historyTestEvent(_ version: Int) -> CatalogHistoryEvent {
    let submit = version.isMultiple(of: 2)
    return .init(kind: submit ? .submit : .withdraw, version: version,
                 previousVisibility: submit ? "PRIVATE" : "PUBLIC_PENDING_REVIEW",
                 visibility: submit ? "PUBLIC_PENDING_REVIEW" : "PRIVATE", occurredAt: "2026-11-12T12:00:01.123456Z")
}

private func historyTestPage(_ events: [CatalogHistoryEvent] = [], next: String? = nil, readOnly: Bool = true) -> CatalogDiscoveryHistoryPage {
    .init(schemaVersion: 1, organizationId: "org", itemId: "item_001", version: 15, visibility: "PRIVATE",
          readOnly: readOnly, events: events, nextCursor: next)
}

private func firstHistoryPage() -> CatalogDiscoveryHistoryPage {
    historyTestPage((4...15).reversed().map(historyTestEvent), next: String(repeating: "a", count: 64))
}

@MainActor
private final class CatalogHistoryFixture: AdminCatalogDiscoveryHistoryRepository {
    var identity = "org|reader|session"
    var calls: [String?] = []
    var failure: AdminCatalogSubmissionError?
    var change = false
    var duplicate = false
    func submissionContext(organizationId: String) throws -> String { identity }
    func discoveryHistory(org: String, item: AdminCatalogControlItem, after: String?) async throws -> CatalogDiscoveryHistoryPage {
        calls.append(after)
        if let failure { throw failure }
        if change { identity += "-other" }
        if after == nil { return firstHistoryPage() }
        if duplicate { return historyTestPage([historyTestEvent(4)]) }
        return historyTestPage([historyTestEvent(3), historyTestEvent(2)])
    }
}

@MainActor
final class AdminCatalogDiscoveryHistoryTests: XCTestCase {
    func testDiscoveryHistoryAcceptsEmptyReadOnlyPageForThisProduct() throws {
        let item = try historyTestProduct()
        try historyTestPage().validate(org: "org", item: item)
        XCTAssertThrowsError(try historyTestPage().validate(org: "other", item: item))
        XCTAssertThrowsError(try historyTestPage(readOnly: false).validate(org: "org", item: item))
        XCTAssertThrowsError(try historyTestPage().validate(org: "org", item: moderationTestItem()))
        XCTAssertThrowsError(try historyTestPage(next: "bad").validate(org: "org", item: item))
    }

    func testDiscoveryHistoryOrderAtOneVersionIsApprovalThenRequest() throws {
        let item = try historyTestProduct()
        let date = "2026-11-12T12:00:01.123456Z"
        let approved = CatalogHistoryEvent(kind: .approve, version: 2, previousVisibility: "PUBLIC_PENDING_REVIEW",
                                          visibility: "PUBLIC_PENDING_REVIEW", occurredAt: date)
        let published = CatalogHistoryEvent(kind: .publish, version: 3, previousVisibility: "PUBLIC_PENDING_REVIEW",
                                           visibility: "PUBLIC", occurredAt: date)
        try historyTestPage([published, approved, historyTestEvent(2)]).validate(org: "org", item: item)
        XCTAssertThrowsError(try historyTestPage([historyTestEvent(2), approved]).validate(org: "org", item: item))
        XCTAssertThrowsError(try historyTestPage([published, historyTestEvent(2)]).validate(org: "org", item: item))
        XCTAssertThrowsError(try historyTestPage([approved]).validate(org: "org", item: item))
    }

    func testDiscoveryHistoryRejectsImpossibleTransitionsAndMalformedPages() throws {
        let item = try historyTestProduct()
        let release = CatalogHistoryEvent(kind: .release, version: 6, previousVisibility: "SUSPENDED_BY_PLATFORM",
                                          visibility: "PUBLIC", occurredAt: "2026-11-12T12:00:01.123456Z")
        for events in [[release], [historyTestEvent(16)], [historyTestEvent(3), historyTestEvent(3)], (2...14).reversed().map(historyTestEvent)] {
            XCTAssertThrowsError(try historyTestPage(events).validate(org: "org", item: item))
        }
        let page = firstHistoryPage()
        XCTAssertThrowsError(try page.validate(org: "org", item: item, after: page.nextCursor))
    }

    func testDiscoveryHistoryAppendsOlderEventsExactlyOnce() async throws {
        let client = CatalogHistoryFixture()
        let model = AdminCatalogDiscoveryHistoryModel(repository: client, org: "org", item: try historyTestProduct())
        await model.load()
        XCTAssertEqual(model.events.count, 12)
        await model.load(more: true)
        await model.load(more: true)
        XCTAssertEqual(client.calls, [nil, firstHistoryPage().nextCursor])
        XCTAssertEqual(model.events.map(\.version), Array((2...15).reversed()))
        XCTAssertNil(model.next)
    }

    func testDiscoveryHistoryClearsOnRevokeOrContextChange() async throws {
        let client = CatalogHistoryFixture()
        let model = AdminCatalogDiscoveryHistoryModel(repository: client, org: "org", item: try historyTestProduct())
        await model.load()
        client.failure = .rejected(403)
        await model.load(more: true)
        XCTAssertTrue(model.events.isEmpty)
        XCTAssertNotNil(model.message)
        client.failure = nil
        client.change = true
        await model.load()
        XCTAssertFalse(model.loaded)
        XCTAssertTrue(model.events.isEmpty)
        XCTAssertNil(model.next)
    }

    func testDiscoveryHistoryRejectsOverlappingPagesAndAllowsReload() async throws {
        let client = CatalogHistoryFixture()
        let model = AdminCatalogDiscoveryHistoryModel(repository: client, org: "org", item: try historyTestProduct())
        await model.load()
        client.duplicate = true
        await model.load(more: true)
        XCTAssertTrue(model.events.isEmpty)
        XCTAssertNotNil(model.message)
        await model.load()
        XCTAssertEqual(model.events.count, 12)
        model.clear()
        XCTAssertTrue(model.events.isEmpty)
    }

    func testDiscoveryHistoryTransportUsesOnlyScopedGetWithoutBody() async throws {
        let end = ISO8601DateFormatter().string(from: Date().addingTimeInterval(3600))
        let tokens = SessionTokens(accessToken: UUID().uuidString, accessTokenExpiresAt: end,
                                   refreshToken: UUID().uuidString, refreshTokenExpiresAt: end,
                                   sessionId: "session", userId: "actor", mustChangePassword: false)
        let store = InMemoryAuthTokenStore(tokens: tokens)
        let org = InMemoryOrganizationSelectionStore(selectedOrganizationId: "org")
        let remote = RemoteAdminCatalogControlRepository(baseURL: try XCTUnwrap(URL(string: "https://nexo.example.invalid")),
            tokenStore: store, organizationStore: org, protocolClasses: [ArchiveTestURLProtocol.self])
        let item = try historyTestProduct()
        let page = firstHistoryPage()
        let route = "/api/v1/admin/catalog/control/items/item_001/discovery-history"
        var paths: [String] = []
        defer { ArchiveTestURLProtocol.handler = nil }
        ArchiveTestURLProtocol.handler = { request in
            let path = try XCTUnwrap(request.url?.path)
            paths.append(path)
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertNil(request.httpBody)
            XCTAssertNil(request.value(forHTTPHeaderField: "Idempotency-Key"))
            XCTAssertNil(request.value(forHTTPHeaderField: "X-Branch-Id"))
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Organization-Id"), "org")
            XCTAssertFalse(request.httpShouldHandleCookies)
            let result = path == route ? page : historyTestPage([historyTestEvent(3),historyTestEvent(2)])
            return (200, try JSONEncoder().encode(result), ["Content-Type":"application/json","Cache-Control":"no-store"])
        }
        let first = try await remote.discoveryHistory(org: "org", item: item, after: nil)
        let cursor = try XCTUnwrap(first.nextCursor)
        _ = try await remote.discoveryHistory(org: "org", item: item, after: cursor)
        do {
            _ = try await remote.discoveryHistory(org: "org", item: item, after: "../foreign")
            XCTFail("Invalid cursor accepted")
        } catch {}
        XCTAssertEqual(paths, [route, route + "/" + cursor])
    }
}

@MainActor final class AdminCatalogCategoryPreservationTests:XCTestCase {
    private func proposal(_ source:String="MANUAL") -> AdminCatalogClassificationProposal {
        var p=classificationTestProposal()
        p.preserveSource=source
        return p
    }
    private func preview(_ source:String="MANUAL", count:Int=2, required:Int=1, hash:String=String(repeating:"e",count:64)) throws -> AdminCatalogClassificationPreview {
        let adopted=source=="ADOPTED"
        let p=classificationTestPreview()
        var c=p.candidate
        c.preservation = .init(sourceType:source,templateReference:adopted ? classificationTestKey : nil,
            globalCatalogId:adopted ? "catalog_global" : nil,templateVersion:adopted ? "4" : nil,
            attributeCount:count,requiredCount:required,policyHash:hash)
        let value=AdminCatalogClassificationPreview(schemaVersion:p.schemaVersion,organizationId:p.organizationId,
            previewId:p.previewId,previewHash:p.previewHash,expiresAt:p.expiresAt,candidate:c,assigned:false)
        return try JSONDecoder().decode(AdminCatalogClassificationPreview.self,from:JSONEncoder().encode(value))
    }
    private func adoptedItem(_ status:String) throws -> AdminCatalogControlItem {
        var object=try XCTUnwrap(JSONSerialization.jsonObject(with:catalogSample()) as? [String:Any])
        var rows=try XCTUnwrap(object["items"] as? [[String:Any]])
        rows[0]["status"]=status
        rows[0]["type"]="SERVICE"
        rows[0]["sourceType"]="ADOPTED"
        rows[0]["templateReference"]=classificationTestKey
        rows[0]["globalCatalogId"]="catalog_global"
        rows[0]["visibility"]="PRIVATE"
        rows[0]["priceAmount"]="7.250000"
        rows[0]["branchId"]="branch"
        rows[0]["branchName"]="Sucursal"
        rows[0]["activityId"]="activity"
        rows[0]["localName"]="Producto 1"
        object["items"]=rows
        return try JSONDecoder().decode(AdminCatalogControlPage.self,from:JSONSerialization.data(withJSONObject:object)).items[0]
    }
    func testPreservationBindsManualAndImportedSource() throws {
        for source in ["MANUAL","IMPORTED"] {
            let item=try classificationTestItem(source:source)
            let p=try preview(source)
            try p.validate(organization:"org",item:item,proposal:proposal(source))
            let body=try XCTUnwrap(JSONSerialization.jsonObject(with:JSONEncoder().encode(proposal(source))) as? [String:Any])
            XCTAssertEqual(body["preserveSource"] as? String,source)
            XCTAssertNil(body["attributes"])
        }
    }
    func testPreservationRejectsLegacyDowngradeOrUnexpectedSource() throws {
        let item=try classificationTestItem()
        XCTAssertThrowsError(try classificationTestPreview().validate(organization:"org",item:item,proposal:proposal()))
        XCTAssertThrowsError(try preview("IMPORTED").validate(organization:"org",item:item,proposal:proposal()))
        XCTAssertThrowsError(try preview().validate(organization:"org",item:item,proposal:classificationTestProposal()))
        XCTAssertThrowsError(try proposal("SEED").validate())
    }
    func testPreservationKeepsAdoptionBoundToActivatedTemplate() throws {
        XCTAssertFalse(AdminCatalogClassificationWire.canReview(try adoptedItem("DRAFT")))
        XCTAssertFalse(AdminCatalogClassificationWire.canReview(try classificationTestItem(source:"ADOPTED")))
        try preview("ADOPTED").validate(organization:"org",item:adoptedItem("ACTIVE"),proposal:proposal("ADOPTED"))
        XCTAssertThrowsError(try preview("ADOPTED").candidate.preservation?.validate(status:"DRAFT"))
    }
    func testPreservationRejectsImpossibleCoverageAndMalformedDigest() throws {
        for p in [try preview(count:0),try preview(required:-1),try preview(hash:"bad"),try preview("SEED")] {
            XCTAssertThrowsError(try p.candidate.validate())
        }
        try preview(count:0,required:0).candidate.validate()
    }
    func testPreservationReceiptCannotSubstitutePolicyAfterReview() throws {
        let p=try preview()
        let receipt=classificationTestReceipt(p,key:classificationTestKey)
        try receipt.validate(organization:"org",preview:p,key:classificationTestKey)
        var different=p.candidate
        different.preservation=try preview(hash:String(repeating:"f",count:64)).candidate.preservation
        let changed=AdminCatalogClassificationPreview(schemaVersion:1,organizationId:p.organizationId,
            previewId:p.previewId,previewHash:p.previewHash,expiresAt:p.expiresAt,candidate:different,assigned:false)
        XCTAssertThrowsError(try receipt.validate(organization:"org",preview:changed,key:classificationTestKey))
    }
    func testPreservationRetainsOneKeyWhenConfirmationIsUncertain() async throws {
        let r=ClassificationTestRepository()
        r.value=try preview("IMPORTED")
        let item=try classificationTestItem(source:"IMPORTED")
        let model=AdminCatalogClassificationViewModel(repository:r,attempts:AdminCatalogClassificationAttempts())
        await model.prepare(organization:"org",item:item,category:classificationTestCategory(),reason:"Reviewed classification",preservingSource:true)
        XCTAssertEqual(model.phase,.review)
        r.failure = .unavailable
        await model.confirm(organization:"org",item:item)
        XCTAssertEqual(model.phase,.uncertain)
        r.failure=nil
        await model.confirm(organization:"org",item:item)
        XCTAssertEqual(model.phase,.receipt)
        XCTAssertEqual(model.receipt?.candidate.preservation?.attributeCount,2)
        XCTAssertEqual(r.keys.count,2)
        XCTAssertEqual(r.keys.first,r.keys.last)
    }
    func testPreservationLosesAuthorityWhenSessionChanges() async throws {
        let r=ClassificationTestRepository()
        r.value=try preview()
        let item=try classificationTestItem()
        let model=AdminCatalogClassificationViewModel(repository:r,attempts:AdminCatalogClassificationAttempts())
        await model.prepare(organization:"org",item:item,category:classificationTestCategory(),reason:"Reviewed classification",preservingSource:true)
        XCTAssertEqual(model.phase,.review)
        r.current="another"
        await model.confirm(organization:"org",item:item)
        XCTAssertEqual(model.phase,.blocked)
        XCTAssertTrue(r.keys.isEmpty)
    }
}

private func importReferenceSample(count: Int = 1, more: Bool = false, start: Int = 1,
                                   currency: String = "USD", member: String = "member") -> Data {
    let rows: [[String: Any]] = (start..<(start + count)).map { n in
        let code = String(format: "unit_%03d", n)
        return ["id": "ref_\(n)", "code": code, "name": "Unidad \(n)", "version": 1, "type": "COUNT",
                "validFrom": "2026-01-01T00:00:00.000000Z", "validUntil": NSNull()]
    }
    return try! JSONSerialization.data(withJSONObject: [
        "schemaVersion": 1, "organizationId": "org", "actorMembershipId": member, "currency": currency,
        "kind": "CATALOG_UNITS", "readOnly": true, "canMutate": false, "units": rows,
        "hasMore": more, "nextCursor": more ? (rows.last?["code"] ?? NSNull()) : NSNull(),
        "asOf": "2026-11-10T00:00:00.000000Z"
    ])
}

@MainActor private final class ProductReferenceTestRepository: AdminCatalogProductReferenceRepository {
    var current = "org|user|session"
    var data = importReferenceSample()
    var failure: AdminCatalogControlError?
    func context(organizationId: String) throws -> String { current }
    func productReference(organizationId: String, after: String?) async throws -> CatalogProductReferencePage {
        if let failure { throw failure }
        return try JSONDecoder().decode(CatalogProductReferencePage.self, from: data)
    }
}

@MainActor final class AdminCatalogProductImportTests: XCTestCase {
    private let header = "sku,nombre,unidad,precio,moneda"
    private let one = "X1,Café,UNIT_001,3.50,USD"

    private func csv(_ body: String) -> Data { Data((header + "\n" + body).utf8) }
    private func items(_ data: Data) throws -> AdminCatalogControlPage {
        try JSONDecoder().decode(AdminCatalogControlPage.self, from: data)
    }
    private func units(_ data: Data) throws -> CatalogProductReferencePage {
        try JSONDecoder().decode(CatalogProductReferencePage.self, from: data)
    }
    private func preview(_ data: Data, catalog: Data? = nil, unitData: Data? = nil) throws -> CatalogProductReview {
        var snapshot = CatalogProductSnapshot(organization: "org")
        let products = try catalog ?? catalogSample()
        try snapshot.receive(items(products))
        try snapshot.receive(units(unitData ?? importReferenceSample()))
        return try CatalogProductReview(file: CatalogProductCSV(data), snapshot: snapshot)
    }

    func testProductCSVReadsBOMQuotedNamesAndExactDecimals() throws {
        let data = Data(("\u{FEFF}" + header + "\r\nB2,\"Café, \"\"especial\"\"\",UNIT_001,12345678901234567890123456789012.123456,USD\r\n").utf8)
        let review = try preview(data)
        XCTAssertEqual(review.rows.count, 1)
        XCTAssertEqual(review.rows.first?.name, "Café, \"especial\"")
        XCTAssertEqual(review.rows.first?.price, "12345678901234567890123456789012.123456")
        XCTAssertTrue(review.flagged.isEmpty)
    }

    func testProductCSVTracksSourceBytesAndPhysicalLines() throws {
        let review = try preview(csv("X0,\"Nombre\npartido\",UNIT_001,1,USD\n\n" + one))
        XCTAssertEqual(review.rows.map(\.id), [2, 4, 5])
        XCTAssertEqual(review.rows[0].issues, [.name])
        XCTAssertEqual(review.rows[1].issues, [.columns])
        XCTAssertTrue(review.rows[2].issues.isEmpty)
        XCTAssertEqual(review.digest.count, 64)
        XCTAssertNotEqual(try preview(csv(one)).digest, try preview(csv(one + "\n")).digest)
    }

    func testProductCSVRejectsMalformedQuotesWithoutPartialResult() {
        for tail in ["X,\"Pan", "X,Pa\"n,UNIT_001,1,USD", "X,\"Pan\"x,UNIT_001,1,USD", "X,Pan\rX"] {
            XCTAssertThrowsError(try CatalogProductCSV(csv(one + "\n" + tail)))
        }
    }

    func testProductCSVRequiresExactHeaderEncodingAndData() {
        for data in [Data(), Data([0xff]), csv(""), csv("\u{0}"), Data(("sku;nombre;unidad;precio;moneda\n" + one).utf8),
                     Data(("sku,nombre,precio,unidad,moneda\n" + one).utf8)] {
            XCTAssertThrowsError(try CatalogProductCSV(data))
        }
    }

    func testProductCSVHonorsRowByteAndColumnLimits() throws {
        let batch = String(repeating: one + "\n", count: 500)
        XCTAssertEqual(try CatalogProductCSV(csv(batch)).records.count, 500)
        XCTAssertThrowsError(try CatalogProductCSV(csv(batch + one)))
        XCTAssertThrowsError(try CatalogProductCSV(Data(repeating: 32, count: 262145)))
        XCTAssertThrowsError(try CatalogProductCSV(csv(String(repeating: ",", count: 64))))
        XCTAssertEqual(try preview(csv(one + ",")).flagged.first?.issues, [.columns])
    }

    func testProductCSVMarksBothSidesOfDuplicateKeys() throws {
        let result = try preview(csv(one + "\n x1 , CAFE ,UNIT_001,12,USD"))
        XCTAssertEqual(result.flagged.count, 2)
        for row in result.rows { XCTAssertEqual(row.issues, [.repeatedSKU, .repeatedName]) }
    }

    func testProductCSVMatchesArchivedLocalNameAndExistingSKU() throws {
        var page = try XCTUnwrap(JSONSerialization.jsonObject(with: catalogSample()) as? [String: Any])
        var products = try XCTUnwrap(page["items"] as? [[String: Any]])
        products[0]["localName"] = "CAFÉ"
        products[0]["status"] = "ARCHIVED"
        products[0]["sku"] = "x1"
        page["items"] = products
        let result = try preview(csv(one + "\nQ2,Producto    1,UNIT_001,1,USD"), catalog: JSONSerialization.data(withJSONObject: page))
        XCTAssertEqual(result.rows[0].issues, [.knownSKU, .knownName])
        XCTAssertEqual(result.rows[1].issues, [.knownName])
    }

    func testProductCSVRejectsUnsafeCellsAndRedactsAllSourceValues() throws {
        let result = try preview(csv("PRIVATE999,=SECRET(),UNIT_001,88.99,USD\n@SKU,\tDato,UNIT_001,-1,usd"))
        XCTAssertEqual(result.rows[0].issues, [.name])
        XCTAssertNil(result.rows[0].name)
        XCTAssertEqual(result.rows[1].issues, [.sku, .name, .amount, .currency])
        var expected = "archivo_sha256,linea,codigo\r\n"
        for code in ["2,NOMBRE_INVALIDO", "3,SKU_INVALIDO", "3,NOMBRE_INVALIDO", "3,PRECIO_INVALIDO", "3,MONEDA_INVALIDA"] {
            expected += "sha256_\(result.digest),\(code)\r\n"
        }
        XCTAssertEqual(result.report, Data(expected.utf8))
    }

    func testProductCSVRejectsInactiveAmbiguousAndUnknownUnits() throws {
        XCTAssertEqual(try preview(csv(one), unitData: importReferenceSample(count: 0)).flagged.first?.issues, [.unit])
        var page = try XCTUnwrap(JSONSerialization.jsonObject(with: importReferenceSample(count: 2)) as? [String: Any])
        var rows = try XCTUnwrap(page["units"] as? [[String: Any]])
        rows[1]["code"] = "unit_001"
        page["units"] = rows
        XCTAssertThrowsError(try preview(csv(one), unitData: JSONSerialization.data(withJSONObject: page)))
        rows[0]["validUntil"] = "2026-11-01T00:00:00.000000Z"
        page["units"] = [rows[0]]
        XCTAssertThrowsError(try preview(csv(one), unitData: JSONSerialization.data(withJSONObject: page)))
    }

    func testProductCSVHonorsSixPlacesAndZeroWithoutRounding() throws {
        for bad in ["-1", "1e3", "NaN", "\"3,50\"", "1.1234567", String(repeating: "9", count: 33), ""] {
            let row = try preview(csv("M,Té,UNIT_001,\(bad),USD")).rows[0]
            XCTAssertEqual(row.issues, [.amount])
            XCTAssertNil(row.price)
        }
        XCTAssertEqual(try preview(csv("M,Té,UNIT_001,0,USD")).rows.first?.price, "0.000000")
    }

    func testProductCSVRequiresBothCompleteDirectories() throws {
        var snapshot = CatalogProductSnapshot(organization: "org")
        let file = try CatalogProductCSV(csv(one))
        let first = try items(catalogSample(count: 25, more: true))
        try snapshot.receive(first)
        XCTAssertThrowsError(try snapshot.receive(first))
        XCTAssertThrowsError(try snapshot.receive(units(importReferenceSample())))
        XCTAssertThrowsError(try CatalogProductReview(file: file, snapshot: snapshot))
        try snapshot.receive(items(catalogSample(start: 26)))
        try snapshot.receive(units(importReferenceSample(count: 25, more: true)))
        XCTAssertThrowsError(try CatalogProductReview(file: file, snapshot: snapshot))
        try snapshot.receive(units(importReferenceSample(start: 26)))
        XCTAssertEqual(snapshot.items.count, 26)
        XCTAssertEqual(snapshot.units.count, 26)
        XCTAssertTrue(try CatalogProductReview(file: file, snapshot: snapshot).flagged.isEmpty)
        XCTAssertThrowsError(try snapshot.receive(units(importReferenceSample(start: 27))))
    }

    func testProductCSVRejectsCrossOrganizationAndMembershipDrift() throws {
        var snapshot = CatalogProductSnapshot(organization: "other")
        XCTAssertThrowsError(try snapshot.receive(items(catalogSample())))
        snapshot = CatalogProductSnapshot(organization: "org")
        try snapshot.receive(items(catalogSample()))
        var page = try XCTUnwrap(JSONSerialization.jsonObject(with: importReferenceSample()) as? [String: Any])
        page["actorMembershipId"] = "changed"
        XCTAssertThrowsError(try snapshot.receive(units(JSONSerialization.data(withJSONObject: page))))
    }

    func testProductCSVRechecksSessionBeforeExport() async {
        let catalog = CatalogTestRepository(), references = ProductReferenceTestRepository()
        let model = CatalogProductReviewModel()
        await model.review(self.csv(self.one), organization: "org", session: catalog.current, catalog: catalog, references: references)
        XCTAssertNotNil(model.result)
        XCTAssertTrue(model.valid(catalog.current))
        XCTAssertFalse(model.valid("org|user|replacement"))
        XCTAssertNil(model.result)
    }

    func testProductCSVPermissionDenialClearsOlderResults() async {
        let catalog = CatalogTestRepository(), references = ProductReferenceTestRepository()
        let model = CatalogProductReviewModel()
        await model.review(self.csv(self.one), organization: "org", session: catalog.current, catalog: catalog, references: references)
        XCTAssertNotNil(model.result)
        references.failure = .rejected(403)
        await model.review(self.csv(self.one), organization: "org", session: catalog.current, catalog: catalog, references: references)
        XCTAssertNil(model.result)
        XCTAssertNotNil(model.message)
        XCTAssertFalse(model.busy)
    }

    func testProductCSVDiscardIgnoresLateResponse() async throws {
        let catalog = CatalogTestRepository(), references = ProductReferenceTestRepository()
        catalog.delayed = true
        let model = CatalogProductReviewModel()
        let page = try items(catalog.data)
        let task = Task { @MainActor in
            await model.review(self.csv(self.one), organization: "org", session: catalog.current, catalog: catalog, references: references)
        }
        for _ in 0..<1000 where catalog.pending.isEmpty { await Task.yield() }
        let pending = try XCTUnwrap(catalog.pending.first)
        model.clear()
        catalog.delayed = false
        pending.resume(returning: page)
        await task.value
        XCTAssertNil(model.result)
        XCTAssertNil(model.message)
        XCTAssertFalse(model.busy)
    }

    func testProductCSVDetectsChangesBetweenReads() async throws {
        let catalog = CatalogTestRepository(), references = ProductReferenceTestRepository()
        let initial = try items(catalog.data)
        catalog.data = try catalogSample(start: 2)
        catalog.delayed = true
        let model = CatalogProductReviewModel()
        let task = Task { @MainActor in
            await model.review(self.csv(self.one), organization: "org", session: catalog.current, catalog: catalog, references: references)
        }
        for _ in 0..<1000 where catalog.pending.isEmpty { await Task.yield() }
        let pending = try XCTUnwrap(catalog.pending.first)
        catalog.delayed = false
        pending.resume(returning: initial)
        await task.value
        XCTAssertNil(model.result)
        XCTAssertEqual(model.message, CatalogProductFileError.changed.localizedDescription)
    }

    func testProductReferenceDistinguishesBaseCurrencyAndMalformedCurrency() throws {
        let result = try preview(csv("X,Pan,unit_001,12.75,EUR\nY,Té,UNIT_001,3,eur\nZ,Sal,Unit_001,1,USD"))
        XCTAssertEqual(result.baseCurrency, "USD")
        XCTAssertEqual(result.rows[0].issues, [.foreignCurrency])
        XCTAssertEqual(result.rows[1].issues, [.currency])
        XCTAssertTrue(result.rows[2].issues.isEmpty)
        XCTAssertEqual(result.rows[2].unit, "unit_001")
        XCTAssertTrue(String(decoding: result.report, as: UTF8.self).contains(",2,MONEDA_DEL_NEGOCIO_DIFIERE\r\n"))
        let other = try preview(csv("Z,Sal,unit_001,1,EUR"), unitData: importReferenceSample(currency: "EUR"))
        XCTAssertTrue(other.flagged.isEmpty)
    }

    func testProductReferenceDeclinesPackagingAndOtherBusinessData() throws {
        XCTAssertThrowsError(try units(quantitySample()))
        let data = importReferenceSample()
        let changes: [(String, Any)] = [("kind", "UNITS"), ("organizationId", "different"), ("readOnly", false),
                             ("canMutate", true), ("actorMembershipId", ""), ("currency", "usd"), ("hasMore", true)]
        for (key, value) in changes {
            var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            object[key] = value
            XCTAssertThrowsError(try preview(csv(one), unitData: JSONSerialization.data(withJSONObject: object)))
        }
    }

    func testProductReferenceChecksTimeWindowAndCatalogIdentity() throws {
        var page = try XCTUnwrap(JSONSerialization.jsonObject(with: importReferenceSample()) as? [String: Any])
        let original = try XCTUnwrap(page["units"] as? [[String: Any]])
        let cases: [(String, Any)] = [("code","UNIT_001"), ("type","MASS"), ("code","0abc"), ("id","a b"), ("version",0),
                                      ("validFrom","2026-11-11T00:00:00.000000Z"), ("validUntil","2026-11-10T00:00:00.000000Z")]
        for (field, value) in cases {
            var changed = original
            changed[0][field] = value
            page["units"] = changed
            XCTAssertThrowsError(try preview(csv(one), unitData: JSONSerialization.data(withJSONObject: page)))
        }
    }

    func testProductReferenceRefusesChangesBetweenCursors() throws {
        var dir = CatalogProductDirectory(organization: "org")
        try dir.receive(units(importReferenceSample(count: 25, more: true)))
        XCTAssertEqual(dir.cursor, "unit_025")
        XCTAssertThrowsError(try dir.receive(units(importReferenceSample(start: 25))))
        XCTAssertThrowsError(try dir.receive(units(importReferenceSample(start: 26, currency: "EUR"))))
        XCTAssertThrowsError(try dir.receive(units(importReferenceSample(start: 26, member: "other"))))
        var page = try XCTUnwrap(JSONSerialization.jsonObject(with: importReferenceSample(start: 26)) as? [String: Any])
        var rows = try XCTUnwrap(page["units"] as? [[String: Any]])
        rows[0]["id"] = "ref_2"
        page["units"] = rows
        XCTAssertThrowsError(try dir.receive(units(JSONSerialization.data(withJSONObject: page))))
        XCTAssertFalse(dir.complete)
        XCTAssertEqual(dir.units.count, 25)
        try dir.receive(units(importReferenceSample(start: 26)))
        XCTAssertTrue(dir.complete)
    }

    func testProductReferenceMatchesOnlyAsciiCatalogCodes() throws {
        for code in ["UNIT_001", "  unit_001  ", "uNiT_001"] {
            XCTAssertTrue(try preview(csv("A,Pan,\(code),1,USD")).flagged.isEmpty)
        }
        for code in ["", "UNIT 001", "ＵＮＩＴ_001", "kg", "\tunit_001", "unit_001\u{200B}"] {
            XCTAssertEqual(try preview(csv("A,Pan,\(code),1,USD")).rows[0].issues, [.unit])
        }
    }

    private func referenceClient() -> RemoteAdminCatalogControlRepository {
        let end = ISO8601DateFormatter().string(from: Date().addingTimeInterval(3600))
        let token = SessionTokens(accessToken: UUID().uuidString, accessTokenExpiresAt: end,
                                  refreshToken: UUID().uuidString, refreshTokenExpiresAt: end,
                                  sessionId: "session", userId: "actor", mustChangePassword: false)
        return RemoteAdminCatalogControlRepository(baseURL: URL(string:"https://nexo.example.invalid")!,
            tokenStore: InMemoryAuthTokenStore(tokens: token),
            organizationStore: InMemoryOrganizationSelectionStore(selectedOrganizationId: "org"),
            protocolClasses: [PriceTestURLProtocol.self])
    }

    func testProductReferenceClientReadsOnlyScopedCodes() async throws {
        let client = referenceClient()
        defer { PriceTestURLProtocol.handler = nil }
        PriceTestURLProtocol.handler = { request in
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertEqual(request.url?.path, "/api/v1/admin/catalog/control/product-import-reference")
            XCTAssertEqual(request.url?.query, "after=kg")
            XCTAssertEqual(request.value(forHTTPHeaderField:"X-Organization-Id"),"org")
            XCTAssertNil(request.value(forHTTPHeaderField:"X-Branch-Id"))
            XCTAssertNil(request.httpBody)
            XCTAssertNotNil(request.value(forHTTPHeaderField:"Authorization"))
            return (200, importReferenceSample(), ["Content-Type":"application/json","Cache-Control":"private, no-store"])
        }
        let page = try await client.productReference(organizationId: "org", after: "kg")
        XCTAssertEqual(page.units.first?.code, "unit_001")
    }

    func testProductReferenceClientRejectsCacheablePagesAndInvalidCursor() async {
        let client = referenceClient()
        var calls = 0
        defer { PriceTestURLProtocol.handler = nil }
        PriceTestURLProtocol.handler = { _ in
            calls += 1
            return (200, importReferenceSample(), ["Content-Type":"application/json","Cache-Control":"x-no-store"])
        }
        for cursor in ["kg", "kg&x=1", "KG"] {
            do {
                _ = try await client.productReference(organizationId: "org", after: cursor)
                XCTFail("Unexpected reference")
            } catch { }
        }
        XCTAssertEqual(calls, 1)
    }
}

@MainActor private final class ProductCommandTestRepository: AdminProductImportRepository {
    var current = "scope-A"
    var after: String?
    var data = Data()
    var failure: AdminCatalogControlError?
    var calls: [(action: CatalogImportRequest, body: [String:String]?, key: String?)] = []

    func context(organizationId: String) throws -> String { current }
    func importRequest(organization: String, action: CatalogImportRequest, body: [String:String]?, key: String?) async throws -> Data {
        calls.append((action, body, key))
        if let after { current = after }
        if let failure { throw failure }
        return data
    }
}

extension AdminCatalogProductImportTests {
    private var importBatch: String { "aa000000-0000-3000-8000-000000000001" }
    private func importFixture() throws -> CatalogProductRegistrationModel.Input {
        let bytes = csv(one)
        return try .init(organization: "org", membership: "member", session: "scope-A",
                         bytes: bytes, review: preview(bytes))
    }

    private func importWire(_ state: String, _ edits: [String:Any] = [:]) throws -> Data {
        var d: [String:Any] = ["organizationId":"org", "actorMembershipId":"member", "currency":"USD", "schemaVersion":1]
        if state == "OPTIONS" {
            d["canRegister"] = true
            d["branches"] = [["id":"b1","name":"Norte"], ["id":"b2","name":"Sur"]]
            d["taxProfiles"] = [["id":"tax","name":"General"]]
        } else {
            d["state"] = state
            d["sourceSHA256"] = try importFixture().review.digest
            d["batchId"] = importBatch
            d["branchId"] = "b1"
            d["taxProfileId"] = "tax"
            var row: [String:Any] = ["line":2, "issues":[String]()]
            if state == "READY" {
                d["reviewToken"] = String(repeating:"a", count:64)
                d["reviewedAt"] = "1800000000"
            } else if state == "BLOCKED" {
                row["issues"] = ["SKU_EN_CATALOGO"]
            } else {
                d["initialStatus"] = "DRAFT"
                d["initialVisibility"] = "PRIVATE"
                d["revisionId"] = "aa000000-0000-4000-8000-000000000002"
                d["auditId"] = "aa000000-0000-4000-8000-000000000003"
                row["itemId"] = "item_" + String(repeating:"c", count:32)
            }
            d["rows"] = [row]
        }
        for (key,value) in edits { d[key] = value }
        return try JSONSerialization.data(withJSONObject: d)
    }

    private func readyForRegistration() async throws -> (CatalogProductRegistrationModel, ProductCommandTestRepository, CatalogProductRegistrationModel.Input) {
        let input = try importFixture()
        let repo = ProductCommandTestRepository()
        let model = CatalogProductRegistrationModel()
        repo.data = try importWire("OPTIONS")
        await model.perform(.options, input: input, repository: repo)
        model.choose(branch: "b1", profile: "tax")
        repo.data = try importWire("READY")
        await model.perform(.preview, input: input, repository: repo)
        XCTAssertEqual(model.result?.state, .ready)
        return (model,repo,input)
    }

    func testProductRegistrationRequiresDestinationAndASeparateConfirmation() async throws {
        let (model,repo,input) = try await readyForRegistration()
        XCTAssertEqual(repo.calls.map(\.action), [.options,.preview])
        XCTAssertNil(repo.calls.first?.body)
        XCTAssertEqual(repo.calls.last?.body?["contentBase64"],input.bytes.base64EncodedString())
        XCTAssertNil(repo.calls.last?.body?["confirmation"])
        XCTAssertNil(repo.calls.last?.key)
        model.choose(branch: "b2", profile: "tax")
        XCTAssertNil(model.result)
        await model.perform(.register, input: input, repository: repo)
        XCTAssertEqual(repo.calls.count,2)
    }

    func testProductRegistrationRetriesOnlyIdenticalCommandAfterUncertainResponse() async throws {
        let (model,repo,input) = try await readyForRegistration()
        repo.failure = .unavailable
        await model.perform(.register, input: input, repository: repo)
        XCTAssertTrue(model.uncertain)
        let original = try XCTUnwrap(repo.calls.last)
        XCTAssertEqual(original.key,importBatch)
        XCTAssertEqual(original.body?["confirmation"],"REGISTER_PRIVATE_DRAFTS")
        XCTAssertEqual(original.body?["reviewedAt"],"1800000000")
        model.choose(branch:"b2",profile:"tax")
        await model.perform(.preview, input: input, repository: repo)
        XCTAssertEqual(model.branch,"b1")
        XCTAssertEqual(repo.calls.count,3)
        repo.failure = nil
        repo.data = try importWire("REGISTERED")
        await model.perform(.register, input: input, repository: repo)
        XCTAssertEqual(original.body,repo.calls.last?.body)
        XCTAssertEqual(original.key,repo.calls.last?.key)
        XCTAssertFalse(model.uncertain)
        XCTAssertEqual(model.result?.state,.registered)
        await model.perform(.register, input: input, repository: repo)
        XCTAssertEqual(repo.calls.count,4)
    }

    func testProductRegistrationRecoversWithOnlyTheFileDigest() async throws {
        let (model,repo,input) = try await readyForRegistration()
        repo.data = try importWire("REGISTERED",["actorMembershipId":"original-actor"])
        await model.perform(.receipt, input:input, repository:repo)
        XCTAssertEqual(repo.calls.last?.body,["sourceSHA256":input.review.digest])
        XCTAssertNil(repo.calls.last?.key)
        XCTAssertEqual(model.result?.actorMembershipId,"original-actor")
        XCTAssertEqual(model.result?.state,.registered)
        model.clear()
        XCTAssertNil(model.options)
        XCTAssertNil(model.result)
        XCTAssertTrue(model.branch.isEmpty)
    }

    func testProductRegistrationDoesNotTrustMismatchedOrWritableReceipts() throws {
        let input = try importFixture()
        for (k,v) in [("organizationId","other"),("actorMembershipId","other"),("sourceSHA256",String(repeating:"c",count:64)),
                      ("branchId","b2"),("taxProfileId","other"),("initialStatus","ACTIVE"),("initialVisibility","PUBLIC"),
                      ("currency","EUR"),("revisionId",importBatch),("auditId",""),("reviewToken","unexpected")] {
            let decoded = try JSONDecoder().decode(CatalogImportResult.self,from:importWire("REGISTERED",[k:v]))
            XCTAssertThrowsError(try decoded.validate(organization:"org",membership:"member",review:input.review,
                                                       branch:"b1",profile:"tax",request:.register),k)
        }
        XCTAssertThrowsError(try JSONDecoder().decode(CatalogImportResult.self,from:importWire("UNKNOWN")))
        let wrongLine = try JSONDecoder().decode(CatalogImportResult.self,from:importWire("READY",
            ["rows":[["line":3,"issues":[String]()] as [String:Any]]]))
        XCTAssertThrowsError(try wrongLine.validate(organization:"org",membership:"member",review:input.review,
                                                   branch:"b1",profile:"tax",request:.preview))
    }

    func testProductRegistrationRejectsLeakedDestinationsForReadOnlyAccess() async throws {
        let input = try importFixture()
        let repo = ProductCommandTestRepository()
        let model = CatalogProductRegistrationModel()
        for change: [String:Any] in [["canRegister":false],["currency":"EUR"],["actorMembershipId":"changed"],
            ["branches":[["id":"same","name":"A"],["id":"same","name":"B"]]]] {
            repo.data = try importWire("OPTIONS",change)
            await model.perform(.options,input:input,repository:repo)
            XCTAssertNil(model.options)
            XCTAssertNotNil(model.message)
        }
        repo.data = try importWire("OPTIONS",["canRegister":false,"branches":[],"taxProfiles":[]])
        await model.perform(.options,input:input,repository:repo)
        XCTAssertEqual(model.options?.canRegister,false)
        await model.perform(.register,input:input,repository:repo)
        await model.perform(.receipt,input:input,repository:repo)
        XCTAssertEqual(repo.calls.count,5)
    }

    func testProductRegistrationRefusesBlockedRowsAndExportsOnlyCodes() async throws {
        let (model,repo,input) = try await readyForRegistration()
        repo.data = try importWire("BLOCKED")
        await model.perform(.preview,input:input,repository:repo)
        let report = try XCTUnwrap(model.result?.alertReport)
        XCTAssertEqual(String(decoding:report,as:UTF8.self),
                       "archivo_sha256,linea,codigo\r\nsha256_\(input.review.digest),2,SKU_EN_CATALOGO\r\n")
        await model.perform(.register,input:input,repository:repo)
        XCTAssertEqual(repo.calls.count,3)
    }

    func testProductRegistrationForgetsExpiredReviewAndRejectsChangedInput() async throws {
        let (model,repo,input) = try await readyForRegistration()
        let swap = CatalogProductRegistrationModel.Input(organization:input.organization,membership:input.membership,
            session:input.session,bytes:csv("Y2,Pan,UNIT_001,3,USD"),review:input.review)
        await model.perform(.register,input:swap,repository:repo)
        XCTAssertEqual(repo.calls.count,2)
        repo.failure = .rejected(409)
        await model.perform(.register,input:input,repository:repo)
        XCTAssertNil(model.result)
        XCTAssertFalse(model.uncertain)
        await model.perform(.register,input:input,repository:repo)
        XCTAssertEqual(repo.calls.count,3)
    }

    func testProductRegistrationDiscardsLateReplyWhenSessionChanges() async throws {
        let (model,repo,input) = try await readyForRegistration()
        repo.data = try importWire("REGISTERED")
        repo.after = "scope-B"
        await model.perform(.register,input:input,repository:repo)
        XCTAssertNil(model.result)
        XCTAssertNil(model.options)
        XCTAssertFalse(model.busy)
        XCTAssertFalse(model.uncertain)
        XCTAssertNotNil(model.message)
    }

    func testProductRegistrationClientPinsOrganizationMethodAndCommandKey() async throws {
        let client = referenceClient()
        defer { PriceTestURLProtocol.handler = nil }
        for action: CatalogImportRequest in [.options,.preview,.register,.receipt] {
            let key = action == .register ? importBatch : nil
            PriceTestURLProtocol.handler = { request in
                XCTAssertEqual(request.httpMethod, action == .options ? "GET" : "POST")
                XCTAssertEqual(request.url?.path, "/api/v1/admin/catalog/control/product-import/" + action.rawValue)
                XCTAssertNil(request.url?.query)
                XCTAssertNotNil(request.value(forHTTPHeaderField:"Authorization"))
                XCTAssertEqual(request.value(forHTTPHeaderField:"X-Organization-Id"),"org")
                XCTAssertEqual(request.value(forHTTPHeaderField:"Idempotency-Key"),key)
                XCTAssertEqual(request.value(forHTTPHeaderField:"Cache-Control"),"no-store")
                XCTAssertFalse(request.httpShouldHandleCookies)
                return (200,Data("{}".utf8),["Content-Type":"application/json","Cache-Control":"private, no-store"])
            }
            let data = try await client.importRequest(organization:"org",action:action,body:action == .options ? nil : [:],key:key)
            XCTAssertEqual(data,Data("{}".utf8))
        }
    }

    func testProductRegistrationClientRejectsMissingKeyAndCacheableReceipt() async {
        let client = referenceClient()
        var calls = 0
        defer { PriceTestURLProtocol.handler = nil }
        PriceTestURLProtocol.handler = { _ in
            calls += 1
            return (200,Data("{}".utf8),["Content-Type":"application/json","Cache-Control":"x-no-store"])
        }
        do { _ = try await client.importRequest(organization:"org",action:.register,body:[:],key:nil); XCTFail() } catch {}
        do { _ = try await client.importRequest(organization:"org",action:.receipt,body:[:],key:nil); XCTFail() } catch {}
        XCTAssertEqual(calls,1)
    }
}

extension AdminCatalogProductImportTests {
    private var reversalCommand: String { "aa000000-0000-3000-8000-000000000004" }
    private func originalForReversal(_ eligible: Bool = true) throws -> CatalogImportResult {
        try JSONDecoder().decode(CatalogImportResult.self,from:importWire("REGISTERED",["canReverse":eligible]))
    }

    private func reversalWire(_ state: String, _ edits: [String:Any] = [:]) throws -> Data {
        let original = try originalForReversal()
        var d: [String:Any] = [
            "schemaVersion":1, "organizationId":"org", "actorMembershipId":"member",
            "batchId":importBatch, "registrationAuditId":try XCTUnwrap(original.auditId),
            "sourceSHA256":original.sourceSHA256, "state":state, "commandId":reversalCommand, "reason":"INCORRECT_FILE"
        ]
        var row: [String:Any] = ["line":2, "itemId":try XCTUnwrap(original.rows.first?.itemId)]
        if state == "ELIGIBLE" {
            d["reviewToken"] = String(repeating:"e",count:64)
            d["reviewedAt"] = "1800000000"
            row["status"] = "ELIGIBLE"
        } else if state == "BLOCKED" {
            row["status"] = "IN_USE"
        } else {
            d["auditId"] = "aa000000-0000-4000-8000-000000000005"
            row["status"] = "ARCHIVED"
            row["revisionId"] = "aa000000-0000-4000-8000-000000000006"
            row["archiveAuditId"] = "aa000000-0000-4000-8000-000000000007"
        }
        d["rows"] = [row]
        for (k,v) in edits { d[k]=v }
        return try JSONSerialization.data(withJSONObject:d)
    }

    private func reversalFixture() async throws -> (CatalogProductReversalModel,ProductCommandTestRepository,CatalogImportResult,CatalogProductRegistrationModel.Input) {
        let model = CatalogProductReversalModel()
        let repo = ProductCommandTestRepository()
        let original = try originalForReversal()
        let input = try importFixture()
        model.select(.incorrectFile)
        repo.data = try reversalWire("ELIGIBLE")
        await model.perform(.reversalPreview,original:original,input:input,repository:repo)
        XCTAssertEqual(model.result?.state,.eligible)
        return (model,repo,original,input)
    }

    func testProductReversalRequiresArchiveCapabilityReasonAndReviewedSource() async throws {
        let model = CatalogProductReversalModel()
        let repo = ProductCommandTestRepository()
        let original = try originalForReversal()
        let input = try importFixture()
        await model.perform(.reversalPreview,original:original,input:input,repository:repo)
        model.select(.incorrectFile)
        await model.perform(.reversalPreview,original:try originalForReversal(false),input:input,repository:repo)
        await model.perform(.reverse,original:original,input:input,repository:repo)
        XCTAssertTrue(repo.calls.isEmpty)
        repo.data = try reversalWire("ELIGIBLE")
        await model.perform(.reversalPreview,original:original,input:input,repository:repo)
        XCTAssertEqual(repo.calls.first?.body,["batchId":importBatch,"sourceSHA256":input.review.digest,"reason":"INCORRECT_FILE"])
        XCTAssertNil(repo.calls.first?.key)
        model.select(.incorrectValues)
        XCTAssertNil(model.result)
        await model.perform(.reverse,original:original,input:input,repository:repo)
        XCTAssertEqual(repo.calls.count,1)
    }

    func testProductReversalRejectsMismatchedConfirmationAndIncompleteLineProofs() throws {
        let original = try originalForReversal()
        let row: [String:Any] = ["line":2,"itemId":try XCTUnwrap(original.rows.first?.itemId),"status":"ARCHIVED"]
        let cases: [[String:Any]] = [["actorMembershipId":"other"],["organizationId":"other"],["reason":"INCORRECT_VALUES"],
            ["registrationAuditId":importBatch],["commandId":importBatch],["sourceSHA256":String(repeating:"a",count:64)],
            ["rows":[row]],["rows":[]],["auditId":reversalCommand],["reviewedAt":"1"],["state":"UNKNOWN"]]
        for changes in cases {
            let data = try reversalWire("REVERSED",changes)
            XCTAssertThrowsError(try JSONDecoder().decode(CatalogProductReversal.self,from:data)
                .validate(original: original,membership:"member",request:.reverse,expectedReason:.incorrectFile))
        }
    }

    func testProductReversalBlockedLineDisablesTheWholeCommand() async throws {
        let (model,repo,original,input) = try await reversalFixture()
        repo.data = try reversalWire("BLOCKED")
        await model.perform(.reversalPreview,original:original,input:input,repository:repo)
        XCTAssertEqual(model.result?.state,.blocked)
        XCTAssertEqual(model.result?.rows.first?.status,.inUse)
        await model.perform(.reverse,original:original,input:input,repository:repo)
        XCTAssertEqual(repo.calls.count,2)
        let tainted = try JSONDecoder().decode(CatalogProductReversal.self,from:reversalWire("BLOCKED",["reviewToken":"stale"]))
        XCTAssertThrowsError(try tainted.validate(original:original,membership:"member",request:.reversalPreview,expectedReason:.incorrectFile))
    }

    func testProductReversalRetriesOnlyTheSameConfirmedArchiveAfterTimeout() async throws {
        let (model,repo,original,input) = try await reversalFixture()
        repo.failure = .unavailable
        await model.perform(.reverse,original:original,input:input,repository:repo)
        XCTAssertTrue(model.uncertain)
        let first = try XCTUnwrap(repo.calls.last)
        XCTAssertEqual(first.key,reversalCommand)
        XCTAssertEqual(first.body?["confirmation"],"ARCHIVE_UNCHANGED_DRAFTS")
        XCTAssertNil(first.body?["contentBase64"])
        model.select(.incorrectDestination)
        XCTAssertEqual(model.reason,.incorrectFile)
        await model.perform(.reversalPreview,original:original,input:input,repository:repo)
        XCTAssertEqual(repo.calls.count,2)
        repo.failure = nil
        repo.data = try reversalWire("REVERSED")
        await model.perform(.reverse,original:original,input:input,repository:repo)
        XCTAssertEqual(first.body,repo.calls.last?.body)
        XCTAssertEqual(first.key,repo.calls.last?.key)
        XCTAssertFalse(model.uncertain)
        XCTAssertEqual(model.result?.state,.reversed)
        await model.perform(.reverse,original:original,input:input,repository:repo)
        XCTAssertEqual(repo.calls.count,3)
    }

    func testProductReversalCanRecoverBothReceiptsWithJustTheDigest() async throws {
        let (model,repo,original,input) = try await reversalFixture()
        repo.failure = .unavailable
        await model.perform(.reverse,original:original,input:input,repository:repo)
        repo.failure = nil
        repo.data = try importWire("REGISTERED",["canReverse":true])
        await model.perform(.receipt,original:original,input:input,repository:repo)
        XCTAssertTrue(model.uncertain)
        let evidence = try JSONSerialization.jsonObject(with:reversalWire("REVERSED",["actorMembershipId":"other-member"]))
        repo.data = try importWire("REGISTERED",["canReverse":false,"reversal":evidence])
        await model.perform(.receipt,original:original,input:input,repository:repo)
        XCTAssertEqual(model.result?.state,.reversed)
        XCTAssertFalse(model.uncertain)
        XCTAssertEqual(repo.calls.last?.body,["sourceSHA256":input.review.digest])
        XCTAssertNil(repo.calls.last?.key)
        let inconsistent = try JSONDecoder().decode(CatalogImportResult.self,
            from:importWire("REGISTERED",["canReverse":true,"reversal":evidence]))
        XCTAssertThrowsError(try inconsistent.validate(organization:"org",membership:"member",review:input.review,
                                                       branch:nil,profile:nil,request:.receipt))
    }

    func testProductReversalExpiresOnConflictAndClearsAfterContextChange() async throws {
        for kind in [403,409,0] {
            let (model,repo,original,input) = try await reversalFixture()
            if kind==0 {
                repo.data = try reversalWire("REVERSED")
                repo.after = "different"
            } else { repo.failure = .rejected(kind) }
            await model.perform(.reverse,original:original,input:input,repository:repo)
            XCTAssertNil(model.result)
            XCTAssertNotNil(model.message)
            XCTAssertFalse(model.busy)
            XCTAssertFalse(model.uncertain)
            if kind != 409 { XCTAssertNil(model.reason) }
            await model.perform(.reverse,original:original,input:input,repository:repo)
            XCTAssertEqual(repo.calls.count,2)
        }
    }

    func testProductReversalClientUsesSeparatePreviewAndIdempotentArchiveRoutes() async throws {
        let client = referenceClient()
        defer { PriceTestURLProtocol.handler = nil }
        for action: CatalogImportRequest in [.reversalPreview,.reverse] {
            let key = action == .reverse ? reversalCommand : nil
            let suffix = action == .reverse ? "reverse" : "reversal-preview"
            PriceTestURLProtocol.handler = { request in
                XCTAssertEqual(request.url?.path,"/api/v1/admin/catalog/control/product-import/" + suffix)
                XCTAssertEqual(request.httpMethod,"POST")
                XCTAssertEqual(request.value(forHTTPHeaderField:"Idempotency-Key"),key)
                XCTAssertEqual(request.value(forHTTPHeaderField:"X-Organization-Id"),"org")
                XCTAssertNil(request.value(forHTTPHeaderField:"X-Branch-Id"))
                return (200,Data("{}".utf8),["Content-Type":"application/json","Cache-Control":"private, no-store"])
            }
            _ = try await client.importRequest(organization:"org",action:action,body:["reason":"INCORRECT_FILE"],key:key)
        }
    }
}

@MainActor private final class FuturePriceStub: AdminFuturePriceRepository {
    var session = "scope"
    var pages = [CatalogFuturePrice]()
    var after: (() -> Void)?
    var sent = [CatalogFuturePriceInput]()
    func context(organizationId: String) throws -> String { session }
    func projectPrice(organization: String,itemId: String,input: CatalogFuturePriceInput) async throws -> CatalogFuturePrice {
        sent.append(input)
        after?()
        return try XCTUnwrap(pages.first)
    }
}

extension AdminCatalogPriceTests {
    private func futurePriceSample(_ item: AdminCatalogControlItem,_ request: CatalogFuturePriceInput,
                                   impact edits: [String:Any]=[:], top root: [String:Any]=[:]) throws -> CatalogFuturePrice {
        var impact: [String:Any] = [
            "organizationId":"org","itemId":item.id,"activityId":item.activityId,"expectedVersion":item.version,
            "status":item.status,"oldAmount":item.priceAmount,"newAmount":request.newAmount,"currency":item.currency,
            "effectiveAt":request.effectiveAt,"timeZone":"America/Guayaquil","branchCount":2,
            "catalogAffected":true,"newSalesUsePrice":true,"taxPackActive":true,"stockCheck":"AT_SALE",
            "historicalAmounts":"UNCHANGED","stockChanges":false,"blockers":[String]()
        ]
        for (k,v) in edits { impact[k]=v }
        var body: [String:Any] = ["schemaVersion":1,"actorMembershipId":"member",
            "asOf":CatalogFuturePriceInput.stamp(Date()),"state":"PROJECTED","impact":impact,
            "impactHash":String(repeating:"e",count:64),"readOnly":true,"priceApplied":false,"scheduleCreated":false]
        for (k,v) in root { body[k]=v }
        return try JSONDecoder().decode(CatalogFuturePrice.self,from:JSONSerialization.data(withJSONObject:body))
    }

    func testFuturePriceKeepsSixDecimalsAndAnUnambiguousInstantAcrossZones() throws {
        let item=try priceTestItem()
        let date=try XCTUnwrap(CatalogFuturePriceInput.instant("2035-12-31T00:00:00Z"))
        let input=try CatalogFuturePriceInput.make(item:item,amount:"12345678901234567890123456789012,123456",date:date,
                                                  now:date.addingTimeInterval(-1))
        XCTAssertEqual(input.newAmount,"12345678901234567890123456789012.123456")
        XCTAssertEqual(input.effectiveAt,"2035-12-31T00:00:00Z")
        XCTAssertEqual(Set(input.body.keys),["expectedVersion","newAmount","currency","effectiveAt"])
        XCTAssertNil(CatalogFuturePriceInput.instant("2035-12-31T00:00:00-05:00"))
        XCTAssertNil(CatalogFuturePriceInput.instant("2035-02-29T00:00:00Z"))
        XCTAssertThrowsError(try CatalogFuturePriceInput.make(item:item,amount:"1",date:date,now:date))
        for bad in ["0.00","-1","3e4","1.0000001","1,2.3","001\n"] {
            XCTAssertThrowsError(try CatalogFuturePriceInput.make(item:item,amount:bad,date:date,now:date.addingTimeInterval(-5)))
        }
    }

    func testFuturePriceRequiresMatchingVersionActorDateAndImmutableEffects() throws {
        let item=try priceTestItem()
        let input=try CatalogFuturePriceInput.make(item:item,amount:"7.5",date:Date(timeIntervalSinceNow:86400))
        let reply=try futurePriceSample(item,input)
        try reply.validate(organization:"org",membership:"member",item:item,input:input)
        let cases: [[String:Any]] = [["itemId":"other"],["organizationId":"other"],["branchId":"other"],["activityId":"other"],
            ["currency":"EUR"],["expectedVersion":2],["oldAmount":"7.500000"],["newAmount":"7.500001"],
            ["effectiveAt":"2026-01-01T00:00:00Z"],["stockChanges":true],["historicalAmounts":"UPDATED"],
            ["timeZone":"Wrong/Time"],["branchCount":0],["stockCheck":"NOT_TRACKED"],["newSalesUsePrice":false],
            ["blockers":["BRANCH_VALIDITY"]],["blockers":["ITEM_VALIDITY","ITEM_VALIDITY"]]]
        for edit in cases {
            let candidate=try futurePriceSample(item,input,impact:edit)
            XCTAssertThrowsError(try candidate.validate(organization:"org",membership:"member",item:item,input:input))
        }
        let previews: [[String:Any]] = [["priceApplied":true],["scheduleCreated":true],["actorMembershipId":"other"],
            ["schemaVersion":2],["readOnly":false],["impactHash":"bad"],["asOf":"2001-01-01T00:00:00Z"],["state":"APPLIED"]]
        for edit in previews {
            let candidate=try futurePriceSample(item,input,top:edit)
            XCTAssertThrowsError(try candidate.validate(organization:"org",membership:"member",item:item,input:input))
        }
    }

    func testFuturePriceAcceptsBlockedScopeAndDoesNotPromiseSalesForPendingTaxPack() throws {
        let item=try priceTestItem()
        let input=try CatalogFuturePriceInput.make(item:item,amount:"1.25",date:Date(timeIntervalSinceNow:86400))
        let blocked=try futurePriceSample(item,input,impact:["branchCount":0,"blockers":["BRANCH_VALIDITY","PROFILE_VALIDITY"],
                "catalogAffected":false,"newSalesUsePrice":false],top:["state":"BLOCKED"])
        try blocked.validate(organization:"org",membership:"member",item:item,input:input)
        let review=try futurePriceSample(item,input,impact:["taxPackActive":false,"newSalesUsePrice":false])
        try review.validate(organization:"org",membership:"member",item:item,input:input)
        XCTAssertTrue(review.impact.catalogAffected)
        XCTAssertFalse(review.impact.newSalesUsePrice)
    }

    func testFuturePriceDiscardsThePreviewWhenAnyProposedValueChanges() async throws {
        let item=try priceTestItem()
        let repo=FuturePriceStub()
        let target=CatalogFuturePriceTarget(organization:"org",membership:"member",session:"scope",item:item)
        let model=CatalogFuturePriceModel()
        model.amount="5.25"
        let req=try CatalogFuturePriceInput.make(item:item,amount:model.amount,date:model.date)
        repo.pages=[try futurePriceSample(item,req)]
        await model.review(target,repository:repo)
        XCTAssertNotNil(model.projection)
        model.date=model.date.addingTimeInterval(60)
        XCTAssertNil(model.projection)
        repo.after={ model.amount="10.25" }
        await model.review(target,repository:repo)
        XCTAssertNil(model.projection)
        XCTAssertNil(model.message)
        XCTAssertFalse(model.busy)
        XCTAssertEqual(repo.sent.count,2)
    }

    func testFuturePriceRejectsLateReplyAndSuppressesNewReadsAfterSessionChange() async throws {
        let item=try priceTestItem()
        let repo=FuturePriceStub()
        let target=CatalogFuturePriceTarget(organization:"org",membership:"member",session:"scope",item:item)
        let model=CatalogFuturePriceModel()
        model.amount="5.25"
        let req=try CatalogFuturePriceInput.make(item:item,amount:model.amount,date:model.date)
        repo.pages=[try futurePriceSample(item,req)]
        repo.after={ [weak repo] in repo?.session="changed" }
        await model.review(target,repository:repo)
        XCTAssertNil(model.projection)
        XCTAssertNotNil(model.message)
        await model.review(target,repository:repo)
        XCTAssertEqual(repo.sent.count,1)
        XCTAssertFalse(model.busy)
    }

    func testFuturePricePostsOnlyAPreviewAndRejectsCacheableTransport() async throws {
        let item=try priceTestItem()
        let request=try CatalogFuturePriceInput.make(item:item,amount:"4.2",date:Date(timeIntervalSinceNow:86400))
        let body=try JSONEncoder().encode(futurePriceSample(item,request))
        let client=remote(InMemoryAuthTokenStore(tokens:tokens()),InMemoryOrganizationSelectionStore(selectedOrganizationId:"org"))
        defer { PriceTestURLProtocol.handler=nil }
        var calls=0
        PriceTestURLProtocol.handler = { req in
            calls+=1
            XCTAssertEqual(req.url?.path,"/api/v1/admin/catalog/control/items/"+item.id+"/future-price-previews")
            XCTAssertEqual(req.httpMethod,"POST")
            XCTAssertNil(req.url?.query)
            XCTAssertNil(req.value(forHTTPHeaderField:"Idempotency-Key"))
            XCTAssertNil(req.value(forHTTPHeaderField:"X-Branch-Id"))
            XCTAssertEqual(req.value(forHTTPHeaderField:"X-Organization-Id"),"org")
            XCTAssertFalse(req.httpShouldHandleCookies)
            return (200,body,["Content-Type":"application/json","Cache-Control":calls==1 ? "private, no-store":"x-no-store"])
        }
        let result=try await client.projectPrice(organization:"org",itemId:item.id,input:request)
        XCTAssertFalse(result.priceApplied)
        do { _=try await client.projectPrice(organization:"org",itemId:item.id,input:request); XCTFail() } catch {}
        XCTAssertEqual(calls,2)
    }
}

@MainActor private final class PricePlanStub: CatalogPricePlanRepository {
    var scope="scope"
    var keys=[String]()
    var report: CatalogPricePlanHistory?
    var reply: CatalogPricePlan?
    var failure: AdminCatalogPriceError?
    var after: (() -> Void)?
    func context(organizationId:String) throws -> String { scope }
    func projectPrice(organization:String,itemId:String,input:CatalogFuturePriceInput) async throws -> CatalogFuturePrice {
        throw AdminCatalogPriceError.invalidProposal
    }
    func plans(_ target:CatalogFuturePriceTarget) async throws -> CatalogPricePlanHistory { try XCTUnwrap(report) }
    func perform(_ target:CatalogFuturePriceTarget,command:CatalogPricePlanCommand) async throws -> CatalogPricePlan {
        keys.append(command.key); after?()
        if let failure { throw failure }
        return try XCTUnwrap(reply)
    }
}

extension AdminCatalogPriceTests {
    private func planSample(_ session:String="scope") throws -> (CatalogFuturePriceTarget,CatalogPricePlanCommand,CatalogPricePlan) {
        let item=try priceTestItem()
        let target=CatalogFuturePriceTarget(organization:"org",membership:"member",session:session,item:item)
        let request=try CatalogFuturePriceInput.make(item:item,amount:"7.25",date:Date(timeIntervalSinceNow:5000))
        let raw=try futurePriceSample(item,request,top:["reviewToken":String(repeating:"b",count:64)])
        let cmd=try CatalogPricePlanCommand(target,proposal:request,preview:raw,reason:"Nueva temporada")
        let plan=CatalogPricePlan(schemaVersion:1,organizationId:"org",itemId:item.id,actorMembershipId:"member",
            auditId:priceTestKey,requestKey:cmd.key,recordedAt:priceTestTime(-100),state:.scheduled,priceApplied:false,
            planId:priceTestKey,scheduledAt:priceTestTime(-101),scheduledBy:"member",impactHash:raw.impactHash,impact:raw.impact,
            reason:cmd.reason,cancelReason:nil,priceReceipt:nil)
        return (target,cmd,plan)
    }

    private func planHistory(_ target:CatalogFuturePriceTarget,_ rows:[CatalogPricePlan]) -> CatalogPricePlanHistory {
        .init(schemaVersion:1,organizationId:"org",actorMembershipId:"member",itemId:target.id,asOf:priceTestTime(0),
              events:rows,hasMore:false,readOnly:true)
    }

    func testPriceScheduleRequiresSignedFreshReviewAndSendsExactProposal() throws {
        let (target,cmd,p)=try planSample()
        try cmd.check(p)
        XCTAssertEqual(cmd.body["confirmation"],"SCHEDULE")
        XCTAssertEqual(cmd.body.count,9)
        XCTAssertEqual(cmd.body["newAmount"],"7.250000")
        XCTAssertEqual(cmd.body["reasonBase64"],Data("Nueva temporada".utf8).base64EncodedString())
        let req=try CatalogFuturePriceInput.make(item:target.item,amount:"7.25",date:Date(timeIntervalSinceNow:4000))
        let unsigned=try futurePriceSample(target.item,req)
        XCTAssertThrowsError(try CatalogPricePlanCommand(target,proposal:req,preview:unsigned,reason:"Prueba"))
        let signed=try altered(unsigned,"reviewToken",String(repeating:"c",count:64))
        for bad in ["ab"," con espacio","a\nb",String(repeating:"s",count:2049)] {
            XCTAssertThrowsError(try CatalogPricePlanCommand(target,proposal:req,preview:signed,reason:bad))
        }
        XCTAssertThrowsError(try CatalogPricePlanCommand(target,proposal:req,preview:signed,reason:"Prueba",now:Date(timeIntervalSinceNow:305)))
    }

    func testPriceScheduleBindsReceiptKeyActorImpactAndStateAndChecksOrdering() throws {
        let (target,cmd,p)=try planSample()
        let cases:[(String,Any)]=[("requestKey",priceTestKey),("priceApplied",true),("planId",UUID().uuidString.lowercased()),
            ("reason","Otro motivo"),("organizationId","other"),("itemId","other"),("actorMembershipId","other"),
            ("schemaVersion",2),("impactHash",String(repeating:"a",count:64)),("cancelReason","Otra promoción"),
            ("recordedAt",priceTestTime(-120))]
        for (key,value) in cases { XCTAssertThrowsError(try cmd.check(altered(p,key,value)),key) }
        let h=planHistory(target,[p]); try h.validate(target)
        XCTAssertFalse(h.due)
        XCTAssertThrowsError(try CatalogPricePlanCommand(target,history:h,action:.activate))
        XCTAssertThrowsError(try CatalogPricePlanCommand(target,history:h,action:.cancel,reason:""))
        XCTAssertThrowsError(try planHistory(target,[p,p]).validate(target))
        XCTAssertThrowsError(try altered(h,"actorMembershipId","other").validate(target))
        XCTAssertThrowsError(try altered(h,"readOnly",false).validate(target))
    }

    func testPriceScheduleCancelKeepsTheReviewedProposalAndClosesItOnce() throws {
        let (target,_,p)=try planSample()
        let cmd=try CatalogPricePlanCommand(target,history:planHistory(target,[p]),action:.cancel,reason:"Cambio de fecha")
        XCTAssertEqual(Set(cmd.body.keys),["confirmation","reasonBase64","impactHash","planId"])
        let closed=CatalogPricePlan(schemaVersion:1,organizationId:"org",itemId:target.id,actorMembershipId:"member",
            auditId:UUID().uuidString.lowercased(),requestKey:cmd.key,recordedAt:priceTestTime(-10),state:.cancelled,priceApplied:false,
            planId:p.planId,scheduledAt:p.scheduledAt,scheduledBy:p.scheduledBy,impactHash:p.impactHash,impact:p.impact,
            reason:p.reason,cancelReason:cmd.reason,priceReceipt:nil)
        try cmd.check(closed)
        let history=planHistory(target,[closed,p])
        try history.validate(target)
        XCTAssertNil(history.open)
        XCTAssertThrowsError(try CatalogPricePlanCommand(target,history:history,action:.cancel,reason:"Otro cambio"))
        XCTAssertThrowsError(try cmd.check(altered(closed,"cancelReason","Diferente")))
        XCTAssertThrowsError(try planHistory(target,[closed]).validate(target))
    }

    func testPriceScheduleActivationChecksDueTimeAndTheCanonicalPriceReceipt() throws {
        let (target,_,p)=try planSample()
        let when=CatalogFuturePriceInput.stamp(Date(timeIntervalSinceNow:-35))
        let open=try altered(p,"impact",JSONSerialization.jsonObject(with:JSONEncoder().encode(altered(p.impact,"effectiveAt",when))))
        let history=planHistory(target,[open])
        XCTAssertTrue(history.due)
        let cmd=try CatalogPricePlanCommand(target,history:history,action:.activate)
        XCTAssertEqual(Set(cmd.body.keys),["confirmation","impactHash","planId"])
        let audit=UUID().uuidString.lowercased()
        let receipt=AdminCatalogPriceReceipt(schemaVersion:1,organizationId:"org",itemId:target.id,previewId:priceTestKey,
            previewHash:String(repeating:"b",count:64),requestKey:audit,commandId:priceTestKey,auditId:priceTestKey,
            priceHistoryId:"price_"+String(repeating:"a",count:32),
            catalogRevision:"price:3:"+priceTestKey.replacingOccurrences(of:"-",with:""),catalogRevisionId:priceTestKey,
            previousVersion:1,version:2,oldAmount:"0.000000",newAmount:"7.250000",currency:"USD",reason:p.reason,
            effectiveMode:"ON_CONFIRMATION",effectiveAt:priceTestTime(-10),priceApplied:true)
        let final=CatalogPricePlan(schemaVersion:1,organizationId:"org",itemId:target.id,actorMembershipId:"member",auditId:audit,
            requestKey:cmd.key,recordedAt:priceTestTime(-5),state:.applied,priceApplied:true,planId:p.planId,
            scheduledAt:p.scheduledAt,scheduledBy:p.scheduledBy,impactHash:p.impactHash,impact:open.impact,
            reason:p.reason,cancelReason:nil,priceReceipt:receipt)
        try cmd.check(final)
        try planHistory(target,[final,open]).validate(target)
        XCTAssertThrowsError(try cmd.check(altered(final,"priceReceipt",NSNull())))
        for (name,value) in [("effectiveAt",priceTestTime(-40)),("requestKey",priceTestKey),("newAmount","7.250001")] {
            let corrupt=try altered(receipt,name,value)
            let data=try JSONSerialization.jsonObject(with:JSONEncoder().encode(corrupt))
            XCTAssertThrowsError(try cmd.check(altered(final,"priceReceipt",data)))
        }
    }

    func testPriceScheduleRecoversAnUncertainReceiptWithoutSendingAgain() async throws {
        let (target,cmd,p)=try planSample()
        let repo=PricePlanStub(); repo.failure = .unavailable
        let model=CatalogPriceScheduleModel()
        await model.send(cmd,target:target,repository:repo)
        XCTAssertEqual(model.uncertain?.key,cmd.key)
        let (_,other,_)=try planSample()
        await model.send(other,target:target,repository:repo)
        XCTAssertEqual(repo.keys,[cmd.key])
        repo.report=planHistory(target,[p])
        await model.refresh(target,repository:repo)
        XCTAssertEqual(model.history?.open,p); XCTAssertNil(model.uncertain); XCTAssertEqual(repo.keys,[cmd.key])
    }

    func testPriceScheduleRetriesOneKeyAndDiscardsResultsWhenTheSessionChanges() async throws {
        let (target,cmd,p)=try planSample()
        let repo=PricePlanStub(); let model=CatalogPriceScheduleModel()
        repo.failure = .unavailable
        await model.send(cmd,target:target,repository:repo)
        repo.failure=nil; repo.reply=p; repo.report=planHistory(target,[p])
        await model.send(try XCTUnwrap(model.uncertain),target:target,repository:repo)
        XCTAssertEqual(repo.keys,[cmd.key,cmd.key])
        XCTAssertEqual(model.history?.open,p); XCTAssertNil(model.uncertain)
        repo.after={ [weak repo] in repo?.scope="changed" }
        await model.send(cmd,target:target,repository:repo)
        XCTAssertNil(model.history); XCTAssertNil(model.uncertain)
        await model.send(cmd,target:target,repository:repo)
        XCTAssertEqual(repo.keys.count,3)
        XCTAssertFalse(model.busy)
    }

    func testPriceScheduleTransportSeparatesHistoryAndMutationAndRequiresNoStore() async throws {
        let client=remote(InMemoryAuthTokenStore(tokens:tokens()),InMemoryOrganizationSelectionStore(selectedOrganizationId:"org"))
        let (target,cmd,p)=try planSample(client.context(organizationId:"org"))
        let page=try JSONEncoder().encode(planHistory(target,[p]))
        let scheduled=try JSONEncoder().encode(p)
        defer { PriceTestURLProtocol.handler=nil }
        var calls=0
        PriceTestURLProtocol.handler={ request in
            calls+=1
            let read=calls==1
            let suffix=read ? "future-price-plans" : "future-price-schedules"
            XCTAssertEqual(request.url?.path,"/api/v1/admin/catalog/control/items/"+target.id+"/"+suffix)
            XCTAssertEqual(request.httpMethod,"POST")
            XCTAssertEqual(request.value(forHTTPHeaderField:"Idempotency-Key"),read ? nil : cmd.key)
            XCTAssertNil(request.value(forHTTPHeaderField:"X-Branch-Id"))
            XCTAssertFalse(request.httpShouldHandleCookies)
            return (200,read ? page : scheduled,["Content-Type":"application/json","Cache-Control":calls==3 ? "x-no-store":"no-store"])
        }
        let list=try await client.plans(target)
        XCTAssertEqual(list.open,p)
        let result=try await client.perform(target,command:cmd)
        XCTAssertEqual(result,p)
        do { _=try await client.perform(target,command:cmd); XCTFail() } catch {}
        XCTAssertEqual(calls,3)
    }
}

@MainActor private final class CatalogPolicyStub: CatalogPolicyRepository {
    var session="scope"
    var output=[CatalogPolicyOperation:Data]()
    var keys=[String]()
    var failure: AdminCatalogControlError?
    var after: (() -> Void)?
    func context(organizationId:String) throws -> String { session }
    func productReference(organizationId:String,after:String?) async throws -> CatalogProductReferencePage {
        try JSONDecoder().decode(CatalogProductReferencePage.self,from:importReferenceSample())
    }
    func catalogPolicy(_ target: CatalogPolicyTarget, path: CatalogPolicyPath, operation: CatalogPolicyOperation,
                       body: [String:String], key: String?) async throws -> Data {
        if let key { keys.append(key) }
        after?()
        if let failure { throw failure }
        return try XCTUnwrap(output[operation])
    }
}

extension AdminCatalogQuantityTests {
    private func unitReview(_ session:String="scope",changes:[String:Any]=[:],top:[String:Any]=[:]) throws ->
        (CatalogPolicyTarget,CatalogPolicyReview<CatalogUnitAssignment>) {
        let item=try priceTestItem()
        let target=CatalogPolicyTarget(organization:"org",membership:"member",session:session,item:item)
        let catalog=try XCTUnwrap(JSONSerialization.jsonObject(with:importReferenceSample()) as? [String:Any])
        let unit=try XCTUnwrap((catalog["units"] as? [[String:Any]])?.first)
        var impact:[String:Any]=["itemId":item.id,"expectedVersion":1,"itemType":item.type,"sourceType":item.sourceType,
             "status":item.status,"activityId":item.activityId,"previousCode":NSNull(),"unit":unit,"decimalScale":0,
             "stockReferences":3,"saleReferences":0,"purchaseReferences":0,"otherDocuments":0,"conversionReferences":0,
             "historicalAmounts":"UNCHANGED","stockChanges":false,"automaticConversion":false,"blockers":[String]()]
        for (k,v) in changes { impact[k]=v }
        var json:[String:Any]=["schemaVersion":1,"organizationId":"org","actorMembershipId":"member","itemId":item.id,
            "policy":"unit-assignment","asOf":priceTestTime(-10),"readOnly":true,"canConfirm":true,"impact":impact,
            "impactHash":String(repeating:"a",count:64),"reviewToken":String(repeating:"e",count:64)]
        for (k,v) in top { json[k]=v }
        let data=try JSONSerialization.data(withJSONObject:json)
        return (target,try JSONDecoder().decode(CatalogPolicyReview<CatalogUnitAssignment>.self,from:data))
    }
    private func unitCommand(_ target:CatalogPolicyTarget,_ review:CatalogPolicyReview<CatalogUnitAssignment>) throws ->
        CatalogPolicyCommand<CatalogUnitAssignment> {
        try .init(target,review:review,input:review.impact.input,reason:"Asignación de unidad")
    }
    private func unitEvent(_ cmd:CatalogPolicyCommand<CatalogUnitAssignment>) -> CatalogPolicyReceipt<CatalogUnitAssignment> {
        let x=cmd.review
        return .init(schemaVersion:1,organizationId:"org",actorMembershipId:"member",itemId:x.itemId,policy:.unit,
            auditId:priceTestKey,requestKey:cmd.id,impact:x.impact,impactHash:x.impactHash,reason:cmd.reason,
            result:.init(version:2,revisionId:UUID().uuidString.lowercased(),appliedAt:priceTestTime(-5),
                         unitAssigned:true,unitCode:x.impact.unit.code,preservedOtherFields:true))
    }

    func testUnitAssignmentReviewBindsCodeVersionActivityAndNoConversion() throws {
        let (target,review)=try unitReview()
        let cmd=try unitCommand(target,review)
        XCTAssertEqual(cmd.body.count,8); XCTAssertEqual(cmd.body["confirmation"],"ASSIGN")
        XCTAssertEqual(cmd.body["unitCode"],"unit_001"); XCTAssertEqual(cmd.body["unitVersion"],"1")
        XCTAssertEqual(cmd.body["reasonBase64"],Data(cmd.reason.utf8).base64EncodedString())
        try cmd.check(unitEvent(cmd),for:target)
        let cases:[[String:Any]]=[["itemId":"another"],["expectedVersion":2],["activityId":"external"],
            ["previousCode":"kg"],["branchId":"branch"],["sourceType":"ADOPTED"],["stockChanges":true],
            ["historicalAmounts":"REPLACED"],["automaticConversion":true],["saleReferences":-1],
            ["otherDocuments":1],["conversionReferences":1],["decimalScale":13]]
        for edits in cases {
            let (_,bad)=try unitReview(changes:edits)
            XCTAssertThrowsError(try unitCommand(target,bad))
        }
        XCTAssertThrowsError(try review.validate(target,input:["unitCode":"other"]))
        XCTAssertThrowsError(try CatalogPolicyCommand(target,review:review,input:review.impact.input,reason:"a"))
    }

    func testUnitAssignmentRefusesExpiredAndUnsignedOrMismatchedApproval() throws {
        let (target,_)=try unitReview()
        let cases:[[String:Any]]=[["reviewToken":NSNull()],["reviewToken":"bad"],["canConfirm":false],
            ["policy":"unit-assignment","itemId":"other"],["organizationId":"other"],["actorMembershipId":"other"],
            ["asOf":priceTestTime(-400)],["readOnly":false],["impactHash":String(repeating:"a",count:63)]]
        for edits in cases {
            let (_,bad)=try unitReview(top:edits)
            XCTAssertThrowsError(try unitCommand(target,bad))
        }
    }

    func testUnitAssignmentDisplaysStockConflictButCannotConfirm() throws {
        let (target,blocked)=try unitReview(changes:["blockers":["STOCK_UNIT"]],top:["reviewToken":NSNull(),"canConfirm":false])
        try blocked.validate(target,input:blocked.impact.input)
        XCTAssertEqual(blocked.impact.blockers,[.stock])
        XCTAssertThrowsError(try unitCommand(target,blocked))
    }

    func testUnitAssignmentRejectsReceiptRewritingVersionsPricesOrOtherFields() throws {
        let (target,review)=try unitReview()
        let cmd=try unitCommand(target,review)
        let data=try JSONEncoder().encode(unitEvent(cmd))
        let edits:[[String:Any]]=[["version":1],["unitAssigned":false],["unitCode":"kg"],["preservedOtherFields":false],
            ["revisionId":"bad"],["appliedAt":priceTestTime(-600)]]
        for change in edits {
            var wire=try XCTUnwrap(JSONSerialization.jsonObject(with:data) as? [String:Any])
            var result=try XCTUnwrap(wire["result"] as? [String:Any])
            for (k,v) in change { result[k]=v }
            wire["result"]=result
            let bad=try JSONDecoder().decode(CatalogPolicyReceipt<CatalogUnitAssignment>.self,from:JSONSerialization.data(withJSONObject:wire))
            XCTAssertThrowsError(try cmd.check(bad,for:target))
        }
        XCTAssertThrowsError(try cmd.check(unitEvent(unitCommand(target,review)),for:target))
    }

    func testUnitAssignmentRestoresLostResponseAndSuppressesASecondConfirmation() async throws {
        let (target,review)=try unitReview()
        let repo=CatalogPolicyStub()
        let model=CatalogPolicyModel<CatalogUnitAssignment>()
        repo.output[.review]=try JSONEncoder().encode(review)
        await model.preview(target,repository:repo,input:review.impact.input) { _ in }
        let cmd=try unitCommand(target,XCTUnwrap(model.review))
        repo.failure = .unavailable
        await model.confirm(target,repository:repo,command:cmd)
        XCTAssertEqual(model.uncertain?.id,cmd.id)
        await model.confirm(target,repository:repo,command:try unitCommand(target,review))
        XCTAssertEqual(repo.keys,[cmd.id])
        repo.failure=nil
        let event=unitEvent(cmd)
        let history=CatalogPolicyHistory<CatalogUnitAssignment>(schemaVersion:1,organizationId:"org",actorMembershipId:"member",
                itemId:target.id,policy:.unit,readOnly:true,asOf:priceTestTime(0),hasMore:false,events:[event])
        repo.output[.history]=try JSONEncoder().encode(history)
        await model.load(target,repository:repo)
        XCTAssertEqual(model.receipt,event); XCTAssertNil(model.uncertain)
        await model.confirm(target,repository:repo,command:cmd)
        XCTAssertEqual(repo.keys,[cmd.id])
    }

    func testUnitAssignmentRetriesTheSameKeyAndRejectsAnotherSession() async throws {
        let (target,review)=try unitReview()
        let repo=CatalogPolicyStub()
        let model=CatalogPolicyModel<CatalogUnitAssignment>()
        repo.output[.review]=try JSONEncoder().encode(review)
        await model.preview(target,repository:repo,input:review.impact.input) { _ in }
        let cmd=try unitCommand(target,review)
        repo.failure = .unavailable
        await model.confirm(target,repository:repo,command:cmd)
        repo.failure=nil; repo.output[.confirm]=try JSONEncoder().encode(unitEvent(cmd))
        repo.after={ [weak repo] in repo?.session="changed" }
        await model.confirm(target,repository:repo,command:cmd)
        XCTAssertNil(model.uncertain); XCTAssertNil(model.review); XCTAssertNil(model.receipt)
        XCTAssertEqual(repo.keys,[cmd.id,cmd.id])
        await model.preview(target,repository:repo,input:review.impact.input) { _ in }
        XCTAssertNil(model.review); XCTAssertNotNil(model.message)
    }

    func testUnitAssignmentTransportUsesOrganizationScopeAndSeparateMutationKey() async throws {
        let client=RemoteAdminCatalogControlRepository(baseURL:URL(string:"https://nexo.example.invalid")!,
            tokenStore:InMemoryAuthTokenStore(tokens:tokens()),organizationStore:InMemoryOrganizationSelectionStore(selectedOrganizationId:"org"),
            protocolClasses:[PriceTestURLProtocol.self])
        let (target,review)=try unitReview(client.context(organizationId:"org"))
        let cmd=try unitCommand(target,review)
        let page=try JSONEncoder().encode(review)
        let receipt=try JSONEncoder().encode(unitEvent(cmd))
        var calls=0
        defer { PriceTestURLProtocol.handler=nil }
        PriceTestURLProtocol.handler={ request in
            calls+=1
            let read=calls==1
            let suffix=read ? "previews" : "confirmations"
            XCTAssertEqual(request.url?.path,"/api/v1/admin/catalog/control/items/"+target.id+"/unit-assignment-"+suffix)
            XCTAssertEqual(request.value(forHTTPHeaderField:"Idempotency-Key"),read ? nil : cmd.id)
            XCTAssertNil(request.value(forHTTPHeaderField:"X-Branch-Id"))
            XCTAssertEqual(request.value(forHTTPHeaderField:"X-Organization-Id"),"org")
            XCTAssertFalse(request.httpShouldHandleCookies)
            return (200,read ? page : receipt,["Content-Type":"application/json","Cache-Control":calls==3 ? "x-no-store":"no-store"])
        }
        _=try await client.catalogPolicy(target,path:.unit,operation:.review,body:review.impact.input,key:nil)
        _=try await client.catalogPolicy(target,path:.unit,operation:.confirm,body:cmd.body,key:cmd.id)
        do { _=try await client.catalogPolicy(target,path:.unit,operation:.confirm,body:cmd.body,key:cmd.id); XCTFail() } catch {}
        do { _=try await client.catalogPolicy(target,path:.unit,operation:.review,body:cmd.body,key:cmd.id); XCTFail() } catch {}
        XCTAssertEqual(calls,3)
    }
}

@MainActor private final class PackagingDirectoryStub: AdminCatalogQuantityRepository {
    var session="scope"
    var responses=[Data]()
    var cursors=[String?]()
    func context(organizationId:String) throws -> String { session }
    func read(organizationId:String,mode:AdminCatalogQuantityMode,query:String,after:String?) async throws -> AdminCatalogQuantityPage {
        cursors.append(after)
        guard !responses.isEmpty else { throw AdminCatalogControlError.invalidResponse }
        return try JSONDecoder().decode(AdminCatalogQuantityPage.self,from:responses.removeFirst())
    }
}

extension AdminCatalogQuantityTests {
    private func packagingReview(_ session: String="scope",changes: [String:Any]=[:],top: [String:Any]=[:]) throws ->
        (CatalogPolicyTarget,CatalogPolicyReview<CatalogPackaging>) {
        var object=try XCTUnwrap(JSONSerialization.jsonObject(with:catalogSample()) as? [String:Any])
        var rows=try XCTUnwrap(object["items"] as? [[String:Any]])
        rows[0]["unitCode"]="each"; rows[0]["id"]="product"; object["items"]=rows
        let item=try JSONDecoder().decode(AdminCatalogControlPage.self,from:JSONSerialization.data(withJSONObject:object)).items[0]
        let target=CatalogPolicyTarget(organization:"org",membership:"member",session:session,item:item)
        var x:[String:Any]=["itemId":item.id,"itemType":item.type,"expectedVersion":1,"activityId":item.activityId,
            "previousVersion":0,"packageVersion":1,"code":"BOX_12","containedQuantity":"12","barcode":"12345678",
            "validFrom":CatalogFuturePriceInput.stamp(Date().addingTimeInterval(3600)),
            "validUntil":CatalogFuturePriceInput.stamp(Date().addingTimeInterval(7200)),
            "catalogUnit":["id":"unit-each","code":"each","version":1,"decimalScale":12,"type":"COUNT","allowsDecimal":true],
            "packagingUnit":["id":quantityID(100),"code":"BOX","version":1,"decimalScale":0,"category":"PACKAGING"],
            "containedUnit":["id":quantityID(1),"code":"EACH","version":2,"decimalScale":0,"category":"COUNT"],
            "stockReferences":2,"saleReferences":0,"purchaseReferences":0,"otherDocuments":0,"conversionReferences":0,
            "historicalAmounts":"UNCHANGED","stockChanges":false,"automaticConversion":false,"blockers":[String]()]
        for (k,v) in changes { x[k]=v }
        var page:[String:Any]=["schemaVersion":1,"organizationId":"org","actorMembershipId":"member","itemId":item.id,
            "policy":"operational-packaging","asOf":priceTestTime(-10),"readOnly":true,"canConfirm":true,"impact":x,
            "impactHash":String(repeating:"e",count:64),"reviewToken":String(repeating:"f",count:64)]
        for (k,v) in top { page[k]=v }
        return (target,try JSONDecoder().decode(CatalogPolicyReview<CatalogPackaging>.self,from:JSONSerialization.data(withJSONObject:page)))
    }
    private func packagingReceipt(_ cmd: CatalogPolicyCommand<CatalogPackaging>,version: Int=1,duplicate: Bool=false)
        -> CatalogPolicyReceipt<CatalogPackaging> {
        let x=cmd.review
        return .init(schemaVersion:1,organizationId:"org",actorMembershipId:"member",itemId:x.itemId,policy:.packaging,
            auditId:priceTestKey,requestKey:cmd.id,impact:x.impact,impactHash:x.impactHash,reason:cmd.reason,
            result:.init(appliedAt:priceTestTime(-5),productVersion:1,code:x.impact.code,packageVersion:version,
                configurationApplied:true,historicalAmounts:"UNCHANGED",revisionId:quantityID(40),packagingId:quantityID(41),
                conversionId:quantityID(duplicate ? 41 : 42),snapshotId:quantityID(43),commandId:quantityID(44),
                definitionAuditId:quantityID(45),definitionHash:String(repeating:"b",count:64)))
    }

    func testOperationalPackagingDraftPreservesAllDigitsAndRestrictsDatesAndBarcode() throws {
        let (target,_)=try packagingReview()
        let unit=AdminCatalogQuantityUnit(id:quantityID(100),code:"BOX",category:"PACKAGING",symbol:"cj",decimalScale:0,
            roundingMode:"UNNECESSARY",status:"ACTIVE",version:1,validFrom:priceTestTime(-90),validUntil:nil,effectiveNow:true)
        var draft=CatalogPackagingDraft(code:"BOX_12",barcode:"01234567",quantity:"123456789012345678,012345678912",selection:unit.id)
        let input=try draft.input(target.item,unit:unit)
        XCTAssertEqual(input["containedQuantity"],"123456789012345678.012345678912")
        XCTAssertEqual(input["barcode"],"01234567"); XCTAssertEqual(input.count,7)
        for amount in ["0","0.0","-2","02","3,1.0","1e5","2.0000000000001","1234567890123456789"] {
            draft.quantity=amount; XCTAssertThrowsError(try draft.input(target.item,unit:unit))
        }
        draft.quantity="3"; draft.barcode="123"
        XCTAssertThrowsError(try draft.input(target.item,unit:unit))
        draft.barcode=""; draft.end=draft.start
        XCTAssertThrowsError(try draft.input(target.item,unit:unit))
        draft.start=Date().addingTimeInterval(-1)
        XCTAssertThrowsError(try draft.input(target.item,unit:unit))
    }

    func testOperationalPackagingReviewRequiresExactUnitAndEffectBeforeConfirmation() throws {
        let (target,review)=try packagingReview()
        try review.validate(target,input:review.impact.input)
        for change: [String:Any] in [["branchId":"other"],["expectedVersion":2],["stockChanges":true],["automaticConversion":true],
                ["previousVersion":1],["containedQuantity":"12.1"],["historicalAmounts":"RECALCULATED"],["conversionReferences":-1],
                ["validUntil":review.impact.validFrom],["containedUnit":NSNull()],["catalogUnit":NSNull()],
                ["containedUnit":["id":quantityID(1),"code":"EACH","version":2,"decimalScale":0,"category":"MASS"]],
                ["containedUnit":["id":quantityID(1),"code":"OTHER","version":2,"decimalScale":0,"category":"COUNT"]]] {
            let (_,wrong)=try packagingReview(changes:change)
            XCTAssertThrowsError(try wrong.validate(target,input:wrong.impact.input))
        }
        var changed=review.impact.input; changed["containedQuantity"]="24"
        XCTAssertThrowsError(try review.validate(target,input:changed))
    }

    func testOperationalPackagingBlockedReviewKeepsReasonsAndNeverBuildsACommand() throws {
        let (target,review)=try packagingReview(changes:["blockers":["OVERLAP","RULE_VERSION"],"conversionReferences":1],
            top:["canConfirm":false,"reviewToken":NSNull()])
        try review.validate(target,input:review.impact.input)
        XCTAssertEqual(review.impact.blockers,[.overlap,.rule])
        XCTAssertThrowsError(try CatalogPolicyCommand(target,review:review,input:review.impact.input,reason:"Nuevas fechas"))
    }

    func testOperationalPackagingReceiptBindsDefinitionAndCommercialVersion() throws {
        let (target,review)=try packagingReview()
        XCTAssertThrowsError(try CatalogPolicyCommand(target,review:review,input:review.impact.input,reason:"corto"))
        let cmd=try CatalogPolicyCommand(target,review:review,input:review.impact.input,reason:"Nueva presentación")
        XCTAssertEqual(cmd.body.count,12); XCTAssertEqual(cmd.body["confirmation"],"DEFINE_PACKAGING")
        XCTAssertNil(cmd.body["productId"]); XCTAssertNil(cmd.body["containedUnitId"])
        try cmd.check(packagingReceipt(cmd),for:target)
        XCTAssertThrowsError(try cmd.check(packagingReceipt(cmd,version:2),for:target))
        XCTAssertThrowsError(try cmd.check(packagingReceipt(cmd,duplicate:true),for:target))
    }

    func testOperationalPackagingDirectoryRequiresSameMemberAndReadsEveryPage() async throws {
        let (target,_)=try packagingReview()
        let repo=PackagingDirectoryStub()
        var unit=quantityUnit(100); unit["category"]="PACKAGING"
        var last=try XCTUnwrap(JSONSerialization.jsonObject(with:quantitySample()) as? [String:Any]); last["units"]=[unit]
        var page=try XCTUnwrap(JSONSerialization.jsonObject(with:packagingSample()) as? [String:Any])
        var product=try XCTUnwrap(page["product"] as? [String:Any])
        product["catalogUnit"]=["id":"unit-each","code":"each","name":"Unidad","status":"ACTIVE","version":1] as [String:Any]
        page["product"]=product
        repo.responses=[quantitySample(count:25,more:true),try JSONSerialization.data(withJSONObject:last),try JSONSerialization.data(withJSONObject:page)]
        let directory=try await CatalogPackagingDirectory.load(target,from:repo)
        XCTAssertEqual(repo.cursors,[nil,quantityID(25),nil])
        XCTAssertEqual(directory.units.map(\.id),[quantityID(100)])
        XCTAssertEqual(directory.latest["CAJA_6"]?.quantityTitle,"6")
        last["actorMembershipId"]="other"; repo.responses=[try JSONSerialization.data(withJSONObject:last)]
        do { _=try await CatalogPackagingDirectory.load(target,from:repo); XCTFail() } catch {}
        repo.session="other"; repo.responses=[quantitySample()]
        do { _=try await CatalogPackagingDirectory.load(target,from:repo); XCTFail() } catch {}
        XCTAssertEqual(repo.responses.count,1)
    }

    func testOperationalPackagingRecoversReceiptDuringHistoryReloadWithoutReposting() async throws {
        let (target,review)=try packagingReview()
        let repo=CatalogPolicyStub()
        let model=CatalogPolicyModel<CatalogPackaging>()
        repo.output[.review]=try JSONEncoder().encode(review)
        await model.preview(target,repository:repo,input:review.impact.input) { _ in }
        let cmd=try CatalogPolicyCommand(target,review:XCTUnwrap(model.review),input:review.impact.input,reason:"Nueva presentación")
        repo.failure = .unavailable
        await model.confirm(target,repository:repo,command:cmd)
        XCTAssertEqual(model.uncertain?.id,cmd.id)
        repo.failure=nil
        let receipt=packagingReceipt(cmd)
        let page=CatalogPolicyHistory(schemaVersion:1,organizationId:"org",actorMembershipId:"member",
            itemId:target.id,policy:.packaging,readOnly:true,asOf:priceTestTime(-1),hasMore:false,events:[receipt])
        repo.output[.history]=try JSONEncoder().encode(page)
        await model.load(target,repository:repo)
        XCTAssertNil(model.uncertain); XCTAssertEqual(model.receipt,receipt); XCTAssertEqual(repo.keys,[cmd.id])
    }

    func testOperationalPackagingTransportOmitsScopeOverridesAndUsesKeyOnlyForConfirm() async throws {
        let client=RemoteAdminCatalogControlRepository(baseURL:URL(string:"https://nexo.example.invalid")!,
            tokenStore:InMemoryAuthTokenStore(tokens:tokens()),organizationStore:InMemoryOrganizationSelectionStore(selectedOrganizationId:"org"),
            protocolClasses:[PriceTestURLProtocol.self])
        let (target,review)=try packagingReview(client.context(organizationId:"org"))
        let cmd=try CatalogPolicyCommand(target,review:review,input:review.impact.input,reason:"Registro revisado")
        let data=try JSONEncoder().encode(review); let receipt=try JSONEncoder().encode(packagingReceipt(cmd))
        var calls=0
        defer { PriceTestURLProtocol.handler=nil }
        PriceTestURLProtocol.handler={ request in
            calls+=1
            let read=calls==1
            XCTAssertEqual(request.url?.path,"/api/v1/admin/catalog/control/items/product/operational-packaging-"+(read ? "previews":"confirmations"))
            XCTAssertEqual(request.value(forHTTPHeaderField:"Idempotency-Key"),read ? nil : cmd.id)
            XCTAssertEqual(request.value(forHTTPHeaderField:"X-Organization-Id"),"org")
            XCTAssertNil(request.value(forHTTPHeaderField:"X-Branch-Id")); XCTAssertNil(request.url?.query)
            return (200,read ? data:receipt,["Content-Type":"application/json","Cache-Control":"no-store"])
        }
        _=try await client.catalogPolicy(target,path:.packaging,operation:.review,body:review.impact.input,key:nil)
        _=try await client.catalogPolicy(target,path:.packaging,operation:.confirm,body:cmd.body,key:cmd.id)
        XCTAssertEqual(calls,2)
    }
}

extension AdminCatalogQuantityTests {
    private func dependencySample(_ unit: CatalogProductUnit?=nil,changes:[String:Any]=[:],header:[String:Any]=[:]) throws ->
        (CatalogPolicyTarget,Data) {
        let item=try priceTestItem()
        let target=CatalogPolicyTarget(organization:"org",membership:"member",session:"scope",item:item)
        var row: [String:Any]=["itemId":item.id,"expectedVersion":1,"itemType":item.type,"sourceType":item.sourceType,
            "activityId":item.activityId,"status":item.status,"unitEffective":false,"hasTemplate":false,"hasFamily":false,
            "templateEffective":false,"identityMatches":false,"sourceVersionKnown":false,"sourceVersionMatches":false,
            "descriptiveUnitFields":true,"explicitComparison":unit != nil,"referenceEffective":unit != nil,
            "stockUnitCode":"each","tracksInventory":true,"balanceCount":2,"trackedUnits":0,"lotCount":0,
            "stockReferences":3,"saleReferences":1,"purchaseReferences":2,"otherDocuments":1,"conversionReferences":0,
            "activeRules":0,"approvalPolicy":"MISSING","operationalMatches":0,"stockChanges":false,"automaticConversion":false,
            "historicalAmounts":"UNCHANGED"]
        if let unit {
            row["referenceCode"]=unit.code; row["referenceVersion"]=unit.version; row["referenceType"]=unit.type
            row["differentStock"]=0; row["differentSales"]=1; row["differentPurchases"]=0
        }
        for (k,v) in changes { row[k]=v }
        var page:[String:Any]=["schemaVersion":1,"organizationId":"org","actorMembershipId":"member","itemId":item.id,
            "policy":"quantity-dependencies","asOf":priceTestTime(-5),"readOnly":true,"canConfirm":false,"impact":row,
            "impactHash":String(repeating:"d",count:64)]
        for (k,v) in header { page[k]=v }
        return (target,try JSONSerialization.data(withJSONObject:page))
    }

    private var dependencyUnit: CatalogProductUnit {
        .init(id:"unit-each",code:"each",name:"Unidad",type:"COUNT",version:1,validFrom:priceTestTime(-500),validUntil:nil)
    }

    func testUnitUsageDistinguishesUnknownComparisonFromZeroDifferences() async throws {
        let (target,data)=try dependencySample()
        let repo=CatalogPolicyStub(); repo.output[.review]=data
        let unknown=try await CatalogQuantityComparison.read(target,from:repo,unit:nil)
        XCTAssertNil(unknown.differentSales); XCTAssertNil(unknown.referenceCode)
        XCTAssertEqual(unknown.stockUnitCode,"each")
        XCTAssertEqual(CatalogQuantityDependencies.input(target,unit:nil),["expectedVersion":"1","referenceCode":"","referenceVersion":""])
        repo.output[.review]=try dependencySample(dependencyUnit).1
        let value=try await CatalogQuantityComparison.read(target,from:repo,unit:dependencyUnit)
        XCTAssertEqual(value.differentStock,0); XCTAssertEqual(value.differentSales,1)
        XCTAssertNil(value.unitCode); XCTAssertTrue(value.explicitComparison)
        XCTAssertTrue(repo.keys.isEmpty)
    }

    func testUnitUsageRejectsMissingCountsMismatchedVersionAndForgedScope() async throws {
        let repo=CatalogPolicyStub()
        for change: [String:Any] in [["stockChanges":true],["differentPurchases":3],["differentStock":-1],
              ["differentSales":NSNull()],["expectedVersion":4],["referenceVersion":2],["referenceCode":"case"],
              ["hasTemplate":true],["branchId":"other"],["approvalVersion":1],["activeRules":1],["operationalMatches":1]] {
            let (target,data)=try dependencySample(dependencyUnit,changes:change)
            repo.output[.review]=data
            do { _=try await CatalogQuantityComparison.read(target,from:repo,unit:dependencyUnit); XCTFail("Dato incoherente") } catch {}
        }
    }

    func testUnitUsageNeverAcceptsTokensOrConfirmationAccess() async throws {
        let repo=CatalogPolicyStub()
        for change: [String:Any] in [["reviewToken":String(repeating:"a",count:64)],["readOnly":false],["canConfirm":true],
                 ["actorMembershipId":"other"],["organizationId":"elsewhere"],["policy":"unit-assignment"],["asOf":priceTestTime(-400)]] {
            let (target,data)=try dependencySample(header:change)
            repo.output[.review]=data
            do { _=try await CatalogQuantityComparison.read(target,from:repo,unit:nil); XCTFail() } catch {}
        }
        XCTAssertTrue(repo.keys.isEmpty)
    }

    func testUnitUsageDetectsAmbiguousDimensionAndMissingApproval() async throws {
        let repo=CatalogPolicyStub()
        let (target,data)=try dependencySample(dependencyUnit,changes:["operationalMatches":2,"approvalPolicy":"AMBIGUOUS"])
        repo.output[.review]=data
        let ambiguous=try await CatalogQuantityComparison.read(target,from:repo,unit:dependencyUnit)
        XCTAssertTrue(ambiguous.operationalAdvice.contains("varias versiones"))
        XCTAssertEqual(ambiguous.approvalPolicy,.ambiguous)
        repo.output[.review]=try dependencySample(dependencyUnit,changes:["operationalMatches":1,"operationalVersion":1,
            "operationalCategory":"MASS","approvalPolicy":"DEFINED","approvalVersion":3]).1
        let different=try await CatalogQuantityComparison.read(target,from:repo,unit:dependencyUnit)
        XCTAssertTrue(different.operationalAdvice.contains("dimensiones"))
        XCTAssertEqual(different.approvalVersion,3)
        XCTAssertEqual(different.approvalPolicy,.defined)
    }

    func testUnitUsageRejectsContextChangeDuringResponse() async throws {
        let (target,data)=try dependencySample()
        let repo=CatalogPolicyStub(); repo.output[.review]=data; repo.after={ [weak repo] in repo?.session="other" }
        do { _=try await CatalogQuantityComparison.read(target,from:repo,unit:nil); XCTFail() }
        catch AdminCatalogControlError.contextChanged {} catch { XCTFail() }
        XCTAssertTrue(repo.keys.isEmpty)
    }

    func testUnitUsageTransportHasNoCommandKeyOrScopeOverride() async throws {
        let client=RemoteAdminCatalogControlRepository(baseURL:URL(string:"https://nexo.example.invalid")!,
            tokenStore:InMemoryAuthTokenStore(tokens:tokens()),organizationStore:InMemoryOrganizationSelectionStore(selectedOrganizationId:"org"),
            protocolClasses:[PriceTestURLProtocol.self])
        let (sample,data)=try dependencySample()
        let target=CatalogPolicyTarget(organization:"org",membership:"member",session:try client.context(organizationId:"org"),item:sample.item)
        defer { PriceTestURLProtocol.handler=nil }
        PriceTestURLProtocol.handler={ request in
            XCTAssertEqual(request.url?.path,"/api/v1/admin/catalog/control/items/"+target.id+"/quantity-dependencies-previews")
            XCTAssertNil(request.value(forHTTPHeaderField:"Idempotency-Key"))
            XCTAssertNil(request.value(forHTTPHeaderField:"X-Branch-Id")); XCTAssertNil(request.url?.query)
            return (200,data,["Content-Type":"application/json","Cache-Control":"no-store"])
        }
        let report=try await CatalogQuantityComparison.read(target,from:client,unit:nil)
        XCTAssertFalse(report.stockChanges)
    }
}

extension AdminCatalogProductImportTests {
    private func importActivationReview(session: String="scope", changes: [String:Any]=[:], top: [String:Any]=[:]) throws ->
        (CatalogPolicyTarget,CatalogPolicyReview<CatalogImportActivation>) {
        var object=try XCTUnwrap(JSONSerialization.jsonObject(with:catalogSample()) as? [String:Any])
        var rows=try XCTUnwrap(object["items"] as? [[String:Any]])
        let amount="12345678901234567890123456789012.123456"
        let data:[String:Any]=["sourceType":"IMPORTED","status":"DRAFT","sku":"PROD-1","priceAmount":amount,
                               "branchId":"branch","branchName":"Tienda","unitCode":"each","version":3]
        for (name,value) in data { rows[0][name]=value }
        object["items"]=rows
        let item=try items(JSONSerialization.data(withJSONObject:object)).items[0]
        let target=CatalogPolicyTarget(organization:"org",membership:"member",session:session,item:item)
        var value:[String:Any]=["itemId":item.id,"name":item.name,"sku":"PROD-1","itemType":"PRODUCT","sourceType":"IMPORTED",
            "expectedVersion":3,"branchId":"branch","branchName":"Tienda","activityId":item.activityId,
            "taxProfileId":"profile","taxProfileName":"Inventario","unitCode":"each","unitName":"Unidad","unitVersion":1,
            "amount":amount,"currency":"USD","originalAmount":"3.000000","priceChanges":2,"line":2,
            "batchId":UUID().uuidString.lowercased(),"registrationAuditId":UUID().uuidString.lowercased(),
            "previousStatus":"DRAFT","status":"ACTIVE","visibility":"PRIVATE","stockChanges":false,
            "externalPublication":false,"undoBatchAvailableAfterActivation":false,"blockers":[String]()]
        for (name,field) in changes { value[name]=field }
        var json:[String:Any]=["schemaVersion":1,"organizationId":"org","actorMembershipId":"member","itemId":item.id,
            "policy":"import-activation","asOf":priceTestTime(-15),"impact":value,"readOnly":true,"canConfirm":true,
            "impactHash":String(repeating:"a",count:64),"reviewToken":String(repeating:"e",count:64)]
        for (name,field) in top { json[name]=field }
        let review=try JSONDecoder().decode(CatalogPolicyReview<CatalogImportActivation>.self,
                                            from:JSONSerialization.data(withJSONObject:json))
        return (target,review)
    }

    private func importActivationEvent(_ command: CatalogPolicyCommand<CatalogImportActivation>,version: Int=4,
                                       visibility: String="PRIVATE") -> CatalogPolicyReceipt<CatalogImportActivation> {
        let review=command.review
        return .init(schemaVersion:1,organizationId:"org",actorMembershipId:"member",itemId:review.itemId,policy:.importActivation,
            auditId:priceTestKey,requestKey:command.id,impact:review.impact,impactHash:review.impactHash,reason:command.reason,
            result:.init(version:version,appliedAt:priceTestTime(-5),revisionId:UUID().uuidString.lowercased(),activated:true,
                         status:"ACTIVE",visibility:visibility,preservedOtherFields:true))
    }

    func testImportActivationRequiresPrivateExactItemDomainAndProvenance() throws {
        let (target,review)=try importActivationReview()
        XCTAssertTrue(CatalogImportActivation.hasHistoryOrDraft(target.item))
        XCTAssertFalse(CatalogImportActivation.hasHistoryOrDraft(try priceTestItem()))
        XCTAssertEqual(review.impact.input,["expectedVersion":"3"])
        try review.validate(target,input:review.impact.input)
        let invalid:[String:Any]=["sourceType":"ADOPTED","itemType":"SERVICE","line":1,"expectedVersion":2,
            "batchId":"wrong","registrationAuditId":"invalid","previousStatus":"ACTIVE","status":"DRAFT","visibility":"PUBLIC",
            "branchId":"another","branchName":"otra","activityId":"unknown","sku":"ANOTHER","unitCode":"case",
            "unitVersion":0,"amount":"12345678901234567890123456789012.123455","priceChanges":0,"originalAmount":"-1",
            "currency":"EUR","externalPublication":true,"stockChanges":true,"undoBatchAvailableAfterActivation":true]
        for (key,value) in invalid {
            let (_,wrong)=try importActivationReview(changes:[key:value])
            XCTAssertThrowsError(try wrong.validate(target,input:review.impact.input),key)
        }
    }

    func testImportActivationBlocksConflictsAndDoesNotAcceptHistoryWithAPublicOrExtraVersion() throws {
        for name in ["DUPLICATE_SKU","DUPLICATE_NAME","PENDING_PRICE","UNIT_DIMENSION"] {
            let (target,review)=try importActivationReview(changes:["blockers":[name]],top:["canConfirm":false,"reviewToken":NSNull()])
            try review.validate(target,input:review.impact.input)
            XCTAssertThrowsError(try CatalogPolicyCommand(target,review:review,input:review.impact.input,reason:"Confirmación"))
        }
        let (target,review)=try importActivationReview()
        let cmd=try CatalogPolicyCommand(target,review:review,input:review.impact.input,reason:"Revisado al importar")
        try cmd.check(importActivationEvent(cmd),for:target)
        XCTAssertThrowsError(try cmd.check(importActivationEvent(cmd,version:5),for:target))
        XCTAssertThrowsError(try cmd.check(importActivationEvent(cmd,visibility:"PUBLIC"),for:target))
        XCTAssertThrowsError(try CatalogPolicyCommand(target,review:review,input:review.impact.input,reason:"AB"))
        XCTAssertEqual(cmd.body["confirmation"],"ACTIVATE_PRIVATE_PRODUCT")
        XCTAssertNil(cmd.body["amount"]); XCTAssertNil(cmd.body["batchId"]); XCTAssertNil(cmd.body["visibility"])
    }

    func testImportActivationRecoversMissingReplyOnlyFromMatchingHistoryAndClearsOnSessionChange() async throws {
        let (target,review)=try importActivationReview()
        let model=CatalogPolicyModel<CatalogImportActivation>()
        let repo=CatalogPolicyStub(); repo.output[.review]=try JSONEncoder().encode(review)
        await model.preview(target,repository:repo,input:review.impact.input) { _ in }
        let cmd=try CatalogPolicyCommand(target,review:XCTUnwrap(model.review),input:review.impact.input,reason:"Revisado en tienda")
        repo.failure = .unavailable
        await model.confirm(target,repository:repo,command:cmd)
        XCTAssertEqual(model.uncertain?.id,cmd.id); XCTAssertNil(model.receipt)
        let event=importActivationEvent(cmd)
        let history=CatalogPolicyHistory(schemaVersion:1,organizationId:"org",actorMembershipId:"member",itemId:target.id,
            policy:.importActivation,readOnly:true,asOf:priceTestTime(-1),hasMore:false,events:[event])
        repo.failure=nil; repo.output[.history]=try JSONEncoder().encode(history)
        await model.load(target,repository:repo)
        XCTAssertEqual(model.receipt,event); XCTAssertNil(model.uncertain); XCTAssertEqual(repo.keys,[cmd.id])
        repo.session="changed"
        await model.load(target,repository:repo)
        XCTAssertNil(model.receipt); XCTAssertNil(model.history)
    }

    func testImportActivationTransportBindsItemAndOnlySuppliesTheKeyOnConfirmation() async throws {
        let client=referenceClient()
        let (target,review)=try importActivationReview(session:client.context(organizationId:"org"))
        let cmd=try CatalogPolicyCommand(target,review:review,input:review.impact.input,reason:"Revisado en tienda")
        defer { PriceTestURLProtocol.handler=nil }
        PriceTestURLProtocol.handler={ request in
            let key=request.value(forHTTPHeaderField:"Idempotency-Key")
            let path="/api/v1/admin/catalog/control/items/"+target.id+"/import-activation-"
            XCTAssertEqual(request.url?.path,path+(key==nil ? "previews" : "confirmations"))
            if let key { XCTAssertEqual(key,cmd.id) }
            XCTAssertNil(request.value(forHTTPHeaderField:"X-Branch-Id")); XCTAssertNil(request.url?.query)
            return (200,Data("{}".utf8),["Content-Type":"application/json","Cache-Control":"no-store"])
        }
        _=try await client.catalogPolicy(target,path:.importActivation,operation:.review,body:review.impact.input,key:nil)
        _=try await client.catalogPolicy(target,path:.importActivation,operation:.confirm,body:cmd.body,key:cmd.id)
    }
}

extension AdminCatalogCategoryPreservationTests {
    private func evidence(_ item: AdminCatalogControlItem,_ changes: [String:Any]=[:]) throws -> CatalogCategoryEvidence {
        var row:[String:Any]=[
            "itemId":item.id,"sourceType":item.sourceType,"itemType":item.type,"status":item.status,
            "visibility":item.visibility,"activityId":item.activityId,"exposed":false,"hasRelations":false,
            "expectedVersion":item.version,"attributes":2,"required":3,"missing":1,"ambiguous":0,
            "path":[["id":"root","name":"General","status":"ACTIVE","version":1]],
            "templateVersionKnown":false,"templateMatches":false,"adoptionLinked":false,"importLinks":0,
            "categoryChanges":0,"linkedRevisions":0,"matchesLastCategory":false
        ]
        row["unitCode"]=item.unitCode; row["branchId"]=item.branchId
        row.merge(changes) { _,new in new }
        return try JSONDecoder().decode(CatalogCategoryEvidence.self,from:JSONSerialization.data(withJSONObject:row))
    }

    func testCategoryEvidenceChecksOriginVisibilityBranchAndAttributeCounts() throws {
        let item=try classificationTestItem()
        try evidence(item).validate(item,at:Date())
        for patch:[String:Any] in [["itemId":"other"],["sourceType":"ADOPTED"],["branchId":"elsewhere"],
            ["unitCode":"OTHER"],["expectedVersion":99],["visibility":"PUBLIC"],["missing":0],
            ["required":0],["ambiguous":-1],["path":[]],["adoptionLinked":true],["csvLine":2,"importLinks":1]] {
            XCTAssertThrowsError(try evidence(item,patch).validate(item,at:Date()))
        }
    }

    func testCategoryEvidenceRejectsDuplicateLevelsAndUnlinkedOrFutureRevisionClaims() throws {
        let item=try classificationTestItem()
        let level:[String:Any]=["id":"parent","name":"General","status":"ACTIVE","version":2]
        for patch:[String:Any] in [["path":[level,level]],["categoryChanges":0,"linkedRevisions":1],
            ["lastLinkedVersion":2],["lastLinkedAt":classificationTestTime()],["matchesLastCategory":true],
            ["linkedRevisions":1,"categoryChanges":1,"lastLinkedVersion":2,"lastLinkedAt":classificationTestTime(30)]] {
            XCTAssertThrowsError(try evidence(item,patch).validate(item,at:Date()))
        }
    }

    func testCategoryEvidenceNeedsOneSourceRecordBeforeShowingTheCSVLine() throws {
        let item=try classificationTestItem(source:"IMPORTED")
        try evidence(item).validate(item,at:Date())
        try evidence(item,["importLinks":1,"csvLine":3]).validate(item,at:Date())
        for links in [0,2] {
            XCTAssertThrowsError(try evidence(item,["importLinks":links,"csvLine":3]).validate(item,at:Date()))
        }
    }

    func testCategoryConflictRecognisesOnlyBoundedUncachedJSONFromARefusedReview() throws {
        func response(_ status:Int=409,_ cache:String="no-store",_ type:String="application/json") throws -> HTTPURLResponse {
            try XCTUnwrap(HTTPURLResponse(url:URL(string:"https://nexo.example.invalid")!,statusCode:status,
                httpVersion:nil,headerFields:["Cache-Control":cache,"Content-Type":type]))
        }
        for problem in CatalogCategoryConflict.allCases {
            let data=try JSONEncoder().encode(["error":problem.rawValue])
            XCTAssertEqual(CatalogCategoryConflict.parse(try response(),data),problem)
            XCTAssertNil(CatalogCategoryConflict.parse(try response(403),data))
            XCTAssertNil(CatalogCategoryConflict.parse(try response(409,"x-no-store"),data))
            XCTAssertNil(CatalogCategoryConflict.parse(try response(409,"no-store","text/plain"),data))
            XCTAssertTrue(AdminCatalogClassificationError.conflict(problem).knownRejection)
            XCTAssertFalse(problem.title.contains(problem.rawValue))
        }
        XCTAssertNil(CatalogCategoryConflict.parse(try response(),try JSONEncoder().encode(["error":"untrusted"])))
        XCTAssertNil(CatalogCategoryConflict.parse(try response(),try JSONEncoder().encode([
            "error":CatalogCategoryConflict.missing.rawValue,"detail":"diagnostic"])))
    }

    func testCategoryConflictAtConfirmationStopsRetryButALostResponseKeepsTheOriginalKey() async throws {
        let r=ClassificationTestRepository()
        r.value=try preview()
        let item=try classificationTestItem()
        let model=AdminCatalogClassificationViewModel(repository:r,attempts:AdminCatalogClassificationAttempts())
        r.failure = .conflict(.missing)
        await model.prepare(organization:"org",item:item,category:classificationTestCategory(),reason:"Reviewed classification",preservingSource:true)
        XCTAssertEqual(model.phase,.editing); XCTAssertEqual(model.message,CatalogCategoryConflict.missing.title)
        r.failure=nil
        await model.prepare(organization:"org",item:item,category:classificationTestCategory(),reason:"Reviewed classification",preservingSource:true)
        XCTAssertEqual(model.phase,.review)
        r.failure = .unavailable
        await model.confirm(organization:"org",item:item)
        XCTAssertEqual(model.phase,.uncertain)
        r.failure = .conflict(.stale)
        await model.confirm(organization:"org",item:item)
        XCTAssertEqual(model.phase,.blocked); XCTAssertEqual(model.message,CatalogCategoryConflict.stale.title)
        XCTAssertEqual(r.keys.count,2); XCTAssertEqual(r.keys.first,r.keys.last)
    }
}

extension AdminCatalogProductImportTests {
    private func activationLevel(_ id:String="food",status:String="ACTIVE",version:Int=2) -> [String:Any] {
        ["id":id,"code":"test","name":"Alimentos","status":status,"version":version]
    }

    func testClassifiedDraftActivationReconcilesPriceAndCategoryChangesAndRetainsThePathInTheReceipt() throws {
        let path=[activationLevel(),activationLevel("parent")]
        let (target,review)=try importActivationReview(changes:["priceChanges":1,"categoryChanges":1,"categoryPath":path])
        try review.validate(target,input:review.impact.input)
        let command=try CatalogPolicyCommand(target,review:review,input:review.impact.input,reason:"Clasificación revisada")
        let receipt=importActivationEvent(command)
        try command.check(receipt,for:target)
        XCTAssertEqual(receipt.impact.categoryChanges,1)
        XCTAssertEqual(receipt.impact.categoryPath?.map(\.id),["food","parent"])
        XCTAssertEqual(receipt.impact.priceChanges,1)
        let (_,other)=try importActivationReview(changes:["priceChanges":1,"categoryChanges":1,"categoryPath":[activationLevel("other")]])
        let changed=try CatalogPolicyCommand(target,review:other,input:other.impact.input,reason:"Clasificación revisada")
        XCTAssertThrowsError(try changed.check(receipt,for:target))
    }

    func testClassifiedDraftActivationRejectsMissingPartialRepeatedOrInactiveCategoryPaths() throws {
        let base:[String:Any]=["priceChanges":1,"categoryChanges":1]
        let (target,incomplete)=try importActivationReview(changes:base)
        XCTAssertThrowsError(try incomplete.validate(target,input:incomplete.impact.input))
        let paths=[[],[activationLevel(),activationLevel()],[activationLevel(status:"INACTIVE")],
            [activationLevel(version:0)],(0..<18).map { activationLevel("level"+String($0)) }]
        for path in paths {
            var changes=base; changes["categoryPath"]=path
            let (_,review)=try importActivationReview(changes:changes)
            XCTAssertThrowsError(try review.validate(target,input:review.impact.input))
        }
    }

    func testClassifiedDraftActivationRejectsImpossibleVersionCountsAndRequiresExactMoney() throws {
        let path=[activationLevel()]
        for values:[String:Any] in [["categoryChanges":1],["categoryChanges":Int.max],["priceChanges":Int.min],
            ["priceChanges":Int.max],["priceChanges":0,"categoryChanges":2],["priceChanges":1,"categoryChanges":-1],
            ["priceChanges":2,"categoryChanges":0],["priceChanges":1]] {
            var changes=values; changes["categoryPath"]=path
            let (target,review)=try importActivationReview(changes:changes)
            XCTAssertThrowsError(try review.validate(target,input:review.impact.input))
        }
        let (target,review)=try importActivationReview(changes:["priceChanges":0,"categoryChanges":2,
            "categoryPath":path,"originalAmount":"12345678901234567890123456789012.123456"])
        try review.validate(target,input:review.impact.input)
    }

    func testClassifiedDraftActivationStillVerifiesOldReceiptsWithNoCategoryFields() throws {
        let (target,review)=try importActivationReview()
        XCTAssertNil(review.impact.categoryPath); XCTAssertNil(review.impact.categoryChanges)
        let command=try CatalogPolicyCommand(target,review:review,input:review.impact.input,reason:"Comprobante previo")
        try command.check(importActivationEvent(command),for:target)
    }
}

@MainActor private final class PublicationHistoryFixture: AdminCatalogDiscoveryHistoryRepository, AdminCatalogVisibilityRepository {
    var identity="org|reviewer|session"
    var access=visibilityTestState()
    var approved=true
    var switchSession=false
    var eventsRead=0
    var visibilityReads=0
    func submissionContext(organizationId:String) throws -> String { identity }
    func discoveryHistory(org:String,item:AdminCatalogControlItem,after:String?) async throws -> CatalogDiscoveryHistoryPage {
        eventsRead+=1
        let request=historyTestEvent(2)
        let decision=CatalogHistoryEvent(kind:.approve,version:2,previousVisibility:"PUBLIC_PENDING_REVIEW",
            visibility:"PUBLIC_PENDING_REVIEW",occurredAt:request.occurredAt)
        return .init(schemaVersion:1,organizationId:org,itemId:item.id,version:item.version,visibility:item.visibility,
            readOnly:true,events:approved ? [decision,request] : [request],nextCursor:nil)
    }
    func visibility(org:String,item:AdminCatalogControlItem) async throws -> CatalogVisibilityState {
        visibilityReads+=1
        if switchSession { identity="org|reviewer|new" }
        return access
    }
    func previewVisibility(org:String,item:AdminCatalogControlItem,state:CatalogVisibilityState,
        proposal:CatalogVisibilityProposal) async throws -> CatalogVisibilityPreview {
        XCTFail("History must remain read-only"); throw AdminCatalogSubmissionError.invalidResponse
    }
    func confirmVisibility(org:String,preview:CatalogVisibilityPreview,key:String) async throws -> CatalogVisibilityReceipt {
        XCTFail("History must remain read-only"); throw AdminCatalogSubmissionError.invalidResponse
    }
}

extension AdminCatalogDiscoveryHistoryTests {
    private func cardItem(_ visibility:String="PUBLIC") throws -> AdminCatalogControlItem {
        var page=try XCTUnwrap(JSONSerialization.jsonObject(with:catalogSample()) as? [String:Any])
        var items=try XCTUnwrap(page["items"] as? [[String:Any]])
        items[0]["priceAmount"]="7.250000";items[0]["version"]=3;items[0]["visibility"]=visibility
        items[0]["effectiveNow"]=true;items[0]["status"]="ACTIVE";items[0]["type"]="PRODUCT"
        page["items"]=items
        return try JSONDecoder().decode(AdminCatalogControlPage.self,from:JSONSerialization.data(withJSONObject:page)).items[0]
    }

    func testPublicationHistoryDistinguishesAnApprovalFromPermissionToPublish() async throws {
        let repo=PublicationHistoryFixture()
        let model=AdminCatalogDiscoveryHistoryModel(repository:repo,org:"org",item:try moderationTestItem())
        await model.load()
        XCTAssertEqual(model.publication?.stage,"APPROVED")
        let permitted=try XCTUnwrap(model.publication?.guidance)
        repo.access=visibilityTestState(reviewer:false)
        await model.load()
        XCTAssertTrue(model.loaded); XCTAssertEqual(model.publication?.stage,"APPROVED")
        XCTAssertNotEqual(permitted,model.publication?.guidance)
        XCTAssertEqual(repo.visibilityReads,2); XCTAssertEqual(repo.eventsRead,2)
        XCTAssertEqual(model.events.map(\.kind),[.approve,.submit])
    }

    func testPublicationHistoryNeverJoinsANewerApprovalToAnEarlierPageAtTheSameVersion() async throws {
        let repo=PublicationHistoryFixture()
        repo.approved=false
        let model=AdminCatalogDiscoveryHistoryModel(repository:repo,org:"org",item:try moderationTestItem())
        await model.load()
        XCTAssertFalse(model.loaded); XCTAssertNil(model.publication); XCTAssertTrue(model.events.isEmpty)
        XCTAssertNotNil(model.message)
        repo.approved=true
        await model.load()
        XCTAssertEqual(model.publication?.stage,"APPROVED"); XCTAssertNil(model.message)
    }

    func testPublicationHistoryClearsBothResponsesOnSessionChangeOrDismissal() async throws {
        let repo=PublicationHistoryFixture()
        let model=AdminCatalogDiscoveryHistoryModel(repository:repo,org:"org",item:try moderationTestItem())
        await model.load()
        XCTAssertNotNil(model.publication)
        repo.switchSession=true
        await model.load()
        XCTAssertFalse(model.loaded); XCTAssertNil(model.publication); XCTAssertTrue(model.events.isEmpty)
        repo.switchSession=false
        await model.load()
        XCTAssertTrue(model.loaded)
        model.clear()
        XCTAssertNil(model.publication); XCTAssertNil(model.next); XCTAssertTrue(model.events.isEmpty)
    }

    func testPublicationHistoryNeedsTheMatchingSubmissionDecisionAndReleaseForALiveCard() throws {
        let item=try cardItem()
        let request=historyTestEvent(2)
        let decision=CatalogHistoryEvent(kind:.approve,version:2,previousVisibility:request.visibility,
            visibility:request.visibility,occurredAt:request.occurredAt)
        let release=CatalogHistoryEvent(kind:.publish,version:3,previousVisibility:request.visibility,
            visibility:"PUBLIC",occurredAt:request.occurredAt)
        let state=CatalogVisibilityState(schemaVersion:1,organizationId:"org",itemId:item.id,version:3,
            visibility:"PUBLIC",stage:"PUBLIC",operations:[],approvalId:nil,visible:true,searchable:false,
            card:.init(name:item.name,amount:try XCTUnwrap(AdminCatalogPriceWire.amount(item.priceAmount)),currency:item.currency))
        let status=try CatalogPublicationReview.check(state,org:"org",item:item,events:[release,decision,request])
        XCTAssertEqual(status.stage,"PUBLIC")
        for set in [[],[release],[release,decision],[release,request,decision],[decision,request]] {
            XCTAssertThrowsError(try CatalogPublicationReview.check(state,org:"org",item:item,events:set))
        }
        XCTAssertThrowsError(try CatalogPublicationReview.check(state,org:"other",item:item,events:[release,decision,request]))
    }

    func testPublicationHistoryDoesNotPresentStaleOrSuspendedRecordsAsAnActiveCard() throws {
        for (visibility,stage) in [("PUBLIC","STALE"),("SUSPENDED_BY_PLATFORM","SUSPENDED_BY_PLATFORM")] {
            let item=try cardItem(visibility)
            let state=CatalogVisibilityState(schemaVersion:1,organizationId:"org",itemId:item.id,version:3,
                visibility:visibility,stage:stage,operations:[],approvalId:nil,visible:stage=="STALE",searchable:false,card:nil)
            let check=try CatalogPublicationReview.check(state,org:"org",item:item,events:[])
            XCTAssertEqual(check.stage,stage)
            XCTAssertNotEqual(check.symbol,"eye")
        }
    }
}
