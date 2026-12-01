import Foundation
import XCTest
@testable import Nexo_Admin

private final class MergeTestClient: APIClient, APIReadContextProviding, @unchecked Sendable {
    let scope = APICommandContext(organizationId:"org",userId:"u",sessionId:"s")
    var response = Data()
    var changed = false
    var changeAfter = false
    var requests = [APIEndpoint]()
    var lastBody: Data?
    func currentReadContext() throws -> APICommandContext {
        changed ? .init(organizationId:"changed",userId:"u",sessionId:"s") : scope
    }
    func send<R: Decodable & Sendable>(_ endpoint: APIEndpoint) async throws -> R {
        requests.append(endpoint)
        if changeAfter { changed = true }
        return try JSONDecoder().decode(R.self,from:response)
    }
    func send<B: Encodable & Sendable,R: Decodable & Sendable>(_ endpoint: APIEndpoint, body: B) async throws -> R {
        lastBody = try JSONEncoder().encode(body)
        return try await send(endpoint)
    }
}

@MainActor final class AdminCustomerMergeTests: XCTestCase {
    private let token = String(repeating:"a",count:64)
    private func person(_ id: String,_ status: AdminCustomerStatus = .active,_ type: String = "PERSON") -> AdminCustomerSummary {
        .init(id:id,displayName:"Demo",customerType:type,status:status)
    }
    private func match(_ id: String) -> AdminCustomerMatch { .init(customer:person(id),signals:[.name],reviewToken:token,decision:.pending) }
    private func data(_ fields: [String:Any]) throws -> Data { try JSONSerialization.data(withJSONObject:fields) }
    private func response(_ alias: String,_ primary: String) -> [String:Any] {
        ["alias":alias,"primary":primary,"reviewToken":token,"decision":"MERGED","decisionId":UUID().uuidString]
    }

    func testCustomerMergeRequiresExplicitPrimaryAttestationAndPermission() {
        let http=MergeTestClient(), model=AdminCustomerMergeModel(), a=person("a"), b=match("b")
        for (primary,checked,allowed) in [(nil as String?,true,true),("x",true,true),("a",false,true),("a",true,false)] {
            model.prepare(source:a,match:b,primary:primary,confirmed:checked,allowed:allowed,origin:http.scope)
            XCTAssertNil(model.command)
        }
        XCTAssertTrue(AdminCustomerDirectoryClient.eligiblePrimaries(person("a",.blocked),person("b")).isEmpty)
        XCTAssertTrue(AdminCustomerDirectoryClient.eligiblePrimaries(person("a"),person("b",.active,"COMPANY")).isEmpty)
        XCTAssertTrue(AdminCustomerDirectoryClient.eligiblePrimaries(person("a",.active,"FINAL_CONSUMER"),person("b",.active,"FINAL_CONSUMER")).isEmpty)
        XCTAssertEqual(AdminCustomerDirectoryClient.eligiblePrimaries(person("a",.inactive),person("b")).map(\.id),["b"])
        model.prepare(source:a,match:b,primary:"b",confirmed:true,allowed:true,origin:http.scope)
        XCTAssertEqual(model.command?.alias,"a"); XCTAssertEqual(model.command?.primary,"b")
    }

