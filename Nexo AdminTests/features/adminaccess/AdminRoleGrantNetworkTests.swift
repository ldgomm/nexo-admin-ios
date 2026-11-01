import Foundation
import XCTest
@testable import Nexo_Admin

private final class RoleGrantURLProtocol: URLProtocol, @unchecked Sendable {
    @MainActor static var handler: ((URLRequest) throws -> (Int, Data, [String: String]))?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Task { @MainActor in
            do {
                let (status, body, headers) = try XCTUnwrap(Self.handler)(request)
                let response = try XCTUnwrap(HTTPURLResponse(url: XCTUnwrap(request.url), statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers))
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: body); client?.urlProtocolDidFinishLoading(self)
            } catch { client?.urlProtocol(self, didFailWithError: error) }
        }
    }
    override func stopLoading() { }
}

@MainActor
final class AdminRoleGrantNetworkTests: XCTestCase {
    private let headers = ["Content-Type": "application/json", "Cache-Control": "no-store"]
    private func tokens(session: String = "session") -> SessionTokens {
        let end = ISO8601DateFormatter().string(from: Date().addingTimeInterval(3600))
        return SessionTokens(accessToken: UUID().uuidString, accessTokenExpiresAt: end, refreshToken: UUID().uuidString,
            refreshTokenExpiresAt: end, sessionId: session, userId: "actor", mustChangePassword: false)
    }
    private func client(_ store: InMemoryAuthTokenStore, _ org: InMemoryOrganizationSelectionStore,
                        url: String = "https://nexo.example.invalid") -> RemoteAdminRoleGrantRepository {
        RemoteAdminRoleGrantRepository(baseURL: URL(string: url)!, tokenStore: store, organizationStore: org, protocolClasses: [RoleGrantURLProtocol.self])
    }
    private func bodyFree(_ request: URLRequest) {
        XCTAssertTrue(request.httpBody?.isEmpty ?? true); XCTAssertNil(request.httpBodyStream)
        XCTAssertNil(request.url?.query)
        for field in ["Content-Type", "Transfer-Encoding", "X-Branch-Id", "X-Legal-Entity-Id", "X-Organization-Activity-Id", "X-Activity-Id", "X-Scope-Type", "X-Resource-Id", "X-Field-Id", "Cookie"] {
            XCTAssertNil(request.value(forHTTPHeaderField: field))
        }
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-Organization-Id"), "org")
        XCTAssertEqual(request.cachePolicy, .reloadIgnoringLocalCacheData); XCTAssertFalse(request.httpShouldHandleCookies)
    }
    func testCatalogUsesAuthenticatedBodyFreeOrganizationRequest() async throws {
        let store = InMemoryAuthTokenStore(tokens: tokens()), org = InMemoryOrganizationSelectionStore(selectedOrganizationId: "org")
        let expected = AdminRoleGrantCatalog(schemaVersion: 1, scope: "ORGANIZATION", roles: [grantRole()])
        RoleGrantURLProtocol.handler = { request in
            self.bodyFree(request); XCTAssertEqual(request.httpMethod, "GET"); XCTAssertEqual(request.url?.path, "/api/v1/admin/roles/catalog")
            XCTAssertNil(request.value(forHTTPHeaderField: "Idempotency-Key"))
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer " + (try XCTUnwrap(store.readTokens())).accessToken)
            return (200, try JSONEncoder().encode(expected), self.headers)
        }
        let result = try await client(store, org).catalog(authority: grantAuthority()); XCTAssertEqual(result, expected)
    }
    func testAssignmentAndRevocationSendFrozenVersionHashReasonAndKey() async throws {
        let store = InMemoryAuthTokenStore(tokens: tokens()), org = InMemoryOrganizationSelectionStore(selectedOrganizationId: "org")
        for action in AdminRoleGrantAction.allCases {
            let command = grantCommand(action: action), receipt = grantReceipt(grantCommand(action: action))
            RoleGrantURLProtocol.handler = { request in
                self.bodyFree(request); XCTAssertEqual(request.httpMethod, "POST")
                XCTAssertEqual(request.url?.path, "/api/v1/admin/memberships/member/roles/role/" + action.rawValue.lowercased())
                XCTAssertEqual(request.value(forHTTPHeaderField: "If-Match"), "\"0\"")
                XCTAssertEqual(request.value(forHTTPHeaderField: "X-Role-Definition-Hash"), command.role.roleDefinitionHash)
                XCTAssertEqual(request.value(forHTTPHeaderField: "X-Reason-Code"), "ACCESS_REVIEW")
                XCTAssertEqual(request.value(forHTTPHeaderField: "Idempotency-Key"), command.id)
                return (200, try JSONEncoder().encode(receipt), self.headers)
            }
            let result = try await client(store, org).execute(command, authority: grantAuthority()); XCTAssertEqual(result, receipt)
        }
    }
    func testForbiddenOrChangedOrganizationNeverDispatches() async {
        var count = 0; RoleGrantURLProtocol.handler = { _ in count += 1; return (200, Data(), self.headers) }
        let store = InMemoryAuthTokenStore(tokens: tokens()), org = InMemoryOrganizationSelectionStore(selectedOrganizationId: "foreign")
        do { _ = try await client(store, org).execute(grantCommand(), authority: grantAuthority()); XCTFail("Expected rejection") } catch { }
        org.selectOrganization(id: "org")
        do { _ = try await client(store, org).catalog(authority: grantAuthority(["admin.full_access"])); XCTFail("Expected rejection") } catch { }
        XCTAssertEqual(count, 0)
    }
    func testLateUnauthorizedResponseCannotClearReplacementSession() async throws {
        let store = InMemoryAuthTokenStore(tokens: tokens()), org = InMemoryOrganizationSelectionStore(selectedOrganizationId: "org")
        RoleGrantURLProtocol.handler = { _ in try store.saveTokens(self.tokens(session: "replacement")); return (401, Data(), self.headers) }
        do { _ = try await client(store, org).execute(grantCommand(), authority: grantAuthority()); XCTFail("Expected rejection") }
        catch { XCTAssertEqual(error as? AdminRoleGrantError, .contextChanged) }
        XCTAssertEqual(try store.readTokens()?.sessionId, "replacement")
    }
    func testServerSegregationAndVersionConflictHaveDistinctSafeMessages() async throws {
        let store = InMemoryAuthTokenStore(tokens: tokens()), org = InMemoryOrganizationSelectionStore(selectedOrganizationId: "org")
        for (code, expected) in [("ADMIN_ROLE_SEGREGATION_CONFLICT", AdminRoleGrantError.segregation), ("ADMIN_ROLE_CONFLICT_REFRESH_REQUIRED", .conflict)] {
            RoleGrantURLProtocol.handler = { _ in (409, try JSONSerialization.data(withJSONObject: ["error": code]), self.headers) }
            do { _ = try await client(store, org).execute(grantCommand(), authority: grantAuthority()); XCTFail("Expected rejection") }
            catch { XCTAssertEqual(error as? AdminRoleGrantError, expected) }
        }
    }
    func testMalformedReceiptAndMissingNoStoreNeverConfirmSuccess() async throws {
        let store = InMemoryAuthTokenStore(tokens: tokens()), org = InMemoryOrganizationSelectionStore(selectedOrganizationId: "org")
        for malformed in [true, false] {
            RoleGrantURLProtocol.handler = { _ in
                let body = malformed ? Data("{}".utf8) : (try JSONEncoder().encode(grantReceipt(grantCommand())))
                return (200, body, malformed ? self.headers : ["Content-Type": "application/json"])
            }
            do { _ = try await client(store, org).execute(grantCommand(), authority: grantAuthority()); XCTFail("Expected rejection") }
            catch { XCTAssertEqual(error as? AdminRoleGrantError, .invalidContract) }
        }
    }
    func testRedirectAndInsecureRemoteURLCannotCarryCommands() async throws {
        let store = InMemoryAuthTokenStore(tokens: tokens()), org = InMemoryOrganizationSelectionStore(selectedOrganizationId: "org")
        var count = 0
        RoleGrantURLProtocol.handler = { _ in count += 1; return (307, Data(), ["Location": "https://other.example.invalid"]) }
        do { _ = try await client(store, org).execute(grantCommand(), authority: grantAuthority()); XCTFail("Expected rejection") } catch { }
        XCTAssertEqual(count, 1)
        for url in ["http://nexo.example.invalid", "https://user@nexo.example.invalid", "https://nexo.example.invalid?x=1"] {
            do { _ = try await client(store, org, url: url).execute(grantCommand(), authority: grantAuthority()); XCTFail("Expected rejection") } catch { }
        }
        XCTAssertEqual(count, 1)
    }
}


extension AdminRoleGrantNetworkTests {
    func testCanonicalNullExpiryPassesThroughRemoteRepository() async throws {
        let store = InMemoryAuthTokenStore(tokens: tokens()), org = InMemoryOrganizationSelectionStore(selectedOrganizationId: "org")
        let command = grantCommand()
        var count = 0
        RoleGrantURLProtocol.handler = { request in
            count += 1
            self.bodyFree(request)
            XCTAssertEqual(request.value(forHTTPHeaderField: "Idempotency-Key"), command.id)
            var payload = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(grantReceipt(command))) as? [String: Any])
            payload["validUntil"] = NSNull()
            return (200, try JSONSerialization.data(withJSONObject: payload), self.headers)
        }
        defer { RoleGrantURLProtocol.handler = nil }
        let receipt = try await client(store, org).execute(command, authority: grantAuthority())
        XCTAssertNil(receipt.validUntil)
        XCTAssertEqual(receipt.action, "ASSIGN")
        XCTAssertEqual(count, 1)
    }
}
