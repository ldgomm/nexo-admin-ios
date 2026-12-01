import Foundation
import XCTest
@testable import Nexo_Admin

private final class MatchTestClient: APIClient, APIReadContextProviding, @unchecked Sendable {
    let scope = APICommandContext(organizationId:"org",userId:"u",sessionId:"s")
    var changed=false, switchAfter=false
    var sent=[APIEndpoint]()
    var bodies=[Data]()
    var json=Data()
    func currentReadContext() throws -> APICommandContext {
        changed ? .init(organizationId:"other",userId:"u",sessionId:"s") : scope
    }
    func send<R:Decodable & Sendable>(_ endpoint:APIEndpoint) async throws -> R {
        sent.append(endpoint); if switchAfter { changed=true }; return try JSONDecoder().decode(R.self,from:json)
    }
    func send<B:Encodable & Sendable,R:Decodable & Sendable>(_ endpoint:APIEndpoint,body:B) async throws -> R {
        bodies.append(try JSONEncoder().encode(body)); return try await send(endpoint)
    }
}

@MainActor final class AdminCustomerMatchTests: XCTestCase {
    private let token=String(repeating:"b",count:64)
    private func customer(_ id:String) -> AdminCustomerSummary { .init(id:id,displayName:"Same name",customerType:"PERSON",status:.active) }
    private func row(_ id:String,_ signals:[CustomerMatchSignal]=[.name]) -> AdminCustomerMatch {
        .init(customer:customer(id),signals:signals,reviewToken:token,decision:.pending)
    }
    private func payload(_ ref:String="a",_ ids:[String]=["b"],_ signals:[String]=["SAME_NAME"],_ next:Any=NSNull()) throws -> Data {
        func summary(_ id:String)->[String:String] { ["id":id,"displayName":"Demo","customerType":"PERSON","status":"ACTIVE"] }
        return try JSONSerialization.data(withJSONObject:["source":summary(ref),"candidates":ids.map {
            ["customer":summary($0),"signals":signals,"reviewToken":token,"decision":"PENDING"] as [String:Any]
        },"nextCursor":next] as [String:Any])
    }

    func testCustomerMatchesUseTheFrozenReadScopeAndLiteralReference() async throws {
        let http=MatchTestClient(); http.json=try payload("a+%/b")
        let page=try await AdminCustomerDirectoryClient(apiClient:http).matches(for:"a+%/b",cursor:"next",limit:1,origin:http.scope)
        XCTAssertEqual(page.candidates.first?.signals,[.name])
        let sent=try XCTUnwrap(http.sent.first); XCTAssertEqual(sent.path,"/api/v1/admin/customers/matches"); XCTAssertEqual(sent.method,.get)
        XCTAssertEqual(sent.readContext,http.scope); XCTAssertNil(sent.customerMatchContext)
        XCTAssertEqual(Dictionary(uniqueKeysWithValues:sent.queryItems.map { ($0.name,$0.value ?? "") }),["customer":"a+%/b","limit":"1","cursor":"next"])
        XCTAssertEqual(sent.frozenContext,http.scope)
    }

    func testCustomerMatchesRejectSelfWrongSourceRepeatedSignalsAndInvalidPaging() async throws {
        let http=MatchTestClient()
        for invalid in [try payload("other"),try payload("a",["a"]),try payload("a",["b","b"]),
                        try payload("a",["b"],[]),try payload("a",["b"],["SAME_NAME","SAME_NAME"]),try payload("a",[],[],"next")] {
            http.json=invalid
            do { _=try await AdminCustomerDirectoryClient(apiClient:http).matches(for:"a",cursor:nil,origin:http.scope); XCTFail() } catch {}
        }
    }