    func testCustomerMergeFreezesTheCommandAndRejectsAReversedReceipt() async throws {
        let http=MergeTestClient(), client=AdminCustomerDirectoryClient(apiClient:http)
        let cmd=AdminCustomerMergeRequest(alias:"a",primary:"b",reviewToken:token), key=UUID()
        http.response=try data(response("a","b"))
        _=try await client.merge(cmd,key:key,origin:http.scope)
        let endpoint=try XCTUnwrap(http.requests.first)
        XCTAssertEqual(endpoint.method,.post); XCTAssertEqual(endpoint.path,AdminCustomerDirectoryClient.mergePath)
        XCTAssertEqual(endpoint.customerMatchContext,http.scope); XCTAssertEqual(endpoint.idempotencyKey,key.uuidString.lowercased())
        let sent=try XCTUnwrap(JSONSerialization.jsonObject(with:XCTUnwrap(http.lastBody)) as? [String:String])
        XCTAssertEqual(sent,["alias":"a","primary":"b","confirmation":"SAME_CUSTOMER_VERIFIED","reviewToken":token])
        http.response=try data(response("b","a"))
        do { _=try await client.merge(cmd,key:key,origin:http.scope); XCTFail() } catch { XCTAssertTrue(error is AppError) }
        http.changed=true
        do { _=try await client.merge(cmd,key:key,origin:http.scope); XCTFail() } catch { XCTAssertTrue(error is APICommandError) }
        XCTAssertEqual(http.requests.count,2)
    }

    func testCustomerMergeRetriesOneKeyAndHonoursAChangedReview() async {
        let http=MergeTestClient(), model=AdminCustomerMergeModel()
        model.prepare(source:person("a"),match:match("b"),primary:"a",confirmed:true,allowed:true,origin:http.scope)
        var keys=[UUID]()
        await model.submit(allowed:true,origin:http.scope) { _,key,_ in keys.append(key); throw AppError.transport("offline") }
        XCTAssertNotNil(model.command); XCTAssertFalse(model.needsRefresh)
        await model.submit(allowed:true,origin:http.scope) { cmd,key,_ in
            keys.append(key); return .init(alias:cmd.alias,primary:cmd.primary,reviewToken:cmd.reviewToken,decisionId:UUID(),decision:"MERGED")
        }
        XCTAssertEqual(keys.count,2); XCTAssertEqual(Set(keys).count,1); XCTAssertNotNil(model.receipt); XCTAssertNil(model.command)
        let blocked=AdminCustomerMergeModel()
        blocked.prepare(source:person("a"),match:match("b"),primary:"a",confirmed:true,allowed:true,origin:http.scope)
        await blocked.submit(allowed:true,origin:http.scope) { _,_,_ in throw CustomerMergeConflict.identifiers }
        XCTAssertNil(blocked.command); XCTAssertTrue(blocked.needsRefresh); XCTAssertEqual(blocked.message,CustomerMergeConflict.identifiers.message)
    }

    func testCustomerLineageChecksDirectionOrderingAndReadScope() async throws {
        let http=MergeTestClient(), client=AdminCustomerDirectoryClient(apiClient:http)
        func body(_ p:String,_ aliases:[String],_ decision:Any,_ next:Any=NSNull()) throws -> Data {
            try data(["customer":"a+1","primary":p,"aliases":aliases,"decisionId":decision,"nextCursor":next])
        }
        http.response=try body("p",["a+1"],UUID().uuidString)
        let page=try await client.lineage(for:"a+1",cursor:nil,origin:http.scope)
        XCTAssertEqual(page.primary,"p"); let req=try XCTUnwrap(http.requests.first)
        XCTAssertEqual(req.readContext,http.scope); XCTAssertNil(req.idempotencyKey); XCTAssertEqual(req.method,.get)
        XCTAssertEqual(req.queryItems.first(where:{$0.name=="customer"})?.value,"a+1")
        for invalid in [try body("p",[],NSNull()),try body("a+1",[],UUID().uuidString),try body("p",["p"],UUID().uuidString),
                        try body("p",["b","a"],UUID().uuidString),try body("p",[],UUID().uuidString,"next"),
                        try data(["customer":"a+1","primary":"a+1","aliases":[],"nextCursor":NSNull()])] {
            http.response=invalid
            do { _=try await client.lineage(for:"a+1",cursor:nil,origin:http.scope); XCTFail() } catch {}
        }
        http.response=try body("p",["a+1"],UUID().uuidString); http.changeAfter=true
        do { _=try await client.lineage(for:"a+1",cursor:nil,origin:http.scope); XCTFail() } catch { XCTAssertTrue(error is APICommandError) }
    }

