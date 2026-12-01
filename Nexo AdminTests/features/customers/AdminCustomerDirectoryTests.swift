import Foundation
import XCTest
@testable import Nexo_Admin

private final class CustomerMockHTTP: APIClient, APIReadContextProviding, @unchecked Sendable {
    let initial = APICommandContext(organizationId: "org_test", userId: "operator", sessionId: "local")
    var changed = false
    var switchDuringRequest = false
    var sent = [APIEndpoint]()
    var payload = #"{"customers":[],"nextCursor":null}"#
    func currentReadContext() throws -> APICommandContext {
        changed ? APICommandContext(organizationId: "other", userId: "operator", sessionId: "local") : initial
    }
    func send<R: Decodable & Sendable>(_ endpoint: APIEndpoint) async throws -> R {
        sent.append(endpoint)
        if switchDuringRequest { changed = true }
        return try JSONDecoder().decode(R.self, from: Data(payload.utf8))
    }
    func send<B: Encodable & Sendable, R: Decodable & Sendable>(_ endpoint: APIEndpoint, body: B) async throws -> R {
        XCTFail("A customer lookup must use GET"); throw AppError.invalidURL
    }
}

@MainActor final class AdminCustomerDirectoryTests: XCTestCase {
    private func row(_ id: String) -> AdminCustomerSummary {
        AdminCustomerSummary(id: id, displayName: "Duplicate name", customerType: "PERSON", status: .active)
    }

    func testCustomerAccessUsesTheTwoOrganisationReadGrants() {
        XCTAssertTrue(AdminCustomerDirectoryClient.allows(["business.customers.view"]))
        XCTAssertTrue(AdminCustomerDirectoryClient.allows(["business.full_access"]))
        for limited in ["customers.view", "business.customers.view@branch", "business.customers.edit", "*", "admin.full_access"] {
            XCTAssertFalse(AdminCustomerDirectoryClient.allows([limited]))
        }
    }

