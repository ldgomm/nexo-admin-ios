import Foundation
import XCTest
@testable import Nexo_Admin

private final class OnboardingURLProtocol: URLProtocol, @unchecked Sendable {
    @MainActor static var handler: ((URLRequest) throws -> (Int, Data, [String: String]))?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Task { @MainActor in
            do {
                let (status, body, headers) = try XCTUnwrap(Self.handler)(request)
                let response = try XCTUnwrap(HTTPURLResponse(url: XCTUnwrap(request.url), statusCode: status,
                    httpVersion: "HTTP/1.1", headerFields: headers))
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: body); client?.urlProtocolDidFinishLoading(self)
            } catch { client?.urlProtocol(self, didFailWithError: error) }
        }
    }
    override func stopLoading() { }
}
@MainActor
final class AdminOnboardingNetworkTests: XCTestCase {
    private let headers = ["Content-Type": "application/json", "Cache-Control": "no-store"]
    private func tokens(session: String = "session") -> SessionTokens {
        let expires = ISO8601DateFormatter().string(from: Date().addingTimeInterval(3600))
        return SessionTokens(accessToken: UUID().uuidString, accessTokenExpiresAt: expires,
            refreshToken: UUID().uuidString, refreshTokenExpiresAt: expires, sessionId: session, userId: "actor", mustChangePassword: false)
    }
    private func client(store: InMemoryAuthTokenStore, org: InMemoryOrganizationSelectionStore,
                        url: String = "https://nexo.example.invalid") -> RemoteAdminOnboardingRepository {
        RemoteAdminOnboardingRepository(baseURL: URL(string: url)!, tokenStore: store, organizationStore: org,
                                       protocolClasses: [OnboardingURLProtocol.self])
    }
    private func body(_ request: URLRequest) throws -> [String: Any] {
        var data = request.httpBody ?? Data()
        if data.isEmpty, let stream = request.httpBodyStream {
            stream.open(); defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 1024)
            while stream.hasBytesAvailable {
                let n = stream.read(&buffer, maxLength: buffer.count)
                guard n > 0 else { break }; data.append(contentsOf: buffer.prefix(n))
            }
        }
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
    func testIssueSendsOnlyEmailAndProofWithFrozenAuthHeaders() async throws {
        let t = tokens(), store = InMemoryAuthTokenStore(tokens: tokens())
        try store.saveTokens(t)
        let org = InMemoryOrganizationSelectionStore(selectedOrganizationId: "org")
        let draft = try AdminOnboardingDraft.create(email: "invite@example.invalid"), receipt = onboardingIssueReceipt()
        OnboardingURLProtocol.handler = { request in
            XCTAssertEqual(request.url?.path, "/api/v1/admin/invitations"); XCTAssertNil(request.url?.query)
            XCTAssertEqual(request.httpMethod, "POST"); XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer " + t.accessToken)
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Organization-Id"), "org")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Idempotency-Key"), draft.key)
            XCTAssertEqual(request.cachePolicy, .reloadIgnoringLocalCacheData)
            XCTAssertFalse(request.httpShouldHandleCookies)
            XCTAssertEqual(request.value(forHTTPHeaderField: "Cache-Control"), "no-store")
            let json = try self.body(request); XCTAssertEqual(Set(json.keys), ["email", "activationToken"])
            XCTAssertEqual(json["activationToken"] as? String, draft.activationToken)
            return (200, try JSONEncoder().encode(receipt), self.headers)
        }
        let result = try await client(store: store, org: org).issue(draft, authority: onboardingAuthority())
        XCTAssertEqual(result, receipt)
    }
    func testAnonymousActivationCarriesFiveFieldsAndNoActorHeaders() async throws {
        let store = InMemoryAuthTokenStore(tokens: tokens()), org = InMemoryOrganizationSelectionStore(selectedOrganizationId: "org")
        let prior = try store.readTokens()?.sessionId, proof = try onboardingProof()
        OnboardingURLProtocol.handler = { request in
            XCTAssertEqual(request.url?.path, "/api/v1/auth/invitations/activate")
            for header in ["Authorization", "X-Organization-Id", "Idempotency-Key", "Cookie"] {
                XCTAssertNil(request.value(forHTTPHeaderField: header))
            }
            let json = try self.body(request)
            XCTAssertEqual(Set(json.keys), ["organizationUuid", "invitationId", "email", "activationToken", "newPassword"])
            return (200, try JSONEncoder().encode(onboardingActivationReceipt(proof)), self.headers)
        }
        let result = try await client(store: store, org: org).activate(proof, password: String(repeating: "p", count: 20))
        XCTAssertFalse(result.sessionIssued); XCTAssertEqual(result.rolesAssigned, 0)
        XCTAssertEqual(try store.readTokens()?.sessionId, prior)
    }
    func testProof401DoesNotClearExistingAuthenticatedActor() async throws {
        let store = InMemoryAuthTokenStore(tokens: tokens()), org = InMemoryOrganizationSelectionStore(selectedOrganizationId: "org")
        OnboardingURLProtocol.handler = { _ in (401, Data(), self.headers) }
        do { _ = try await client(store: store, org: org).activate(onboardingProof(), password: String(repeating: "p", count: 20)); XCTFail("Expected rejection") }
        catch { XCTAssertEqual(error as? AdminOnboardingError, .rejected(401)) }
        XCTAssertEqual(try store.readTokens()?.sessionId, "session"); XCTAssertEqual(org.selectedOrganizationId, "org")
    }
    func testMissingAuthorityOrChangedOrganizationNeverDispatches() async throws {
        var count = 0; OnboardingURLProtocol.handler = { _ in count += 1; return (200, Data(), self.headers) }
        let draft = try AdminOnboardingDraft.create(email: "invite@example.invalid")
        let store = InMemoryAuthTokenStore(tokens: tokens()), org = InMemoryOrganizationSelectionStore(selectedOrganizationId: "foreign")
        do { _ = try await client(store: store, org: org).issue(draft, authority: onboardingAuthority()); XCTFail("Expected context rejection") } catch { }
        org.selectOrganization(id: "org")
        do { _ = try await client(store: store, org: org).issue(draft, authority: onboardingAuthority(["admin.full_access"])); XCTFail("Expected permission rejection") } catch { }
        XCTAssertEqual(count, 0)
    }
    func testLate401CannotInvalidateReplacementSession() async throws {
        let store = InMemoryAuthTokenStore(tokens: tokens()), org = InMemoryOrganizationSelectionStore(selectedOrganizationId: "org")
        OnboardingURLProtocol.handler = { _ in try store.saveTokens(self.tokens(session: "replacement")); return (401, Data(), self.headers) }
        do { _ = try await client(store: store, org: org).issue(AdminOnboardingDraft.create(email: "invite@example.invalid"), authority: onboardingAuthority()); XCTFail("Expected stale rejection") }
        catch { XCTAssertEqual(error as? AdminOnboardingError, .contextChanged) }
        XCTAssertEqual(try store.readTokens()?.sessionId, "replacement")
    }
    func testRedirectResponseIsNotTreatedAsSuccessAndDelegateRejectsForwarding() async throws {
        let store = InMemoryAuthTokenStore(tokens: tokens()), org = InMemoryOrganizationSelectionStore(selectedOrganizationId: "org")
        var count = 0
        OnboardingURLProtocol.handler = { _ in count += 1; return (307, Data(), ["Location": "https://other.example.invalid"]) }
        do { _ = try await client(store: store, org: org).issue(AdminOnboardingDraft.create(email: "invite@example.invalid"), authority: onboardingAuthority()); XCTFail("Expected redirect rejection") }
        catch { XCTAssertEqual(error as? AdminOnboardingError, .rejected(307)) }
        XCTAssertEqual(count, 1)
        let session = URLSession(configuration: .ephemeral), url = URL(string: "https://other.example.invalid")!
        let request = URLRequest(url: url), task = session.dataTask(with: url)
        let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 307, httpVersion: nil, headerFields: nil))
        var allowed = true
        APICommandRedirectPolicy().urlSession(session, task: task, willPerformHTTPRedirection: response, newRequest: request) { allowed = $0 != nil }
        XCTAssertFalse(allowed); task.cancel(); session.invalidateAndCancel()
    }
    func testResponseWithoutNoStoreOrWithMalformedReceiptIsRejected() async throws {
        let store = InMemoryAuthTokenStore(tokens: tokens()), org = InMemoryOrganizationSelectionStore(selectedOrganizationId: "org")
        for missingHeader in [true, false] {
            OnboardingURLProtocol.handler = { _ in
                let data = missingHeader ? (try JSONEncoder().encode(onboardingIssueReceipt())) : Data("{}".utf8)
                return (200, data, missingHeader ? ["Content-Type": "application/json"] : self.headers)
            }
            do { _ = try await client(store: store, org: org).issue(AdminOnboardingDraft.create(email: "invite@example.invalid"), authority: onboardingAuthority()); XCTFail("Expected receipt rejection") }
            catch { XCTAssertEqual(error as? AdminOnboardingError, .invalidReceipt) }
        }
    }
    func testCredentialsInBaseURLAndInsecureRemoteTransportAreRejected() async throws {
        var count = 0; OnboardingURLProtocol.handler = { _ in count += 1; return (200, Data(), self.headers) }
        let store = InMemoryAuthTokenStore(tokens: tokens()), org = InMemoryOrganizationSelectionStore(selectedOrganizationId: "org")
        for url in ["http://nexo.example.invalid", "https://user@nexo.example.invalid", "https://nexo.example.invalid?x=1"] {
            do { _ = try await client(store: store, org: org, url: url).activate(onboardingProof(), password: String(repeating: "p", count: 20)); XCTFail("Expected URL rejection") } catch { }
        }
        XCTAssertEqual(count, 0)
    }
}
