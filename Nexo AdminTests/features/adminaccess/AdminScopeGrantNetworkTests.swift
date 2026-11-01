import Foundation
import XCTest
@testable import Nexo_Admin

private final class ScopeGrantURLProtocol: URLProtocol, @unchecked Sendable {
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
final class AdminScopeGrantNetworkTests: XCTestCase {
    private let headers = ["Content-Type": "application/json", "Cache-Control": "no-store"]
    private func tokens(session: String = "session") -> SessionTokens {
        let end = ISO8601DateFormatter().string(from: Date().addingTimeInterval(3600))
        return SessionTokens(accessToken: UUID().uuidString, accessTokenExpiresAt: end, refreshToken: UUID().uuidString,
            refreshTokenExpiresAt: end, sessionId: session, userId: "actor", mustChangePassword: false)
    }
    private func client(_ store: InMemoryAuthTokenStore, _ org: InMemoryOrganizationSelectionStore,
                        url: String = "https://nexo.example.invalid") -> RemoteAdminRoleGrantRepository {
        RemoteAdminRoleGrantRepository(baseURL: URL(string: url)!, tokenStore: store, organizationStore: org, protocolClasses: [ScopeGrantURLProtocol.self])
    }
    private func bodyFree(_ request: URLRequest) {
        XCTAssertTrue(request.httpBody?.isEmpty ?? true); XCTAssertNil(request.httpBodyStream); XCTAssertNil(request.url?.query)
        for name in ["Content-Type", "Transfer-Encoding", "X-Branch-Id", "X-Legal-Entity-Id", "X-Organization-Activity-Id", "X-Activity-Id", "X-Scope-Type", "X-Resource-Id", "X-Field-Id", "Cookie"] { XCTAssertNil(request.value(forHTTPHeaderField: name)) }
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-Organization-Id"), "org")
        XCTAssertEqual(request.cachePolicy, .reloadIgnoringLocalCacheData); XCTAssertFalse(request.httpShouldHandleCookies)
    }
    func testSnapshotIsAuthenticatedBodyFreeAndBoundToTargetMembership() async throws {
        let store = InMemoryAuthTokenStore(tokens: tokens()), org = InMemoryOrganizationSelectionStore(selectedOrganizationId: "org")
        ScopeGrantURLProtocol.handler = { request in
            self.bodyFree(request); XCTAssertEqual(request.httpMethod, "GET"); XCTAssertEqual(request.url?.path, "/api/v1/admin/memberships/member/scope-grants")
            XCTAssertNil(request.value(forHTTPHeaderField: "Idempotency-Key")); XCTAssertNil(request.value(forHTTPHeaderField: "X-Scope-Grant-Id"))
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer " + (try XCTUnwrap(store.readTokens())).accessToken)
            return (200, try JSONEncoder().encode(scopeSnapshot()), self.headers)
        }
        let result = try await client(store, org).scopedSnapshot(membershipId: "member", authority: scopeAuthority()); XCTAssertEqual(result, scopeSnapshot())
    }
    func testAssignUsesOnlyGrantHeadersAndRevokeOnlyTheExactGrantIdentifier() async throws {
        let store = InMemoryAuthTokenStore(tokens: tokens()), org = InMemoryOrganizationSelectionStore(selectedOrganizationId: "org")
        for action in AdminRoleGrantAction.allCases {
            let command = scopeCommand(action: action), expected = scopeReceipt(scopeCommand(action: action))
            ScopeGrantURLProtocol.handler = { request in
                self.bodyFree(request); XCTAssertEqual(request.httpMethod, "POST")
                XCTAssertEqual(request.url?.path, "/api/v1/admin/memberships/member/roles/role/scope-grants/" + action.rawValue.lowercased())
                XCTAssertEqual(request.value(forHTTPHeaderField: "If-Match"), "\"0\"")
                XCTAssertEqual(request.value(forHTTPHeaderField: "X-Role-Definition-Hash"), command.role.roleDefinitionHash)
                XCTAssertEqual(request.value(forHTTPHeaderField: "Idempotency-Key"), command.id)
                if action == .assign {
                    XCTAssertEqual(request.value(forHTTPHeaderField: "X-Grant-Branch-Id"), scopeLocation().branchId)
                    XCTAssertEqual(request.value(forHTTPHeaderField: "X-Grant-Activity-Id"), scopeLocation().activityId)
                    XCTAssertEqual(request.value(forHTTPHeaderField: "X-Grant-Legal-Entity-Id"), scopeLocation().legalEntityId)
                    XCTAssertEqual(request.value(forHTTPHeaderField: "X-Grant-Until"), command.validUntil)
                    XCTAssertNil(request.value(forHTTPHeaderField: "X-Scope-Grant-Id"))
                } else {
                    XCTAssertEqual(request.value(forHTTPHeaderField: "X-Scope-Grant-Id"), scopeGrant().id)
                    for name in ["X-Grant-Branch-Id", "X-Grant-Activity-Id", "X-Grant-Legal-Entity-Id", "X-Grant-Until", "X-Grant-Field", "X-Grant-Resource"] { XCTAssertNil(request.value(forHTTPHeaderField: name)) }
                }
                return (200, try JSONEncoder().encode(expected), self.headers)
            }
            let result = try await client(store, org).executeScoped(command, authority: scopeAuthority()); XCTAssertEqual(result, expected)
        }
    }
    func testMissingScopePermissionAndChangedOrganizationPreventDispatch() async {
        let store = InMemoryAuthTokenStore(tokens: tokens()), org = InMemoryOrganizationSelectionStore(selectedOrganizationId: "org")
        var count = 0; ScopeGrantURLProtocol.handler = { _ in count += 1; return (200, Data(), self.headers) }
        do { _ = try await client(store, org).executeScoped(scopeCommand(), authority: grantAuthority()); XCTFail("Expected denial") } catch { }
        org.selectOrganization(id: "foreign")
        do { _ = try await client(store, org).scopedSnapshot(membershipId: "member", authority: scopeAuthority()); XCTFail("Expected denial") } catch { }
        XCTAssertEqual(count, 0)
    }
    func testScopeDenialsMalformedResponseAndMissingNoStoreNeverConfirm() async {
        let store = InMemoryAuthTokenStore(tokens: tokens()), org = InMemoryOrganizationSelectionStore(selectedOrganizationId: "org")
        for status in [400, 401, 403, 404, 409, 503] {
            ScopeGrantURLProtocol.handler = { _ in (status, Data("{}".utf8), self.headers) }
            do { _ = try await client(store, org).executeScoped(scopeCommand(), authority: scopeAuthority()); XCTFail("Expected rejection") } catch { }
        }
        for responseHeaders in [headers, ["Content-Type": "application/json"]] {
            ScopeGrantURLProtocol.handler = { _ in (200, Data("{}".utf8), responseHeaders) }
            do { _ = try await client(store, org).scopedSnapshot(membershipId: "member", authority: scopeAuthority()); XCTFail("Expected rejection") } catch { }
        }
        ScopeGrantURLProtocol.handler = { _ in (200, try JSONEncoder().encode(scopeSnapshot()), ["Content-Type": "application/json"]) }
        do { _ = try await client(store, org).scopedSnapshot(membershipId: "member", authority: scopeAuthority()); XCTFail("Expected rejection") } catch { }
    }
    func testScopeSegregationHasItsSpecificMessage() async {
        let store = InMemoryAuthTokenStore(tokens: tokens()), org = InMemoryOrganizationSelectionStore(selectedOrganizationId: "org")
        ScopeGrantURLProtocol.handler = { _ in (409, Data("{\"error\":\"ADMIN_SCOPE_SEGREGATION_CONFLICT\"}".utf8), self.headers) }
        do { _ = try await client(store, org).executeScoped(scopeCommand(), authority: scopeAuthority()); XCTFail("Expected rejection") }
        catch { XCTAssertEqual(error as? AdminRoleGrantError, .segregation) }
    }
    func testLateResponseCannotAffectReplacementSessionAndRedirectIsNotFollowed() async throws {
        let store = InMemoryAuthTokenStore(tokens: tokens()), org = InMemoryOrganizationSelectionStore(selectedOrganizationId: "org")
        ScopeGrantURLProtocol.handler = { _ in try store.saveTokens(self.tokens(session: "replacement")); return (401, Data(), self.headers) }
        do { _ = try await client(store, org).executeScoped(scopeCommand(), authority: scopeAuthority()); XCTFail("Expected rejection") }
        catch { XCTAssertEqual(error as? AdminRoleGrantError, .contextChanged) }
        XCTAssertEqual(try store.readTokens()?.sessionId, "replacement")
        try store.saveTokens(tokens()); var count = 0
        ScopeGrantURLProtocol.handler = { _ in count += 1; return (307, Data(), ["Location": "https://other.example.invalid"]) }
        do { _ = try await client(store, org).executeScoped(scopeCommand(), authority: scopeAuthority()); XCTFail("Expected rejection") } catch { }
        XCTAssertEqual(count, 1)
    }
}