    func testCustomerDecisionUsesADedicatedContextAndChecksTheReturnedPair() async throws {
        let http=MatchTestClient(); let client=AdminCustomerDirectoryClient(apiClient:http)
        let cmd=AdminCustomerSeparateRequest(source:"a",candidate:"b",reviewToken:token,reason:.distinct); let key=UUID()
        func response(_ target:String)throws -> Data {
            try JSONSerialization.data(withJSONObject:["decisionId":UUID().uuidString,"source":"a","candidate":target,"reviewToken":token,"reason":"CONFIRMED_DISTINCT","decision":"KEPT_SEPARATE"])
        }
        http.json=try response("b"); _=try await client.keepSeparate(cmd,key:key,origin:http.scope)
        let sent=try XCTUnwrap(http.sent.first); XCTAssertEqual(sent.path,AdminCustomerDirectoryClient.separatePath)
        XCTAssertEqual(sent.method,.post); XCTAssertEqual(sent.idempotencyKey,key.uuidString.lowercased())
        XCTAssertEqual(sent.frozenContext,http.scope); XCTAssertEqual(sent.customerMatchContext,http.scope); XCTAssertNil(sent.readContext)
        let body=try XCTUnwrap(JSONSerialization.jsonObject(with:XCTUnwrap(http.bodies.first)) as? [String:String])
        XCTAssertEqual(Set(body.keys),["source","candidate","reviewToken","reason"])
        http.json=try response("c")
        do { _=try await client.keepSeparate(cmd,key:key,origin:http.scope); XCTFail() } catch { XCTAssertTrue(error is AppError) }
    }

    func testCustomerReviewBlocksAChangedSessionBeforeAndAfterTheRequest() async throws {
        let http=MatchTestClient(); http.json=try payload(); let client=AdminCustomerDirectoryClient(apiClient:http)
        http.changed=true
        do { _=try await client.matches(for:"a",cursor:nil,origin:http.scope); XCTFail() } catch { XCTAssertTrue(error is APICommandError) }
        XCTAssertTrue(http.sent.isEmpty); http.changed=false; http.switchAfter=true
        do { _=try await client.matches(for:"a",cursor:nil,origin:http.scope); XCTFail() } catch { XCTAssertTrue(error is APICommandError) }
    }

    func testCustomerMatchPreviewDoesNotSaveAndRejectsUnsupportedReasons() async {
        let http=MatchTestClient(), model=AdminCustomerMatchModel(), r=row("b")
        await model.load("a",origin:http.scope) { _,_,_ in .init(source:self.customer("a"),candidates:[r],nextCursor:nil) }
        XCTAssertNil(model.pending)
        XCTAssertFalse(AdminCustomerDirectoryClient.canRecordMatchDecision(["business.customers.view"]))
        XCTAssertTrue(AdminCustomerDirectoryClient.canRecordMatchDecision(["business.full_access"]))
        model.prepare(r,reason:.distinct,allowed:false); XCTAssertNil(model.pending)
        model.prepare(r,reason:.sharedContact,allowed:true); XCTAssertNil(model.pending)
        model.prepare(r,reason:.distinct,allowed:true); XCTAssertEqual(model.pending?.candidate,"b")
        model.cancel(); XCTAssertNil(model.pending); XCTAssertEqual(model.rows.first?.decision,.pending)
    }

    func testCustomerMatchConfirmationRetriesTheSameKeyAfterAnAmbiguousResponse() async {
        let http=MatchTestClient(), model=AdminCustomerMatchModel(), r=row("b",[.email])
        await model.load("a",origin:http.scope) { _,_,_ in .init(source:self.customer("a"),candidates:[r],nextCursor:nil) }
        model.prepare(r,reason:.sharedContact,allowed:true); var keys=[UUID]()
        await model.confirm(allowed:true,origin:http.scope) { _,k,_ in keys.append(k); throw AppError.transport("offline") }
        XCTAssertNotNil(model.pending); XCTAssertEqual(model.rows.first?.decision,.pending)
        await model.confirm(allowed:true,origin:http.scope) { cmd,k,_ in
            keys.append(k); return .init(decisionId:UUID(),decision:.separate,source:cmd.source,candidate:cmd.candidate,reviewToken:cmd.reviewToken,reason:cmd.reason)
        }
        XCTAssertNil(model.pending); XCTAssertEqual(keys.count,2); XCTAssertEqual(Set(keys).count,1); XCTAssertEqual(model.rows.first?.decision,.separate)
    }

