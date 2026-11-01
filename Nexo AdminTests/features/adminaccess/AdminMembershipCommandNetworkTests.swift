//
//  AdminMembershipCommandNetworkTests.swift
//  Nexo Admin
//
//  Created by José Ruiz on 9/9/26.
//

import Foundation
import XCTest
@testable import Nexo_Admin

final class AdminMembershipCommandNetworkTests: XCTestCase {
    private func client(tokens: InMemoryAuthTokenStore, org: InMemoryOrganizationSelectionStore) -> DefaultAPIClient {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MembershipURLProtocol.self]
        return DefaultAPIClient(environment: .debug, session: URLSession(configuration: config), tokenStore: tokens,
                                organizationSelectionStore: org, tokenRefreshCoordinator: TokenRefreshCoordinator())
    }

    private func tokens(user: String = "actor", session: String = "session") -> SessionTokens {
        let expiresAt = ISO8601DateFormatter().string(from: Date().addingTimeInterval(3600))
        return SessionTokens(accessToken: UUID().uuidString, accessTokenExpiresAt: expiresAt,
                      refreshToken: UUID().uuidString, refreshTokenExpiresAt: expiresAt,
                      sessionId: session, userId: user, mustChangePassword: false)
    }

    func testActualClientBuildsBodylessAuthenticatedFrozenCommand() async throws {
        let intent = membershipIntent()
        let tokenStore = InMemoryAuthTokenStore(tokens: tokens())
        let org = InMemoryOrganizationSelectionStore(selectedOrganizationId: "org")
        MembershipURLProtocol.configure { request in
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.url?.path, "/api/v1/admin/memberships/member/suspend")
            XCTAssertNil(request.url?.query)
            XCTAssertNil(request.httpBody); XCTAssertNil(request.httpBodyStream)
            XCTAssertNil(request.value(forHTTPHeaderField: "Content-Type"))
            XCTAssertNil(request.value(forHTTPHeaderField: "Transfer-Encoding"))
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Organization-Id"), "org")
            XCTAssertEqual(request.value(forHTTPHeaderField: "If-Match"), "\"4\"")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Idempotency-Key"), intent.id)
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Reason-Code"), "ACCESS_REVIEW")
            XCTAssertTrue(request.value(forHTTPHeaderField: "Authorization")?.hasPrefix("Bearer ") == true)
            return (200, Data("{\"ok\":true}".utf8))
        }
        let result: MembershipNetworkAck = try await client(tokens: tokenStore, org: org).send(intent.endpoint(context: membershipAuthority().transport))
        XCTAssertTrue(result.ok); XCTAssertEqual(MembershipURLProtocol.calls, 1)
    }

    func testChangedOrganizationOrSessionBlocksBeforeNetwork() async throws {
        for mismatch in ["organization", "session", "user"] {
            MembershipURLProtocol.configure { _ in XCTFail("Unexpected network request"); return (200, Data()) }
            let store = InMemoryAuthTokenStore(tokens: tokens(user: mismatch == "user" ? "other" : "actor",
                                                            session: mismatch == "session" ? "other" : "session"))
            let org = InMemoryOrganizationSelectionStore(selectedOrganizationId: mismatch == "organization" ? "foreign" : "org")
            do {
                let _: MembershipNetworkAck = try await client(tokens: store, org: org).send(membershipIntent().endpoint(context: membershipAuthority().transport))
                XCTFail("Expected context rejection")
            } catch { XCTAssertEqual(error as? APICommandError, .contextChanged) }
            XCTAssertEqual(MembershipURLProtocol.calls, 0)
        }
    }

    func testBodyQueryAndOrganizationOverrideCannotEnterCommand() async throws {
        for mutation in ["body", "query", "header"] {
            MembershipURLProtocol.configure { _ in XCTFail("Unexpected network request"); return (200, Data()) }
            var endpoint = try membershipIntent().endpoint(context: membershipAuthority().transport)
            if mutation == "query" { endpoint.queryItems = [URLQueryItem(name: "x", value: "1")] }
            if mutation == "header" { endpoint.headers["X-Organization-Id"] = "foreign" }
            let api = client(tokens: InMemoryAuthTokenStore(tokens: tokens()), org: InMemoryOrganizationSelectionStore(selectedOrganizationId: "org"))
            do {
                if mutation == "body" {
                    let _: MembershipNetworkAck = try await api.send(endpoint, body: EmptyRequestBody())
                } else {
                    let _: MembershipNetworkAck = try await api.send(endpoint)
                }
                XCTFail("Expected invalid command")
            } catch { XCTAssertEqual(error as? APICommandError, .invalidRequest) }
            XCTAssertEqual(MembershipURLProtocol.calls, 0)
        }
    }

    func testLateUnauthorizedResponseDoesNotClearReplacementSession() async throws {
        let replacement = tokens(user: "other", session: "other_session")
        let store = InMemoryAuthTokenStore(tokens: tokens())
        let org = InMemoryOrganizationSelectionStore(selectedOrganizationId: "org")
        MembershipURLProtocol.configure { _ in
            try store.saveTokens(replacement); org.selectOrganization(id: "other_org")
            return (401, Data())
        }
        do {
            let _: MembershipNetworkAck = try await client(tokens: store, org: org).send(membershipIntent().endpoint(context: membershipAuthority().transport))
            XCTFail("Expected changed context")
        } catch { XCTAssertEqual(error as? APICommandError, .contextChanged) }
        XCTAssertEqual(try store.readTokens()?.sessionId, "other_session")
        XCTAssertEqual(org.selectedOrganizationId, "other_org")
    }

    func testCurrentSessionUnauthorizedUsesExistingInvalidation() async throws {
        let store = InMemoryAuthTokenStore(tokens: tokens())
        let org = InMemoryOrganizationSelectionStore(selectedOrganizationId: "org")
        MembershipURLProtocol.configure { _ in (401, Data()) }
        do {
            let _: MembershipNetworkAck = try await client(tokens: store, org: org).send(membershipIntent().endpoint(context: membershipAuthority().transport))
            XCTFail("Expected unauthorized")
        } catch { XCTAssertEqual(error as? AppError, .unauthorized) }
        XCTAssertNil(try store.readTokens()); XCTAssertNil(org.selectedOrganizationId)
        XCTAssertEqual(MembershipURLProtocol.calls, 1)
    }

    func testRejectedCommandHasExactHTTPStatusWithoutAutomaticRetry() async throws {
        for status in [302, 400, 403, 404, 409, 500] {
            MembershipURLProtocol.configure { _ in (status, Data("{}".utf8)) }
            do {
                let _: MembershipNetworkAck = try await client(tokens: InMemoryAuthTokenStore(tokens: tokens()),
                    org: InMemoryOrganizationSelectionStore(selectedOrganizationId: "org"))
                    .send(membershipIntent().endpoint(context: membershipAuthority().transport))
                XCTFail("Expected rejection")
            } catch { XCTAssertEqual(error as? APICommandError, .rejected(status)) }
            XCTAssertEqual(MembershipURLProtocol.calls, 1)
        }
    }

    func testExplicitTransportRetryKeepsUUIDAndHeaders() async throws {
        let intent = membershipIntent()
        let endpoint = try intent.endpoint(context: membershipAuthority().transport)
        MembershipURLProtocol.configure { request in
            XCTAssertEqual(request.value(forHTTPHeaderField: "Idempotency-Key"), intent.id)
            XCTAssertEqual(request.value(forHTTPHeaderField: "If-Match"), "\"4\"")
            throw URLError(.timedOut)
        }
        let api = client(tokens: InMemoryAuthTokenStore(tokens: tokens()), org: InMemoryOrganizationSelectionStore(selectedOrganizationId: "org"))
        for _ in 0..<2 {
            do { let _: MembershipNetworkAck = try await api.send(endpoint); XCTFail("Expected timeout") }
            catch { XCTAssertNotNil(error as? AppError) }
        }
        XCTAssertEqual(MembershipURLProtocol.calls, 2)
    }

    func testRedirectDelegateNeverReplaysCommand() throws {
        let url = try XCTUnwrap(URL(string: "https://example.invalid/redirect"))
        let request = URLRequest(url: url)
        let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 307, httpVersion: nil, headerFields: nil))
        var called = false
        APICommandRedirectPolicy().urlSession(.shared, task: URLSession.shared.dataTask(with: request),
                                             willPerformHTTPRedirection: response, newRequest: request) { redirected in
            called = true; XCTAssertNil(redirected)
        }
        XCTAssertTrue(called)
    }
}

