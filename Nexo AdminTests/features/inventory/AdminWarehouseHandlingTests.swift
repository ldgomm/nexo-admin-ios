import Foundation
import XCTest
@testable import Nexo_Admin

private final class HandlingHTTP: APIClient, APIInventoryContextProviding, @unchecked Sendable {
    let inventoryServerURL=URL(string:"https://warehouse.invalid")!
    let origin=APICommandContext(organizationId:"org",userId:"admin",sessionId:"session")
    var changed=false, switchAfter=false, loseReceipt=false
    let token=String(repeating:"a",count:64)
    var sent:[(APIEndpoint,[String:String])]=[]
    var overrides:[String:Any]=[:]
    var selected: WarehouseHandlingChange = .grant
    var draft: WarehouseHandlingDraft {
        .init(branchId:"br",warehouseId:"wh",membershipId:"mem",userRef:"ana",operation:.pick,change:selected)
    }
    var member: [String:String] { ["id":"ana","membershipId":"mem","displayName":"Ana","scopeType":"ORGANIZATION","scopeId":"org","status":"ACTIVE","membershipStatus":"ACTIVE"] }
    func currentReadContext() throws -> APICommandContext { changed ? .init(organizationId:"org",userId:"other",sessionId:"other") : origin }
    private func decode<R:Decodable>(_ data:[String:Any]) throws -> R {
        if switchAfter { changed=true }
        return try JSONDecoder().decode(R.self,from:JSONSerialization.data(withJSONObject:data.merging(overrides){ _,rhs in rhs }))
    }
    func send<R:Decodable & Sendable>(_ e:APIEndpoint) async throws -> R {
        sent.append((e,[:])); return try decode(["users":[member]])
    }
    func send<B:Encodable & Sendable,R:Decodable & Sendable>(_ e:APIEndpoint,body:B) async throws -> R {
        let fields=try XCTUnwrap(try JSONSerialization.jsonObject(with:JSONEncoder().encode(body)) as? [String:String])
        sent.append((e,fields))
        var result: [String:Any]=draft.fields
        result["userRef"]="ana"; result["reviewToken"]=token
        if e.path==AdminWarehouseHandlingClient.previewPath {
            result["warehouseCode"]="COC"; result["warehouseName"]="Cocina"; result["active"]=selected == .grant ? 0 : 2
            result["scheduled"]=selected == .grant ? 0 : 1; result["reason"]="READY"
        } else {
            result["affected"]=selected == .grant ? 1 : 2; result["requestId"]=e.idempotencyKey
            if loseReceipt { loseReceipt=false; throw URLError(.networkConnectionLost) }
        }
        return try decode(result)
    }
}

