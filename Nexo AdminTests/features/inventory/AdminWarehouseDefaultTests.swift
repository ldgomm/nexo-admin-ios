import Foundation
import XCTest
@testable import Nexo_Admin

final class BranchDefaultHTTP: APIClient, APIInventoryContextProviding, @unchecked Sendable {
    var inventoryServerURL = URL(string: "https://pilot.example.invalid")!
    var origin = APICommandContext(organizationId:"org",userId:"user",sessionId:"session")
    let token = String(repeating:"3",count:64)
    let before: [String:Any] = ["id":"wh_existing","code":"MAIN","name":"Principal","version":3]
    let after: [String:Any] = ["id":"cocina_legacy","code":"COC","name":"Cocina","version":5]
    var current: [String:Any]?
    var switched = false, switchAfter = false, loseReceipt = false, conflict = false
    var previewOverride: [String:Any] = [:], receiptOverride: [String:Any] = [:]
    var omitPreview: String?, omitReceipt: String?
    var sent = [(APIEndpoint,[String:Any])]()
    init() { current = before }
    func currentReadContext() throws -> APICommandContext {
        switched ? .init(organizationId:"different",userId:"user",sessionId:"other") : origin
    }
    func send<R: Decodable & Sendable>(_ e: APIEndpoint) async throws -> R { throw APICommandError.invalidRequest }
    func send<B: Encodable & Sendable, R: Decodable & Sendable>(_ e: APIEndpoint,body: B) async throws -> R {
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with:JSONEncoder().encode(body)) as? [String:Any])
        sent.append((e,fields))
        if switchAfter { switched = true }
        var result: [String:Any]
        if e.path == AdminWarehouseDefaultClient.previewPath {
            let same = current?["id"] as? String == after["id"] as? String
            result = ["branchId":"br","branchName":"Matriz","current":current as Any,"proposed":after,"reviewToken":same ? NSNull() as Any : token as Any]
            result.merge(previewOverride) { _,new in new }
            if let omitPreview { result.removeValue(forKey:omitPreview) }
        } else {
            if conflict { throw WarehouseCommandFailure.conflict }
            if loseReceipt { loseReceipt=false; throw URLError(.networkConnectionLost) }
            result = ["branchId":"br","warehouseId":"cocina_legacy","previousWarehouseId":current?["id"] as Any,
                      "warehouseVersion":6,"requestId":try XCTUnwrap(e.idempotencyKey),"reviewToken":token]
            result.merge(receiptOverride) { _,new in new }
            if let omitReceipt { result.removeValue(forKey:omitReceipt) }
        }
        return try JSONDecoder().decode(R.self,from:JSONSerialization.data(withJSONObject:result))
    }
}

@MainActor final class AdminWarehouseDefaultTests: XCTestCase {
    private func makeModel() -> AdminWarehouseDefaultModel {
        AdminWarehouseDefaultModel(journal: WarehouseCommandJournal(directory: warehouseTestDirectory()))
    }

    private let selection = WarehouseDefaultSelection(branchId:"br",warehouseId:"cocina_legacy")

    func testBranchDefaultReviewsFirstAssignmentAndTheAlreadySelectedWarehouse() async throws {
        let http=BranchDefaultHTTP(),model=makeModel(),client=AdminWarehouseDefaultClient(apiClient:http)
        http.current=nil
        await model.select(selection,client:client,origin:http.origin)
        let review=try XCTUnwrap(model.review)
        XCTAssertNil(review.result.current);XCTAssertEqual(review.result.proposed.name,"Cocina")
        XCTAssertNil(http.sent.first?.0.idempotencyKey);XCTAssertEqual(http.sent.first?.0.warehouseCommandContext,http.origin)
        XCTAssertEqual(Set(try XCTUnwrap(http.sent.first).1.keys),["branchId","warehouseId"])
        await model.confirm(client:client,origin:http.origin)
        let receipt=try XCTUnwrap(model.receipt)
        XCTAssertNil(receipt.previousWarehouseId);XCTAssertEqual(receipt.warehouseVersion,6)
        let same=makeModel();http.current=http.after
        await same.select(selection,client:client,origin:http.origin)
        XCTAssertNil(try XCTUnwrap(same.review).result.reviewToken)
        let count=http.sent.count;await same.confirm(client:client,origin:http.origin)
        XCTAssertEqual(http.sent.count,count);XCTAssertNil(same.receipt)
        same.chooseAgain();XCTAssertNil(same.review)
    }

