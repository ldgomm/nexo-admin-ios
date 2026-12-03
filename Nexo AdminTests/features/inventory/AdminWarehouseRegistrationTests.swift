import Foundation
import XCTest
@testable import Nexo_Admin

final class WarehouseRegistrationHTTP: APIClient, APIInventoryContextProviding, @unchecked Sendable {
    var inventoryServerURL = URL(string: "https://pilot.example.invalid")!
    var scope = APICommandContext(organizationId:"org",userId:"user",sessionId:"session")
    let token = String(repeating:"b",count:64)
    let warehouse = "wh_12345678-1234-4234-a234-123456789abc"
    var denied: AppError?
    var switched = false, changeAfter = false, lost = false, reject = false
    var previewFields: [String:Any] = [:], receiptFields: [String:Any] = [:]
    var sent = [(APIEndpoint,[String:Any])]()
    func currentReadContext() throws -> APICommandContext {
        switched ? .init(organizationId:"other",userId:"user",sessionId:"session") : scope
    }
    func send<R: Decodable & Sendable>(_ ep: APIEndpoint) async throws -> R { throw APICommandError.invalidRequest }
    func send<B: Encodable & Sendable,R: Decodable & Sendable>(_ ep: APIEndpoint, body: B) async throws -> R {
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with:JSONEncoder().encode(body)) as? [String:Any])
        sent.append((ep,fields))
        var response: [String:Any] = ["branchId":try XCTUnwrap(fields["branchId"]),"code":try XCTUnwrap(fields["code"]),
                                      "name":try XCTUnwrap(fields["name"]),"timezoneId":"America/Guayaquil","reviewToken":token]
        if ep.path == AdminWarehouseRegistrationClient.previewPath {
            response["branchName"]="Matriz"; response["available"]=true
            response.merge(previewFields) { _,v in v }
        } else {
            if let denied { throw denied }
            if lost { lost=false; throw AppError.transport("Lost receipt") }
            if reject { throw WarehouseCommandFailure.conflict }
            response["requestId"]=ep.idempotencyKey; response["isDefault"]=false; response["warehouseId"]=warehouse
            response.merge(receiptFields) { _,v in v }
        }
        if changeAfter { switched=true }
        return try JSONDecoder().decode(R.self,from:JSONSerialization.data(withJSONObject:response))
    }
}

@MainActor final class AdminWarehouseRegistrationTests: XCTestCase {
    private func makeModel() -> AdminWarehouseRegistrationModel {
        AdminWarehouseRegistrationModel(journal: WarehouseCommandJournal(directory: warehouseTestDirectory()))
    }

    private let draft = WarehouseRegistrationDraft(branchId:"br_pilot",code:"ALM-02",name:"Almacén de café")