    func testCustomerLookupUsesAuthenticatedReadContextAndLiteralSearch() async throws {
        let http = CustomerMockHTTP()
        let client = AdminCustomerDirectoryClient(apiClient: http)
        _ = try await client.page(.init(query: "  A+B 50%_  ", status: .blocked), cursor: "abc.def", limit: 17, origin: http.initial)
        let endpoint = try XCTUnwrap(http.sent.first)
        XCTAssertEqual(endpoint.path, "/api/v1/admin/customers")
        XCTAssertEqual(endpoint.method, .get)
        XCTAssertEqual(endpoint.readContext, http.initial)
        XCTAssertTrue(endpoint.requiresAuth && endpoint.requiresOrganization)
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: endpoint.queryItems.map { ($0.name, $0.value ?? "") }),
                       ["q":"A+B 50%_", "status":"BLOCKED", "limit":"17", "cursor":"abc.def"])
        XCTAssertNil(endpoint.idempotencyKey)
    }

    #if canImport(UIKit)
    func testCustomerRealTransportEscapesPlusAndCarriesOnlyTheSelectedOrganisation() async throws {
        let host = UUID().uuidString.lowercased() + ".invalid"
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [RegistrationURLProtocol.self]
        let session = URLSession(configuration:cfg)
        defer { RegistrationURLProtocol.install(host,nil); session.invalidateAndCancel() }
        let tokens = SessionTokens(accessToken:"fixture",accessTokenExpiresAt:"2099-01-01T00:00:00Z",
            refreshToken:"fixture-r",refreshTokenExpiresAt:"2099-01-01T00:00:00Z",sessionId:"s",userId:"u",mustChangePassword:false)
        let environment = AppEnvironment(baseURL:URL(string:"https://" + host)!,appName:"Nexo Admin",apiVersion:"v1",buildConfiguration:.debug)
        let net = DefaultAPIClient(environment:environment,session:session,tokenStore:InMemoryAuthTokenStore(tokens:tokens),
            organizationSelectionStore:InMemoryOrganizationSelectionStore(selectedOrganizationId:"org"),tokenRefreshCoordinator:TokenRefreshCoordinator())
        RegistrationURLProtocol.install(host) { request in
            let url = try XCTUnwrap(request.url)
            let parts = try XCTUnwrap(URLComponents(url:url,resolvingAgainstBaseURL:false))
            XCTAssertEqual(parts.path,"/api/v1/admin/customers")
            XCTAssertTrue(parts.percentEncodedQuery?.contains("%2B") == true)
            XCTAssertEqual(parts.queryItems?.first { $0.name == "q" }?.value,"A+B 50%_")
            XCTAssertEqual(request.httpMethod,"GET")
            XCTAssertNil(request.httpBody)
            XCTAssertEqual(request.value(forHTTPHeaderField:"Authorization"),"Bearer fixture")
            XCTAssertEqual(request.value(forHTTPHeaderField:"X-Organization-Id"),"org")
            XCTAssertNil(request.value(forHTTPHeaderField:"Idempotency-Key"))
            return (200,Data(#"{"customers":[],"nextCursor":null}"#.utf8))
        }
        let page = try await AdminCustomerDirectoryClient(apiClient:net).page(.init(query:"A+B 50%_"),cursor:nil,origin:net.currentReadContext())
        XCTAssertTrue(page.customers.isEmpty)
    }
    #endif

    func testCustomerLookupDiscardsChangedSessionBeforeAndAfterTransport() async {
        let http = CustomerMockHTTP()
        let client = AdminCustomerDirectoryClient(apiClient: http)
        http.changed = true
        do { _ = try await client.page(.init(), cursor: nil, origin: http.initial); XCTFail() }
        catch { XCTAssertTrue(error is APICommandError) }
        XCTAssertTrue(http.sent.isEmpty)
        http.changed = false; http.switchDuringRequest = true
        do { _ = try await client.page(.init(), cursor: nil, origin: http.initial); XCTFail() }
        catch { XCTAssertTrue(error is APICommandError) }
        XCTAssertEqual(http.sent.count, 1)
    }

    func testCustomerLookupRejectsMalformedOrNonAdvancingPages() async {
        let http = CustomerMockHTTP()
        let row = #"{"id":"a","displayName":"A","status":"ACTIVE","customerType":"PERSON"}"#
        for bad in [#"{"customers":[]}"#, #"{"customers":[],"nextCursor":"next"}"#,
                    "{\"customers\":[\(row),\(row)],\"nextCursor\":null}",
                    "{\"customers\":[\(row)],\"nextCursor\":\"again\"}"] {
            http.payload = bad
            do { _ = try await AdminCustomerDirectoryClient(apiClient: http).page(.init(), cursor: "again", limit: 1, origin: http.initial); XCTFail() }
            catch {}
        }
    }

    func testCustomerLookupRejectsLongOrMultilineSearchBeforeTransport() async {
        let http = CustomerMockHTTP()
        for query in [String(repeating:"x", count:121), "one\ntwo"] {
            do { _ = try await AdminCustomerDirectoryClient(apiClient: http).page(.init(query:query), cursor:nil, origin:http.initial); XCTFail() }
            catch { XCTAssertTrue(error is AppError) }
        }
        XCTAssertTrue(http.sent.isEmpty)
    }

    func testCustomerPagingKeepsDistinctReferencesAndClearsOnDeniedAccess() async {
        let model = AdminCustomerDirectoryModel(), scope = CustomerMockHTTP().initial
        await model.load(.init(), origin: scope) { _,_,_ in .init(customers:[self.row("a")],nextCursor:"next") }
        await model.load(.init(), origin: scope, more:true) { _,cursor,_ in
            XCTAssertEqual(cursor,"next"); return .init(customers:[self.row("b")],nextCursor:"more")
        }
        XCTAssertEqual(model.rows.map(\.id),["a","b"])
        await model.load(.init(), origin:scope, more:true) { _,_,_ in throw AppError.forbidden }
        XCTAssertTrue(model.rows.isEmpty); XCTAssertNil(model.nextCursor); XCTAssertNotNil(model.error)
    }

    func testCustomerPageRetryPreservesRowsAndRejectsOverlap() async {
        let model = AdminCustomerDirectoryModel(), scope = CustomerMockHTTP().initial
        await model.load(.init(), origin:scope) { _,_,_ in .init(customers:[self.row("a")],nextCursor:"n") }
        await model.load(.init(), origin:scope, more:true) { _,_,_ in throw AppError.transport("offline") }
        XCTAssertEqual(model.rows.map(\.id),["a"]); XCTAssertEqual(model.nextCursor,"n")
        await model.load(.init(), origin:scope, more:true) { _,_,_ in .init(customers:[self.row("a")],nextCursor:nil) }
        XCTAssertEqual(model.rows.map(\.id),["a"]); XCTAssertNotNil(model.error)
        await model.load(.init(), origin:scope, more:true) { _,_,_ in .init(customers:[self.row("b")],nextCursor:nil) }
        XCTAssertEqual(model.rows.map(\.id),["a","b"]); XCTAssertNil(model.nextCursor); XCTAssertNil(model.error)
    }

    func testCustomerLaterSearchWinsWhenEarlierResponseArrivesLast() async {
        let model = AdminCustomerDirectoryModel(), scope = CustomerMockHTTP().initial
        var resume: CheckedContinuation<AdminCustomerPage, Never>?
        let old = Task { @MainActor in
            await model.load(.init(query:"old"), origin:scope) { _,_,_ in await withCheckedContinuation { resume = $0 } }
        }
        while resume == nil { await Task.yield() }
        await model.load(.init(query:"new"), origin:scope) { _,_,_ in .init(customers:[self.row("new")],nextCursor:nil) }
        resume?.resume(returning:.init(customers:[row("old")],nextCursor:"old-page")); await old.value
        XCTAssertEqual(model.rows.map(\.id),["new"]); XCTAssertNil(model.nextCursor); XCTAssertFalse(model.isLoading)
    }
}