    func testCustomerMatchStaleReviewRequiresReloadAndDeniedReadClearsRows() async {
        let http=MatchTestClient(), model=AdminCustomerMatchModel(), r=row("b")
        await model.load("a",origin:http.scope) { _,_,_ in .init(source:self.customer("a"),candidates:[r],nextCursor:"n") }
        model.prepare(r,reason:.distinct,allowed:true)
        await model.confirm(allowed:true,origin:http.scope) { _,_,_ in throw CustomerMatchRequestError.rejected(409) }
        XCTAssertNil(model.pending); XCTAssertNil(model.source); XCTAssertTrue(model.rows.isEmpty)
        await model.load("a",origin:http.scope) { _,_,_ in .init(source:self.customer("a"),candidates:[r],nextCursor:"n") }
        await model.load("a",origin:http.scope,more:true) { _,_,_ in throw AppError.forbidden }
        XCTAssertNil(model.source); XCTAssertTrue(model.rows.isEmpty); XCTAssertNil(model.nextCursor)
    }

    #if canImport(UIKit)
    func testCustomerMatchRealTransportEscapesReferencesAndSendsTheReviewedCommand() async throws {
        let host=UUID().uuidString.lowercased()+".invalid"; let cfg=URLSessionConfiguration.ephemeral
        cfg.protocolClasses=[RegistrationURLProtocol.self]; let session=URLSession(configuration:cfg)
        defer { RegistrationURLProtocol.install(host,nil); session.invalidateAndCancel() }
        let tokens=SessionTokens(accessToken:"fixture",accessTokenExpiresAt:"2099-01-01T00:00:00Z",refreshToken:"fixture-r",refreshTokenExpiresAt:"2099-01-01T00:00:00Z",sessionId:"s",userId:"u",mustChangePassword:false)
        let env=AppEnvironment(baseURL:URL(string:"https://"+host)!,appName:"Nexo Admin",apiVersion:"v1",buildConfiguration:.debug)
        let net=DefaultAPIClient(environment:env,session:session,tokenStore:InMemoryAuthTokenStore(tokens:tokens),
            organizationSelectionStore:InMemoryOrganizationSelectionStore(selectedOrganizationId:"org"),tokenRefreshCoordinator:TokenRefreshCoordinator())
        let key=UUID(), mask=token; let first=try payload("a+b")
        RegistrationURLProtocol.install(host) { req in
            XCTAssertEqual(req.value(forHTTPHeaderField:"X-Organization-Id"),"org"); XCTAssertEqual(req.value(forHTTPHeaderField:"Authorization"),"Bearer fixture")
            let url=try XCTUnwrap(req.url)
            if req.httpMethod=="GET" {
                XCTAssertTrue(url.absoluteString.contains("%2B")); XCTAssertEqual(url.path,AdminCustomerDirectoryClient.matchesPath)
                return (200,first)
            }
            XCTAssertEqual(url.path,AdminCustomerDirectoryClient.separatePath);XCTAssertEqual(req.httpMethod,"POST")
            XCTAssertEqual(req.value(forHTTPHeaderField:"Idempotency-Key"),key.uuidString.lowercased())
            return (200,try JSONSerialization.data(withJSONObject:["decisionId":UUID().uuidString,"source":"a+b","candidate":"b","reviewToken":mask,"reason":"CONFIRMED_DISTINCT","decision":"KEPT_SEPARATE"]))
        }
        let client=AdminCustomerDirectoryClient(apiClient:net), origin=try net.currentReadContext()
        let page=try await client.matches(for:"a+b",cursor:nil,origin:origin)
        let hit=try XCTUnwrap(page.candidates.first)
        _=try await client.keepSeparate(.init(source:page.source.id,candidate:hit.id,reviewToken:hit.reviewToken,reason:.distinct),key:key,origin:origin)
    }
    #endif
}
