import XCTest
import Foundation
@testable import Nexo_Admin

private final class PhysicalHTTP: APIClient, APIInventoryContextProviding, @unchecked Sendable {
    let inventoryServerURL = URL(string:"https://warehouse.invalid")!
    let origin = APICommandContext(organizationId:"org",userId:"u",sessionId:"s")
    let choice = WarehouseDefaultSelection(branchId:"br+matriz",warehouseId:"wh+cocina")
    let token = String(repeating:"a",count:64)
    var switched=false, switchAfter=false, failReceipt=false, deny=false, conflict=false
    var state="ABSENT", current=["aisle":"","bin":""]
    var overrides:[String:Any]=[:], receipts:[String:Data]=[:]
    var sent:[(APIEndpoint,[String:String])]=[]
    var updates=0
    func currentReadContext() throws -> APICommandContext { switched ? .init(organizationId:"otra",userId:"u",sessionId:"t") : origin }
    var snapshot:[String:Any] {
        ["branchId":choice.branchId,"warehouseId":choice.warehouseId,"warehouseCode":"COC","warehouseName":"Cocina","state":state,"address":current]
    }
    func decode<R:Decodable>(_ obj:[String:Any]) throws -> R {
        try JSONDecoder().decode(R.self,from:JSONSerialization.data(withJSONObject:obj.merging(overrides) { _,rhs in rhs }))
    }
    func send<R:Decodable & Sendable>(_ e:APIEndpoint) async throws -> R {
        sent.append((e,[:])); if deny { throw AppError.forbidden }
        if switchAfter { switched=true }
        return try decode(snapshot)
    }
    func send<B:Encodable & Sendable,R:Decodable & Sendable>(_ e:APIEndpoint,body:B) async throws -> R {
        let fields=try XCTUnwrap(JSONSerialization.jsonObject(with:JSONEncoder().encode(body)) as? [String:String])
        sent.append((e,fields)); if deny { throw AppError.forbidden }
        if switchAfter { switched=true }
        let proposed=["aisle":try XCTUnwrap(fields["aisle"]),"bin":try XCTUnwrap(fields["bin"])]
        if e.path==AdminWarehousePhysicalClient.previewPath {
            return try decode(["current":snapshot,"proposed":proposed,"reviewToken":state=="UNAVAILABLE" || current==proposed ? NSNull() as Any : token as Any])
        }
        guard e.path==AdminWarehousePhysicalClient.updatePath, let key=e.idempotencyKey else { throw APICommandError.invalidRequest }
        if conflict { throw WarehouseCommandFailure.conflict }
        if let data=receipts[key] { return try JSONDecoder().decode(R.self,from:data) }
        let previous=current; current=proposed; state="ACTIVE"; updates+=1
        let result:[String:Any]=["branchId":choice.branchId,"warehouseId":choice.warehouseId,"previous":previous,"applied":current,
                                 "requestId":key,"reviewToken":token]
        receipts[key]=try JSONSerialization.data(withJSONObject:result)
        if failReceipt { failReceipt=false; throw URLError(.networkConnectionLost) }
        return try decode(result)
    }
}