    func testWarehouseDraftRequiresAnActiveFormWithACanonicalCodeAndName() throws {
        XCTAssertTrue(draft.valid)
        for code in ["a","CON ESPACIO","Ñ","C/2","",String(repeating:"X",count:65)] {
            XCTAssertFalse(WarehouseRegistrationDraft(branchId:"br",code:code,name:"Bodega").valid)
        }
        XCTAssertTrue(WarehouseRegistrationDraft(branchId:"br",code:"A.B_C-9",name:String(repeating:"é",count:256)).valid)
        for name in [""," Bodega","A\nB",String(repeating:"á",count:257)] {
            XCTAssertFalse(WarehouseRegistrationDraft(branchId:"br",code:"A",name:name).valid)
        }
        XCTAssertFalse(WarehouseRegistrationDraft(branchId:"br 2",code:"A",name:"Bodega").valid)
        let empty = Data(#"{"branchId":"br_pilot","branchName":"Matriz","timezoneId":"UTC","name":"Almacén de café","code":"ALM-02","available":false}"#.utf8)
        XCTAssertThrowsError(try JSONDecoder().decode(WarehouseRegistrationPreview.self,from:empty))
    }

    func testWarehousePreviewBlocksReservedCodesAndChecksTheOriginAfterTheResponse() async throws {
        let http=WarehouseRegistrationHTTP(), model=makeModel()
        let client=AdminWarehouseRegistrationClient(apiClient:http)
        http.previewFields=["available":false,"reviewToken":NSNull()]
        await model.review(draft,client:client,origin:http.scope)
        XCTAssertNil(model.intent); XCTAssertNotNil(model.message)
        http.previewFields=["branchId":"different"]
        do { _ = try await client.preview(draft,origin:http.scope); XCTFail() } catch { XCTAssertTrue(error is AppError) }
        http.previewFields=[:];http.changeAfter=true
        do { _ = try await client.preview(draft,origin:http.scope); XCTFail() } catch { XCTAssertEqual(error as? APICommandError,.contextChanged) }
        let count=http.sent.count
        do { _ = try await client.preview(draft,origin:http.scope); XCTFail() } catch {}
        XCTAssertEqual(http.sent.count,count)
        XCTAssertEqual(http.sent.first?.0.warehouseCommandContext,http.scope)
        XCTAssertEqual(Set(try XCTUnwrap(http.sent.first).1.keys),["branchId","code","name"])
    }

    func testWarehouseRegistrationRetriesExactlyTheConfirmedRequestAfterALostReceipt() async throws {
        let http=WarehouseRegistrationHTTP(), model=makeModel()
        let client=AdminWarehouseRegistrationClient(apiClient:http)
        await model.review(draft,client:client,origin:http.scope)
        let intent=try XCTUnwrap(model.intent)
        XCTAssertEqual(http.sent.count,1)
        http.lost=true
        await model.confirm(client:client,origin:http.scope)
        XCTAssertTrue(model.uncertain)
        model.edit()
        XCTAssertEqual(model.intent?.key,intent.key)
        await model.confirm(client:client,origin:http.scope)
        let attempts=http.sent.suffix(2)
        XCTAssertEqual(attempts.map { $0.0.idempotencyKey },Array(repeating:intent.key.uuidString.lowercased(),count:2))
        let first=try XCTUnwrap(attempts.first).1, last=try XCTUnwrap(attempts.last).1
        XCTAssertTrue(NSDictionary(dictionary:first).isEqual(to:last))
        XCTAssertEqual(Set(last.keys),["branchId","code","name","confirmation","reviewToken"])
        XCTAssertEqual(last["confirmation"] as? String,"REGISTER_WAREHOUSE")
        XCTAssertEqual(model.receipt?.warehouseId,http.warehouse)
        XCTAssertNil(model.intent);XCTAssertFalse(model.uncertain)
        await model.confirm(client:client,origin:http.scope)
        XCTAssertEqual(http.sent.count,3)
    }

    func testWarehouseConfirmationRejectsChangedReceiptsAndRequiresANewReviewAfterConflict() async throws {
        let http=WarehouseRegistrationHTTP(), client=AdminWarehouseRegistrationClient(apiClient:http)
        let preview=try await client.preview(draft,origin:http.scope)
        let key=UUID()
        for change: [String:Any] in [["branchId":"other"],["code":"X"],["name":"other"],["timezoneId":"UTC"],
                                      ["requestId":UUID().uuidString],["warehouseId":"not-an-id"],["isDefault":true],["reviewToken":"wrong"]] {
            http.receiptFields=change
            do { _ = try await client.register(preview,draft:draft,key:key,origin:http.scope); XCTFail() }
            catch { XCTAssertTrue(error is AppError) }
        }
        let model=makeModel()
        await model.review(draft,client:client,origin:http.scope);http.reject=true
        await model.confirm(client:client,origin:http.scope)
        XCTAssertNil(model.intent);XCTAssertNil(model.receipt);XCTAssertFalse(model.uncertain)
    }

    #if canImport(UIKit)
    func testRealWarehouseTransportRequiresPrivatePreviewAndScopedIdempotentConfirmation() async throws {
        let host=UUID().uuidString.lowercased()+".invalid"
        let cfg=URLSessionConfiguration.ephemeral
        cfg.protocolClasses=[RegistrationURLProtocol.self]
        let session=URLSession(configuration:cfg)
        defer { RegistrationURLProtocol.install(host,nil);session.invalidateAndCancel() }
        let tokens=SessionTokens(accessToken:"fixture",accessTokenExpiresAt:"2099-01-01T00:00:00Z",refreshToken:"r",
            refreshTokenExpiresAt:"2099-01-01T00:00:00Z",sessionId:"s",userId:"u",mustChangePassword:false)
        let net=DefaultAPIClient(environment:.init(baseURL:try XCTUnwrap(URL(string:"https://"+host)),appName:"Admin",apiVersion:"v1",
            buildConfiguration:.debug),session:session,tokenStore:InMemoryAuthTokenStore(tokens:tokens),
            organizationSelectionStore:InMemoryOrganizationSelectionStore(selectedOrganizationId:"org"),tokenRefreshCoordinator:TokenRefreshCoordinator())
        #if os(Linux)
        let client=AdminWarehouseRegistrationClient(apiClient:net)
        #else
        let repository=RemoteAdminInventoryRepository(api:RemoteAdminInventoryAPI(apiClient:net))
        let client=try XCTUnwrap(repository.warehouseRegistration)
        #endif
        let origin=try client.context(), key=UUID()
        let token=String(repeating:"d",count:64)
        let preview: [String:Any] = ["branchId":draft.branchId,"branchName":"Matriz","timezoneId":"UTC","code":draft.code,
                                     "name":draft.name,"available":true,"reviewToken":token]
        let data=try JSONSerialization.data(withJSONObject:preview)
        RegistrationURLProtocol.install(host) { req in
            XCTAssertEqual(req.url?.path,AdminWarehouseRegistrationClient.previewPath);XCTAssertEqual(req.httpMethod,"POST")
            XCTAssertEqual(req.value(forHTTPHeaderField:"X-Organization-Id"),"org");XCTAssertNil(req.value(forHTTPHeaderField:"Idempotency-Key"))
            XCTAssertEqual(req.cachePolicy,.reloadIgnoringLocalCacheData)
            return (200,data)
        }
        let checked=try await client.preview(draft,origin:origin)
        let saved=try JSONSerialization.data(withJSONObject:["branchId":draft.branchId,"timezoneId":"UTC","code":draft.code,"name":draft.name,
            "isDefault":false,"reviewToken":token,"requestId":key.uuidString,"warehouseId":"wh_"+UUID().uuidString.lowercased()])
        RegistrationURLProtocol.install(host) { req in
            XCTAssertEqual(req.url?.path,AdminWarehouseRegistrationClient.path);XCTAssertEqual(req.httpMethod,"POST")
            XCTAssertEqual(req.value(forHTTPHeaderField:"Idempotency-Key"),key.uuidString.lowercased())
            XCTAssertNil(req.url?.query);XCTAssertNil(req.value(forHTTPHeaderField:"X-Branch-Id"))
            return (200,saved)
        }
        let receipt=try await client.register(checked,draft:draft,key:key,origin:origin)
        XCTAssertEqual(receipt.requestId,key)
        var unsigned=APIEndpoint(path:AdminWarehouseRegistrationClient.path,method:.post,requiresOrganization:true)
        unsigned.warehouseCommandContext=origin
        do { let _: WarehouseRegistrationReceipt=try await net.send(unsigned,body:draft);XCTFail() }
        catch { XCTAssertEqual(error as? APICommandError,.invalidRequest) }
        RegistrationURLProtocol.install(host) { _ in (409,Data(#"{"error":"WAREHOUSE_CODE_IN_USE"}"#.utf8)) }
        do { _=try await client.register(checked,draft:draft,key:key,origin:origin);XCTFail() }
        catch { XCTAssertTrue(error is WarehouseCommandFailure) }
    }
    #endif
}