private struct MembershipNetworkAck: Decodable, Sendable { let ok: Bool }

private final class MembershipURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    private static var handler: ((URLRequest) throws -> (Int, Data))?
    private static var count = 0
    static var calls: Int { lock.lock(); defer { lock.unlock() }; return count }
    static func configure(_ handler: @escaping (URLRequest) throws -> (Int, Data)) {
        lock.lock(); defer { lock.unlock() }; self.handler = handler; count = 0
    }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.lock.lock(); let handler = Self.handler; Self.count += 1; Self.lock.unlock()
        do {
            let (status, body) = try XCTUnwrap(handler)(request)
            let response = try XCTUnwrap(HTTPURLResponse(url: XCTUnwrap(request.url), statusCode: status,
                                                        httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"]))
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: body)
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() {}
}

extension AdminMembershipCommandNetworkTests {
    func testPeriodicCommandUsesActualClientWithExactHeadersAndNoBody() async throws {
        let command = AdminPeriodicCommand(id: UUID().uuidString.lowercased(), actor: .init(organizationId: "org", userId: "actor", membershipId: "member"), sessionId: "session", action: "CREATE", headers: ["X-Review-Membership-Id": "subject", "X-Review-Reviewer-Membership-Id": "reviewer", "X-Review-Due-At": "2099-01-01T00:00:00Z"])
        MembershipURLProtocol.configure { request in
            XCTAssertEqual(request.url?.path, "/api/v1/admin/access-review/workflow/create")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Idempotency-Key"), command.id)
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Review-Reviewer-Membership-Id"), "reviewer")
            XCTAssertNil(request.value(forHTTPHeaderField: "Content-Type")); XCTAssertNil(request.httpBody)
            return (200, Data("{\"ok\":true}".utf8))
        }
        let api = client(tokens: InMemoryAuthTokenStore(tokens: tokens()), org: InMemoryOrganizationSelectionStore(selectedOrganizationId: "org"))
        let result: MembershipNetworkAck = try await api.send(command.endpoint(context: .init(organizationId: "org", userId: "actor", sessionId: "session")))
        XCTAssertTrue(result.ok); XCTAssertEqual(MembershipURLProtocol.calls, 1)
    }
}