    func testBranchDefaultRejectsMissingFieldsUnrelatedWarehousesAndSessionChanges() async throws {
        let http=BranchDefaultHTTP(),client=AdminWarehouseDefaultClient(apiClient:http)
        for field in ["current","proposed","reviewToken"] {
            http.omitPreview=field
            do { _=try await client.preview(selection,origin:http.origin);XCTFail() } catch {}
        }
        http.omitPreview=nil
        for bad: [String:Any] in [["branchId":"other"],["reviewToken":NSNull()],["reviewToken":"invalid"],["proposed":http.before],
                                  ["current":["id":"cocina_legacy","name":"Otra","code":"COC","version":2]]] {
            http.previewOverride=bad
            do { _=try await client.preview(selection,origin:http.origin);XCTFail() } catch {}
        }
        http.previewOverride=[:];http.switchAfter=true
        do { _=try await client.preview(selection,origin:http.origin);XCTFail() }
        catch { XCTAssertEqual(error as? APICommandError,.contextChanged) }
        let count=http.sent.count
        do { _=try await client.preview(selection,origin:http.origin);XCTFail() }
        catch { XCTAssertEqual(error as? APICommandError,.contextChanged) }
        XCTAssertEqual(count,http.sent.count)
    }

    func testBranchDefaultInsistsOnTheSameConfirmationAfterLosingAReceipt() async throws {
        let http=BranchDefaultHTTP(),model=makeModel(),client=AdminWarehouseDefaultClient(apiClient:http)
        await model.select(selection,client:client,origin:http.origin)
        let intent=try XCTUnwrap(model.review);http.loseReceipt=true
        await model.confirm(client:client,origin:http.origin)
        XCTAssertTrue(model.uncertain);model.chooseAgain();XCTAssertEqual(model.review?.key,intent.key)
        await model.confirm(client:client,origin:http.origin)
        XCTAssertEqual(model.receipt?.previousWarehouseId,"wh_existing");XCTAssertFalse(model.uncertain)
        let commands=http.sent.suffix(2)
        XCTAssertEqual(commands.map { $0.0.idempotencyKey },Array(repeating:intent.key.uuidString.lowercased(),count:2))
        let first=try XCTUnwrap(commands.first).1, last=try XCTUnwrap(commands.last).1
        XCTAssertTrue(NSDictionary(dictionary:first).isEqual(to:last))
        XCTAssertEqual(Set(last.keys),["branchId","warehouseId","confirmation","reviewToken"])
        XCTAssertEqual(last["confirmation"] as? String,"SET_BRANCH_DEFAULT")
        await model.confirm(client:client,origin:http.origin);XCTAssertEqual(http.sent.count,3)
    }

    func testBranchDefaultChecksThePreviousWarehouseAndVersionInTheReceipt() async throws {
        let http=BranchDefaultHTTP(),client=AdminWarehouseDefaultClient(apiClient:http),key=UUID()
        let review=try await client.preview(selection,origin:http.origin)
        for bad: [String:Any] in [["previousWarehouseId":NSNull()],["previousWarehouseId":"wrong"],["warehouseId":"wrong"],["branchId":"other"],
                                  ["warehouseVersion":5],["requestId":UUID().uuidString],["reviewToken":"wrong"]] {
            http.receiptOverride=bad
            do { _=try await client.confirm(review,selection:selection,key:key,origin:http.origin);XCTFail() } catch {}
        }
        http.current=nil;http.receiptOverride=[:];http.omitReceipt="previousWarehouseId"
        let first=try await client.preview(selection,origin:http.origin)
        do { _=try await client.confirm(first,selection:selection,key:key,origin:http.origin);XCTFail() } catch {}
        let model=makeModel()
        await model.select(selection,client:client,origin:http.origin);http.conflict=true
        await model.confirm(client:client,origin:http.origin)
        XCTAssertNil(model.review);XCTAssertFalse(model.uncertain);XCTAssertNil(model.receipt)
    }

