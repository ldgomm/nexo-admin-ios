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
