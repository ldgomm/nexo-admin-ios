import Foundation
import XCTest
@testable import Nexo_Admin

private final class StatusTestClient: APIClient, APIReadContextProviding, @unchecked Sendable {
    let scope = APICommandContext(organizationId:"org",userId:"u",sessionId:"s")
    var switched = false
    var switchAfterRead = false
    var response = Data()
    var error: Error?
    var endpoints = [APIEndpoint]()
    var bodies = [Data]()
    func currentReadContext() throws -> APICommandContext {
        switched ? .init(organizationId:"other",userId:"u",sessionId:"s") : scope
    }
    func send<R: Decodable & Sendable>(_ endpoint: APIEndpoint) async throws -> R {
        endpoints.append(endpoint)
        if let error { throw error }
        if switchAfterRead { switched = true }
        return try JSONDecoder().decode(R.self,from:response)
    }
    func send<B: Encodable & Sendable,R: Decodable & Sendable>(_ endpoint: APIEndpoint, body: B) async throws -> R {
        bodies.append(try JSONEncoder().encode(body))
        return try await send(endpoint)
    }
}

@MainActor final class AdminCustomerStatusTests: XCTestCase {
    private let token = String(repeating:"b",count:64)
    private func review(_ changes: [String:Any] = [:]) throws -> Data {
        let fields: [String:Any] = ["customer":"a+b","status":"ACTIVE","version":7,"target":"INACTIVE","restriction":NSNull(),"reviewToken":token]
        return try JSONSerialization.data(withJSONObject:fields.merging(changes) { _,new in new })
    }
    private func receipt(_ changes: [String:Any] = [:]) throws -> Data {
        let fields: [String:Any] = ["customer":"a+b","previousStatus":"ACTIVE","status":"INACTIVE","version":8,"receiptId":UUID().uuidString,
                                    "reviewToken":token,"reason":"ACCOUNT_REVIEW"]
        return try JSONSerialization.data(withJSONObject:fields.merging(changes) { _,new in new })
    }

    func testCustomerStatusReviewBindsTheScopeAndRequiresAnEligibleTransition() async throws {
        let http=StatusTestClient(), client=AdminCustomerDirectoryClient(apiClient:http)
        http.response=try review()
        let allowed=try await client.statusReview(for:"a+b",origin:http.scope)
        XCTAssertEqual(allowed.target,.inactive); XCTAssertEqual(http.endpoints.first?.readContext,http.scope)
        for fields: [String:Any] in [["customer":"other"],["target":"ACTIVE"],["reviewToken":"bad"],["version":-1],["restriction":"MERGE_LINK"]] {
            http.response=try review(fields)
            do { _=try await client.statusReview(for:"a+b",origin:http.scope); XCTFail("Accepted an inconsistent review") } catch {}
        }
        http.response=try review(["status":"INACTIVE","target":NSNull(),"reviewToken":NSNull(),"restriction":"OTHER_INACTIVATION"])
        let protected=try await client.statusReview(for:"a+b",origin:http.scope)
        XCTAssertNil(protected.target);XCTAssertEqual(protected.restriction,.otherInactivation)
        do { _=try await client.changeStatus(protected,reason:.customerRequest,key:UUID(),origin:http.scope);XCTFail() } catch {}
        XCTAssertTrue(http.bodies.isEmpty)
        http.response=try review();http.switchAfterRead=true
        do { _=try await client.statusReview(for:"a+b",origin:http.scope);XCTFail() } catch { XCTAssertTrue(error is APICommandError) }
    }

    func testCustomerStatusRequiresConfirmationAndChecksTheReceiptFields() async throws {
        let http=StatusTestClient(), client=AdminCustomerDirectoryClient(apiClient:http), model=AdminCustomerStatusModel()
        http.response=try review();await model.load("a+b",client:client,origin:http.scope)
        await model.submit(reason:nil,confirmed:true,allowed:true,client:client,origin:http.scope)
        await model.submit(reason:.accountReview,confirmed:false,allowed:true,client:client,origin:http.scope)
        XCTAssertTrue(http.bodies.isEmpty)
        let selected=try XCTUnwrap(model.review)
        for fields: [String:Any] in [["customer":"other"],["previousStatus":"INACTIVE"],["status":"ACTIVE"],["version":7],
                                     ["reason":"CUSTOMER_REQUEST"],["reviewToken":String(repeating:"a",count:64)]] {
            http.response=try receipt(fields)
            do { _=try await client.changeStatus(selected,reason:.accountReview,key:UUID(),origin:http.scope);XCTFail() }
            catch { XCTAssertTrue(error is AppError) }
        }
        http.response=try receipt()
        await model.submit(reason:.accountReview,confirmed:true,allowed:true,client:client,origin:http.scope)
        XCTAssertEqual(model.receipt?.version,8);XCTAssertFalse(model.needsRetry)
    }