@MainActor final class AdminWarehousePhysicalTests: XCTestCase {
    private let target=WarehousePhysicalAddress(aisle:"Frío 2",bin:"07")
    private func journal() -> WarehouseCommandJournal {
        .init(directory:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true))
    }

    func testPhysicalLocationReadsOnlyTheSelectedWarehouseAndReviewsBeforeSending() async throws {
        let http=PhysicalHTTP(),model=AdminWarehousePhysicalModel(journal:journal()),client=AdminWarehousePhysicalClient(apiClient:http)
        let current=try await client.read(http.choice,origin:http.origin)
        XCTAssertEqual(current.address,.empty); XCTAssertEqual(current.state,.absent)
        let read=try XCTUnwrap(http.sent.first?.0)
        XCTAssertEqual(read.path,AdminWarehousePhysicalClient.readPath); XCTAssertEqual(read.readContext,http.origin)
        XCTAssertEqual(read.method,.get); XCTAssertEqual(read.queryItems.map(\.value),[http.choice.branchId,http.choice.warehouseId])
        await model.propose(http.choice,address:target,client:client,origin:http.origin)
        let preview=try XCTUnwrap(model.review)
        XCTAssertEqual(preview.current,current); XCTAssertEqual(preview.proposed,target)
        XCTAssertNil(http.sent.last?.0.idempotencyKey); XCTAssertEqual(http.updates,0)
        await model.confirm(client:client,origin:http.origin)
        let receipt=try XCTUnwrap(model.receipt)
        XCTAssertEqual(receipt.applied,target); XCTAssertEqual(receipt.previous,.empty)
        XCTAssertEqual(http.sent.last?.1["confirmation"],"SET_PHYSICAL_LOCATION")
        XCTAssertEqual(http.sent.last?.0.idempotencyKey,receipt.requestId.uuidString.lowercased())
        XCTAssertEqual(http.sent.last?.0.warehouseCommandContext,http.origin)
        await model.confirm(client:client,origin:http.origin); XCTAssertEqual(http.updates,1)
    }

    func testPhysicalLocationLeavesUnchangedAndUnavailableReviewsWithoutAConfirmation() async throws {
        let http=PhysicalHTTP(),client=AdminWarehousePhysicalClient(apiClient:http)
        for state in ["ACTIVE","UNAVAILABLE"] {
            http.state=state; http.current=state=="ACTIVE" ? ["aisle":target.aisle,"bin":target.bin] : ["aisle":"","bin":""]
            let review=try await client.preview(http.choice,address:target,origin:http.origin)
            XCTAssertNil(review.reviewToken)
            do { _=try await client.confirm(review,key:UUID(),origin:http.origin); XCTFail() }
            catch { XCTAssertEqual(error as? APICommandError,.invalidRequest) }
        }
        XCTAssertEqual(http.updates,0)
        let invalid=[WarehousePhysicalAddress.empty,.init(aisle:" A",bin:""),.init(aisle:"A\nB",bin:""),.init(aisle:String(repeating:"x",count:65),bin:"")]
        for address in invalid {
            do { _=try await client.preview(http.choice,address:address,origin:http.origin); XCTFail() }
            catch { XCTAssertEqual(error as? APICommandError,.invalidRequest) }
        }
        XCTAssertEqual(http.sent.count,2)
        XCTAssertTrue(WarehousePhysicalAddress(aisle:"",bin:"A-1").canPropose)
    }

    func testPhysicalLocationRejectsWrongScopeFieldsTokensAndUnrelatedReceipts() async throws {
        let http=PhysicalHTTP(),client=AdminWarehousePhysicalClient(apiClient:http)
        for fields:[String:Any] in [["branchId":"other"],["warehouseId":"other"],["state":"UNKNOWN"],
                                    ["address":["aisle":"x","bin":"y"]],["address":["aisle":""]]] {
            http.overrides=fields
            do { _=try await client.read(http.choice,origin:http.origin); XCTFail() } catch { }
        }
        for fields:[String:Any] in [["proposed":["aisle":"B","bin":""]],["reviewToken":NSNull()],["reviewToken":"bad"]] {
            http.overrides=fields
            do { _=try await client.preview(http.choice,address:target,origin:http.origin); XCTFail() } catch { }
        }
        http.overrides=[:]
        let review=try await client.preview(http.choice,address:target,origin:http.origin)
        for fields:[String:Any] in [["requestId":UUID().uuidString],["reviewToken":"other"],["warehouseId":"wrong"],
                                    ["applied":["aisle":"wrong","bin":""]],["previous":["aisle":"wrong","bin":""]]] {
            http.overrides=fields
            do { _=try await client.confirm(review,key:UUID(),origin:http.origin); XCTFail() } catch { }
        }
    }

    func testPhysicalLocationPinsSessionDeniesReadsAndClearsRejectedReviews() async throws {
        let http=PhysicalHTTP(),client=AdminWarehousePhysicalClient(apiClient:http),model=AdminWarehousePhysicalModel(journal:journal())
        http.deny=true
        do { _=try await client.read(http.choice,origin:http.origin); XCTFail() } catch { XCTAssertEqual(error as? AppError,.forbidden) }
        http.deny=false; http.switchAfter=true
        for _ in 0..<2 {
            do { _=try await client.read(http.choice,origin:http.origin); XCTFail() }
            catch { XCTAssertEqual(error as? APICommandError,.contextChanged) }
        }
        XCTAssertEqual(http.sent.count,2)
        http.switchAfter=false; http.switched=false
        await model.propose(http.choice,address:target,client:client,origin:http.origin)
        http.conflict=true; await model.confirm(client:client,origin:http.origin)
        XCTAssertNil(model.review); XCTAssertNil(model.receipt); XCTAssertFalse(model.uncertain); XCTAssertEqual(http.updates,0)
    }

    func testPhysicalLocationRestoresOnlyConfirmedRequestsAndRetriesTheSamePayload() async throws {
        let http=PhysicalHTTP(),client=AdminWarehousePhysicalClient(apiClient:http),store=journal()
        let first=AdminWarehousePhysicalModel(journal:store)
        await first.propose(http.choice,address:target,client:client,origin:http.origin)
        let unconfirmed=AdminWarehousePhysicalModel(journal:store)
        unconfirmed.restore(http.choice.branchId,client:client,origin:http.origin); XCTAssertNil(unconfirmed.review)
        http.failReceipt=true; await first.confirm(client:client,origin:http.origin); XCTAssertTrue(first.uncertain)
        let recovered=AdminWarehousePhysicalModel(journal:store)
        recovered.restore("other-branch",client:client,origin:http.origin); XCTAssertNil(recovered.review)
        recovered.restore(http.choice.branchId,client:client,origin:http.origin)
        XCTAssertEqual(recovered.review?.proposed,target); XCTAssertTrue(recovered.uncertain)
        let original=try XCTUnwrap(http.sent.last)
        await recovered.confirm(client:client,origin:http.origin)
        XCTAssertEqual(recovered.receipt?.applied,target); XCTAssertEqual(recovered.receipt?.previous,.empty)
        XCTAssertEqual(original.0.idempotencyKey,http.sent.last?.0.idempotencyKey); XCTAssertEqual(original.1,http.sent.last?.1)
        XCTAssertEqual(http.updates,1)
        let clean=AdminWarehousePhysicalModel(journal:store)
        clean.restore(http.choice.branchId,client:client,origin:http.origin); XCTAssertNil(clean.review)
    }

    #if canImport(UIKit)
    func testPhysicalLocationUsesScopedUncachedNetworkTransportAndAnExplicitConfirmation() async throws {
        let host=UUID().uuidString.lowercased()+".invalid", config=URLSessionConfiguration.ephemeral
        config.protocolClasses=[RegistrationURLProtocol.self]
        let session=URLSession(configuration:config)
        defer { RegistrationURLProtocol.install(host,nil); session.invalidateAndCancel() }
        let tokens=SessionTokens(accessToken:"fixture",accessTokenExpiresAt:"2099-01-01T00:00:00Z",refreshToken:"r",
            refreshTokenExpiresAt:"2099-01-01T00:00:00Z",sessionId:"s",userId:"u",mustChangePassword:false)
        let net=DefaultAPIClient(environment:.init(baseURL:try XCTUnwrap(URL(string:"https://"+host)),appName:"Admin",apiVersion:"v1",buildConfiguration:.debug),
            session:session,tokenStore:InMemoryAuthTokenStore(tokens:tokens),organizationSelectionStore:InMemoryOrganizationSelectionStore(selectedOrganizationId:"org"),
            tokenRefreshCoordinator:TokenRefreshCoordinator())
        let client=AdminWarehousePhysicalClient(apiClient:net),origin=try net.currentReadContext(),fixture=PhysicalHTTP(),key=UUID()
        let address=["aisle":"Frío 2","bin":"07"]
        let current=try JSONSerialization.data(withJSONObject:fixture.snapshot)
        let preview=try JSONSerialization.data(withJSONObject:["current":fixture.snapshot,"proposed":address,"reviewToken":fixture.token])
        let receipt=try JSONSerialization.data(withJSONObject:["branchId":fixture.choice.branchId,"warehouseId":fixture.choice.warehouseId,
            "previous":fixture.current,"applied":address,"requestId":key.uuidString,"reviewToken":fixture.token])
        RegistrationURLProtocol.install(host) { request in
            XCTAssertEqual(request.value(forHTTPHeaderField:"Authorization"),"Bearer fixture")
            XCTAssertEqual(request.value(forHTTPHeaderField:"X-Organization-Id"),"org"); XCTAssertNil(request.value(forHTTPHeaderField:"X-Branch-Id"))
            XCTAssertEqual(request.cachePolicy,.reloadIgnoringLocalCacheData)
            switch request.url?.path {
            case AdminWarehousePhysicalClient.readPath:
                XCTAssertEqual(request.httpMethod,"GET"); XCTAssertTrue(request.url?.absoluteString.contains("br%2Bmatriz") == true)
                XCTAssertNil(request.value(forHTTPHeaderField:"Idempotency-Key")); return (200,current)
            case AdminWarehousePhysicalClient.previewPath:
                XCTAssertEqual(request.httpMethod,"POST"); XCTAssertNil(request.value(forHTTPHeaderField:"Idempotency-Key")); return (200,preview)
            case AdminWarehousePhysicalClient.updatePath:
                XCTAssertEqual(request.httpMethod,"POST"); XCTAssertEqual(request.value(forHTTPHeaderField:"Idempotency-Key"),key.uuidString.lowercased())
                return (200,receipt)
            default: XCTFail("Ruta inesperada"); return (404,Data())
            }
        }
        _=try await client.read(fixture.choice,origin:origin)
        let review=try await client.preview(fixture.choice,address:target,origin:origin)
        let saved=try await client.confirm(review,key:key,origin:origin); XCTAssertEqual(saved.applied,target)
    }
    #endif
}