    #if canImport(UIKit)
    func testBranchDefaultUsesTheAuthenticatedWarehouseTransportForOnlyReviewedRequests() async throws {
        let host=UUID().uuidString.lowercased()+".invalid", cfg=URLSessionConfiguration.ephemeral
        cfg.protocolClasses=[RegistrationURLProtocol.self]
        let session=URLSession(configuration:cfg)
        defer { RegistrationURLProtocol.install(host,nil);session.invalidateAndCancel() }
        let tokens=SessionTokens(accessToken:"fixture",accessTokenExpiresAt:"2099-01-01T00:00:00Z",refreshToken:"r",
            refreshTokenExpiresAt:"2099-01-01T00:00:00Z",sessionId:"s",userId:"u",mustChangePassword:false)
        let net=DefaultAPIClient(environment:.init(baseURL:try XCTUnwrap(URL(string:"https://"+host)),appName:"Admin",apiVersion:"v1",
            buildConfiguration:.debug),session:session,tokenStore:InMemoryAuthTokenStore(tokens:tokens),
            organizationSelectionStore:InMemoryOrganizationSelectionStore(selectedOrganizationId:"org"),tokenRefreshCoordinator:TokenRefreshCoordinator())
        let client=AdminWarehouseDefaultClient(apiClient:net),origin=try net.currentReadContext(),key=UUID()
        let http=BranchDefaultHTTP()
        let reviewData=try JSONSerialization.data(withJSONObject:["branchId":"br","branchName":"Matriz","current":http.before,
            "proposed":http.after,"reviewToken":http.token])
        RegistrationURLProtocol.install(host) { request in
            XCTAssertEqual(request.url?.path,AdminWarehouseDefaultClient.previewPath);XCTAssertEqual(request.httpMethod,"POST")
            XCTAssertNil(request.value(forHTTPHeaderField:"Idempotency-Key"));XCTAssertEqual(request.value(forHTTPHeaderField:"Authorization"),"Bearer fixture")
            XCTAssertEqual(request.value(forHTTPHeaderField:"X-Organization-Id"),"org");XCTAssertEqual(request.cachePolicy,.reloadIgnoringLocalCacheData)
            return (200,reviewData)
        }
        let review=try await client.preview(selection,origin:origin)
        let data=try JSONSerialization.data(withJSONObject:["branchId":"br","warehouseId":"cocina_legacy","previousWarehouseId":"wh_existing",
            "warehouseVersion":6,"requestId":key.uuidString,"reviewToken":http.token])
        RegistrationURLProtocol.install(host) { request in
            XCTAssertEqual(request.url?.path,AdminWarehouseDefaultClient.path);XCTAssertEqual(request.value(forHTTPHeaderField:"Idempotency-Key"),key.uuidString.lowercased())
            return (200,data)
        }
        let receipt=try await client.confirm(review,selection:selection,key:key,origin:origin)
        XCTAssertEqual(receipt.requestId,key)
        var malformed=APIEndpoint(path:AdminWarehouseDefaultClient.previewPath,method:.post,requiresOrganization:true,idempotencyKey:key.uuidString.lowercased())
        malformed.warehouseCommandContext=origin
        do { let _:WarehouseDefaultReview = try await net.send(malformed,body:selection);XCTFail() }
        catch { XCTAssertEqual(error as? APICommandError,.invalidRequest) }
    }
    #endif
}