    func testCustomerStatusRetriesAnAmbiguousResponseWithTheSameReasonAndKey() async throws {
        let http=StatusTestClient(), client=AdminCustomerDirectoryClient(apiClient:http), model=AdminCustomerStatusModel()
        http.response=try review();await model.load("a+b",client:client,origin:http.scope)
        http.error=AppError.transport("offline")
        await model.submit(reason:.accountReview,confirmed:true,allowed:true,client:client,origin:http.scope)
        XCTAssertTrue(model.needsRetry);let key=try XCTUnwrap(http.endpoints.last?.idempotencyKey)
        http.error=nil;http.response=try receipt()
        await model.submit(reason:.customerRequest,confirmed:false,allowed:true,client:client,origin:http.scope)
        XCTAssertEqual(http.endpoints.last?.idempotencyKey,key);XCTAssertEqual(http.endpoints.last?.customerMatchContext,http.scope)
        let decoded=try http.bodies.map { try XCTUnwrap(JSONSerialization.jsonObject(with:$0) as? [String:String]) }
        XCTAssertEqual(decoded.count,2); XCTAssertEqual(decoded.first,decoded.last)
        XCTAssertEqual(decoded.last,["customer":"a+b","target":"INACTIVE","reason":"ACCOUNT_REVIEW","reviewToken":token,"confirmation":"CHANGE_CUSTOMER_STATUS"])
        XCTAssertEqual(model.receipt?.status,.inactive)
    }

    func testCustomerStatusDropsAnExpiredReviewAndStopsWhenPermissionIsLost() async throws {
        let http=StatusTestClient(), client=AdminCustomerDirectoryClient(apiClient:http), model=AdminCustomerStatusModel()
        http.response=try review();await model.load("a+b",client:client,origin:http.scope)
        http.error=CustomerMatchRequestError.rejected(409)
        await model.submit(reason:.accountReview,confirmed:true,allowed:true,client:client,origin:http.scope)
        XCTAssertNil(model.review);XCTAssertFalse(model.needsRetry);XCTAssertNil(model.receipt)
        http.error=nil;await model.load("a+b",client:client,origin:http.scope)
        await model.submit(reason:.accountReview,confirmed:true,allowed:false,client:client,origin:http.scope)
        XCTAssertEqual(http.bodies.count,1);XCTAssertNil(model.review)
    }

    #if canImport(UIKit)
    func testCustomerStatusRealTransportChecksTheSelectedCustomerAndCommandHeaders() async throws {
        let host=UUID().uuidString.lowercased()+".invalid", cfg=URLSessionConfiguration.ephemeral
        cfg.protocolClasses=[RegistrationURLProtocol.self];let session=URLSession(configuration:cfg)
        defer { RegistrationURLProtocol.install(host,nil);session.invalidateAndCancel() }
        let tokens=SessionTokens(accessToken:"fixture",accessTokenExpiresAt:"2099-01-01T00:00:00Z",refreshToken:"r",refreshTokenExpiresAt:"2099-01-01T00:00:00Z",sessionId:"s",userId:"u",mustChangePassword:false)
        let env=AppEnvironment(baseURL:URL(string:"https://"+host)!,appName:"Nexo Admin",apiVersion:"v1",buildConfiguration:.debug)
        let network=DefaultAPIClient(environment:env,session:session,tokenStore:InMemoryAuthTokenStore(tokens:tokens),
            organizationSelectionStore:InMemoryOrganizationSelectionStore(selectedOrganizationId:"org"),tokenRefreshCoordinator:TokenRefreshCoordinator())
        let client=AdminCustomerDirectoryClient(apiClient:network), scope=try network.currentReadContext()
        let key=UUID(), initial=try review(), saved=try receipt()
        RegistrationURLProtocol.install(host) { request in
            let url=try XCTUnwrap(request.url)
            XCTAssertEqual(url.path,AdminCustomerDirectoryClient.statusPath)
            XCTAssertEqual(request.value(forHTTPHeaderField:"Authorization"),"Bearer fixture")
            XCTAssertEqual(request.value(forHTTPHeaderField:"X-Organization-Id"),"org")
            XCTAssertEqual(request.cachePolicy,.reloadIgnoringLocalCacheData)
            if request.httpMethod=="GET" {
                XCTAssertTrue(url.absoluteString.contains("customer=a%2Bb"));XCTAssertNil(request.value(forHTTPHeaderField:"Idempotency-Key"))
                return (200,initial)
            }
            XCTAssertEqual(request.httpMethod,"POST");XCTAssertNil(url.query)
            XCTAssertEqual(request.value(forHTTPHeaderField:"Idempotency-Key"),key.uuidString.lowercased())
            return (200,saved)
        }
        let selected=try await client.statusReview(for:"a+b",origin:scope)
        _=try await client.changeStatus(selected,reason:.accountReview,key:key,origin:scope)
        RegistrationURLProtocol.install(host) { _ in (409,Data(#"{"error":"CUSTOMER_STATUS_REVIEW_CHANGED"}"#.utf8)) }
        do { _=try await client.changeStatus(selected,reason:.accountReview,key:key,origin:scope);XCTFail() }
        catch CustomerMatchRequestError.rejected(let code) { XCTAssertEqual(code,409) }
        var unscoped=APIEndpoint(path:AdminCustomerDirectoryClient.statusPath,method:.post,requiresOrganization:true,idempotencyKey:key.uuidString)
        unscoped.headers=["X-Organization-Id":"wrong"]
        do { let _: AdminCustomerStatusReceipt=try await network.send(unscoped,body:["customer":"a+b"]);XCTFail() }
        catch { XCTAssertEqual(error as? APICommandError,.invalidRequest) }
    }
    #endif
}