@MainActor final class AdminWarehouseHandlingTests: XCTestCase {
    private func journal() -> WarehouseCommandJournal { .init(directory:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)) }

    func testHandlingSearchUsesTheOrganizationTeamAndRejectsOtherScopes() async throws {
        let http=HandlingHTTP(), client=AdminWarehouseHandlingClient(apiClient:http)
        let members=try await client.members(search:" Ana+1 ",origin:http.origin)
        XCTAssertEqual(members.map(\.membershipId),["mem"]); XCTAssertEqual(members.first?.displayName,"Ana")
        let request=try XCTUnwrap(http.sent.first?.0)
        XCTAssertEqual(request.path,"/api/v1/admin/inventory/warehouses/handling/members"); XCTAssertEqual(request.readContext,http.origin)
        XCTAssertEqual(request.queryItems.last,.init(name:"q",value:"Ana+1"))
        for rows in [[http.member.merging(["scopeId":"other"]){ _,r in r }],[http.member,http.member]] {
            http.overrides=["users":rows]
            do { _=try await client.members(search:"",origin:http.origin); XCTFail("Se aceptó un equipo inválido") } catch { }
        }
    }

    func testHandlingGrantAndRevocationUseTheReviewedMemberOperationAndOneConfirmation() async throws {
        for change in [WarehouseHandlingChange.grant,.revoke] {
            let http=HandlingHTTP(); http.selected=change
            let api=AdminWarehouseHandlingClient(apiClient:http), model=AdminWarehouseHandlingModel(journal:journal())
            await model.propose(http.draft,client:api,origin:http.origin)
            let review=try XCTUnwrap(model.review)
            XCTAssertEqual(review.draft,http.draft); XCTAssertEqual(http.sent.count,1)
            XCTAssertEqual(http.sent[0].0.path,AdminWarehouseHandlingClient.previewPath); XCTAssertNil(http.sent[0].0.idempotencyKey)
            XCTAssertEqual(http.sent[0].1,http.draft.fields)
            await model.confirm(client:api,origin:http.origin)
            let receipt=try XCTUnwrap(model.receipt)
            XCTAssertEqual(receipt.affected,change == .grant ? 1 : 2)
            let expected=http.draft.fields.merging(["confirmation":"CONFIRM_WAREHOUSE_HANDLING","reviewToken":http.token]) { _,r in r }
            XCTAssertEqual(http.sent[1].1,expected); XCTAssertEqual(http.sent[1].0.warehouseCommandContext,http.origin)
            XCTAssertEqual(http.sent[1].0.idempotencyKey,receipt.requestId.uuidString.lowercased())
            await model.confirm(client:api,origin:http.origin); XCTAssertEqual(http.sent.count,2)
        }
    }

    func testHandlingBlocksSelfInactiveScheduledAndOtherNoOpReviews() async throws {
        for (change,reason,active,future) in [(WarehouseHandlingChange.grant,"SELF",0,0),(.grant,"INACTIVE_MEMBER",0,0),
                (.grant,"ALREADY_GRANTED",1,0),(.grant,"SCHEDULED",0,2),(.revoke,"NOT_GRANTED",0,1)] {
            let http=HandlingHTTP();http.selected=change
            http.overrides=["reason":reason,"active":active,"scheduled":future,"reviewToken":NSNull()]
            let api=AdminWarehouseHandlingClient(apiClient:http), model=AdminWarehouseHandlingModel(journal:journal())
            await model.propose(http.draft,client:api,origin:http.origin)
            XCTAssertEqual(model.review?.reason.rawValue,reason)
            await model.confirm(client:api,origin:http.origin)
            XCTAssertNil(model.receipt);XCTAssertEqual(http.sent.count,1)
        }
    }

    func testHandlingChecksTheTargetSessionAndReceiptBeforeAcceptingAChange() async throws {
        let http=HandlingHTTP(),api=AdminWarehouseHandlingClient(apiClient:http)
        for fields:[String:Any] in [["userRef":"other"],["membershipId":"other"],["operation":"TRANSPORT_COST"],["active":1],["reviewToken":"bad"]] {
            http.overrides=fields
            do { _=try await api.preview(http.draft,origin:http.origin); XCTFail() } catch { }
        }
        http.overrides=[:];let review=try await api.preview(http.draft,origin:http.origin)
        for fields:[String:Any] in [["affected":2],["requestId":UUID().uuidString],["warehouseId":"other"],["change":"REVOKE"]] {
            http.overrides=fields
            do { _=try await api.confirm(review,key:UUID(),origin:http.origin); XCTFail() } catch { }
        }
        http.overrides=[:];http.switchAfter=true
        do { _=try await api.preview(http.draft,origin:http.origin); XCTFail() }
        catch { XCTAssertEqual(error as? APICommandError,.contextChanged) }
        let n=http.sent.count
        do { _=try await api.confirm(review,key:UUID(),origin:http.origin); XCTFail() }
        catch { XCTAssertEqual(error as? APICommandError,.contextChanged) }
        XCTAssertEqual(http.sent.count,n)
    }

    func testHandlingRestoresOnlyAnExplicitConfirmationAndResendsTheOriginalKey() async throws {
        let http=HandlingHTTP(), api=AdminWarehouseHandlingClient(apiClient:http), storage=journal()
        let initial=AdminWarehouseHandlingModel(journal:storage)
        await initial.propose(http.draft,client:api,origin:http.origin)
        let scope=try WarehouseCommandScope(client:http,origin:http.origin,branch:"br",action:.handling)
        XCTAssertNil(try storage.pending(in:scope))
        http.loseReceipt=true
        await initial.confirm(client:api,origin:http.origin)
        XCTAssertTrue(initial.uncertain); let entry=try XCTUnwrap(try storage.pending(in:scope))
        let restored=AdminWarehouseHandlingModel(journal:storage)
        _=restored.load(branch:"br",client:http,origin:http.origin)
        XCTAssertEqual(restored.review?.draft,http.draft);XCTAssertTrue(restored.uncertain);XCTAssertEqual(http.sent.count,2)
        await restored.confirm(client:api,origin:http.origin)
        XCTAssertEqual(restored.receipt?.requestId,entry.key);XCTAssertEqual(http.sent[1].1,http.sent[2].1);XCTAssertNil(try storage.pending(in:scope))
    }

    #if canImport(UIKit)
    func testHandlingNetworkPinsScopeAndKeepsPreviewAndConfirmationSeparate() async throws {
        let host=UUID().uuidString.lowercased()+".invalid", config=URLSessionConfiguration.ephemeral
        config.protocolClasses=[RegistrationURLProtocol.self];let session=URLSession(configuration:config)
        defer { RegistrationURLProtocol.install(host,nil); session.invalidateAndCancel() }
        let tokens=SessionTokens(accessToken:"fixture",accessTokenExpiresAt:"2099-01-01T00:00:00Z",refreshToken:"r",
            refreshTokenExpiresAt:"2099-01-01T00:00:00Z",sessionId:"s",userId:"admin",mustChangePassword:false)
        let net=DefaultAPIClient(environment:.init(baseURL:try XCTUnwrap(URL(string:"https://"+host)),appName:"Admin",apiVersion:"v1",buildConfiguration:.debug),
            session:session,tokenStore:InMemoryAuthTokenStore(tokens:tokens),organizationSelectionStore:InMemoryOrganizationSelectionStore(selectedOrganizationId:"org"),
            tokenRefreshCoordinator:TokenRefreshCoordinator())
        let fixture=HandlingHTTP(), api=AdminWarehouseHandlingClient(apiClient:net), key=UUID()
        let review=try await AdminWarehouseHandlingClient(apiClient:fixture).preview(fixture.draft,origin:fixture.origin)
        let reply=try await AdminWarehouseHandlingClient(apiClient:fixture).confirm(review,key:key,origin:fixture.origin)
        let preview=try JSONEncoder().encode(review), receipt=try JSONEncoder().encode(reply)
        let team=try JSONSerialization.data(withJSONObject:["users":[fixture.member]])
        RegistrationURLProtocol.install(host) { request in
            XCTAssertEqual(request.cachePolicy,.reloadIgnoringLocalCacheData)
            XCTAssertEqual(request.value(forHTTPHeaderField:"Authorization"),"Bearer fixture")
            XCTAssertEqual(request.value(forHTTPHeaderField:"X-Organization-Id"),"org")
            XCTAssertNil(request.value(forHTTPHeaderField:"X-Branch-Id"))
            if request.url?.path==AdminWarehouseHandlingClient.teamPath {
                XCTAssertEqual(request.httpMethod,"GET")
                XCTAssertTrue(request.url?.absoluteString.contains("q=Ana%2B1") == true)
                XCTAssertNil(request.value(forHTTPHeaderField:"Idempotency-Key"))
                return (200,team)
            }
            XCTAssertEqual(request.httpMethod,"POST")
            if request.url?.path==AdminWarehouseHandlingClient.previewPath {
                XCTAssertNil(request.value(forHTTPHeaderField:"Idempotency-Key"));return (200,preview)
            }
            XCTAssertEqual(request.url?.path,AdminWarehouseHandlingClient.path)
            XCTAssertEqual(request.value(forHTTPHeaderField:"Idempotency-Key"),key.uuidString.lowercased());return (200,receipt)
        }
        let origin=try net.currentReadContext()
        let members=try await api.members(search:"Ana+1",origin:origin)
        XCTAssertEqual(members.first?.membershipId,"mem")
        let looked=try await api.preview(fixture.draft,origin:origin)
        let confirmed=try await api.confirm(looked,key:key,origin:origin);XCTAssertEqual(confirmed,reply)
    }
    #endif
}