    func testCustomerLineageInvalidatesChangedRootsAndSupportsMoreAliases() async {
        let model=AdminCustomerLineageModel(), scope=MergeTestClient().scope
        await model.load("p",origin:scope) { _,_,_ in .init(customer:"p",primary:"p",decisionId:nil,aliases:["a"],nextCursor:"next") }
        await model.load("p",more:true,origin:scope) { _,cursor,_ in
            XCTAssertEqual(cursor,"next"); return .init(customer:"p",primary:"p",decisionId:nil,aliases:["b"],nextCursor:"next2")
        }
        XCTAssertEqual(model.aliases,["a","b"])
        await model.load("p",more:true,origin:scope) { _,_,_ in .init(customer:"p",primary:"new",decisionId:UUID(),aliases:["c"],nextCursor:nil) }
        XCTAssertNil(model.primary); XCTAssertTrue(model.aliases.isEmpty); XCTAssertNil(model.nextCursor)
    }

    #if canImport(UIKit)
    func testCustomerMergeRealTransportSendsDirectionalCommandAndHandlesConflict() async throws {
        let host=UUID().uuidString.lowercased()+".invalid", cfg=URLSessionConfiguration.ephemeral
        cfg.protocolClasses=[RegistrationURLProtocol.self]; let session=URLSession(configuration:cfg)
        defer { RegistrationURLProtocol.install(host,nil); session.invalidateAndCancel() }
        let tokens=SessionTokens(accessToken:"fixture",accessTokenExpiresAt:"2099-01-01T00:00:00Z",refreshToken:"r",refreshTokenExpiresAt:"2099-01-01T00:00:00Z",sessionId:"s",userId:"u",mustChangePassword:false)
        let env=AppEnvironment(baseURL:URL(string:"https://"+host)!,appName:"Nexo Admin",apiVersion:"v1",buildConfiguration:.debug)
        let net=DefaultAPIClient(environment:env,session:session,tokenStore:InMemoryAuthTokenStore(tokens:tokens),
            organizationSelectionStore:InMemoryOrganizationSelectionStore(selectedOrganizationId:"org"),tokenRefreshCoordinator:TokenRefreshCoordinator())
        let key=UUID(), expected=try data(response("a","b")), fail=try data(["error":"CUSTOMER_MERGE_PRIOR_DECISION"])
        let links=try data(["customer":"a+b","primary":"a+b","aliases":[],"decisionId":NSNull(),"nextCursor":NSNull()])
        RegistrationURLProtocol.install(host) { req in
            let url=try XCTUnwrap(req.url); XCTAssertEqual(req.value(forHTTPHeaderField:"X-Organization-Id"),"org")
            if req.httpMethod=="GET" {
                XCTAssertEqual(url.path,AdminCustomerDirectoryClient.lineagePath); XCTAssertTrue(url.absoluteString.contains("%2B")); return (200,links)
            }
            XCTAssertEqual(req.httpMethod,"POST"); XCTAssertEqual(url.path,AdminCustomerDirectoryClient.mergePath)
            XCTAssertEqual(req.cachePolicy,.reloadIgnoringLocalCacheData)
            XCTAssertEqual(req.value(forHTTPHeaderField:"Idempotency-Key"),key.uuidString.lowercased()); return (200,expected)
        }
        let client=AdminCustomerDirectoryClient(apiClient:net), scope=try net.currentReadContext()
        _=try await client.lineage(for:"a+b",cursor:nil,origin:scope)
        let cmd=AdminCustomerMergeRequest(alias:"a",primary:"b",reviewToken:token)
        _=try await client.merge(cmd,key:key,origin:scope)
        RegistrationURLProtocol.install(host) { _ in (409,fail) }
        do { _=try await client.merge(cmd,key:key,origin:scope); XCTFail() } catch { XCTAssertEqual(error as? CustomerMergeConflict,.opposed) }
    }
    #endif
}
