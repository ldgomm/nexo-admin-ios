import Foundation
import XCTest

@testable import Nexo_Admin

private final class DetailTestHTTP: APIClient, APIReadContextProviding, @unchecked Sendable {
    let scope = APICommandContext(organizationId: "org", userId: "operator", sessionId: "session")
    var changedSession = false
    var changeAfterRead = false
    var response = Data()
    var error: Error?
    var endpoints = [APIEndpoint]()
    var bodies = [Data]()

    func currentReadContext() throws -> APICommandContext {
        changedSession ? .init(organizationId: "other", userId: "operator", sessionId: "new") : scope
    }

    func send<R: Decodable & Sendable>(_ endpoint: APIEndpoint) async throws -> R {
        endpoints.append(endpoint)
        if let error { throw error }
        if changeAfterRead { changedSession = true }
        return try JSONDecoder().decode(R.self, from: response)
    }

    func send<B: Encodable & Sendable, R: Decodable & Sendable>(_ endpoint: APIEndpoint, body: B) async throws -> R
    {
        bodies.append(try JSONEncoder().encode(body))
        return try await send(endpoint)
    }
}

@MainActor final class AdminCustomerDetailsTests: XCTestCase {
    private let token = String(repeating: "b", count: 64)
    private var fields: [String: Any] {
        [
            "displayName": "Customer", "email": "before@example.test", "phone": NSNull(),
            "billingLines": ["Original line"], "notes": NSNull(),
        ]
    }

    private func review(_ overrides: [String: Any] = [:]) throws -> Data {
        let data: [String: Any] = [
            "customer": "a+b", "version": 7, "fields": fields,
            "restriction": NSNull(), "reviewToken": token,
        ]
        return try JSONSerialization.data(withJSONObject: data.merging(overrides) { _, value in value })
    }

    private func receipt(_ key: UUID, _ overrides: [String: Any] = [:]) throws -> Data {
        let data: [String: Any] = [
            "customer": "a+b", "version": 8, "reviewToken": token, "reason": "DATA_CORRECTION",
            "changedFields": ["notes"], "commandKey": key.uuidString, "receiptId": UUID().uuidString,
        ]
        return try JSONSerialization.data(withJSONObject: data.merging(overrides) { _, value in value })
    }

    func testCustomerDetailsReadRequiresCompleteScopedOrFullyRedactedFields() async throws {
        let http = DetailTestHTTP()
        let client = AdminCustomerDirectoryClient(apiClient: http)
        http.response = try review()
        let opened = try await client.detailReview(for: "a+b", origin: http.scope)
        XCTAssertEqual(opened.fields?.displayName, "Customer")
        XCTAssertEqual(http.endpoints.last?.readContext, http.scope)
        var missingPhone = fields
        missingPhone.removeValue(forKey: "phone")
        for overrides: [String: Any] in [
            ["customer": "other"], ["reviewToken": "bad"], ["version": -1],
            ["fields": missingPhone], ["restriction": "SHARED_PARTY", "reviewToken": NSNull()],
        ] {
            http.response = try review(overrides)
            do {
                _ = try await client.detailReview(for: "a+b", origin: http.scope)
                XCTFail("Accepted inconsistent fields")
            } catch {}
        }
        http.response = try review(["restriction": "SHARED_PARTY", "fields": NSNull(), "reviewToken": NSNull()])
        let protected = try await client.detailReview(for: "a+b", origin: http.scope)
        XCTAssertNil(protected.fields)
        XCTAssertEqual(protected.restriction, .shared)
        http.response = try review()
        http.changeAfterRead = true
        do {
            _ = try await client.detailReview(for: "a+b", origin: http.scope)
            XCTFail()
        } catch { XCTAssertTrue(error is APICommandError) }
    }

    func testCustomerDetailsDraftDistinguishesClearingOmittingAndValidatingEditedFields() throws {
        let legacy = try JSONDecoder().decode(
            AdminCustomerDetailReview.self,
            from: review([
                "fields": fields.merging(["displayName": String(repeating: "x", count: 300)]) { _, v in v }
            ]))
        let before = try XCTUnwrap(legacy.fields)
        var draft = CustomerDetailDraft(before)
        XCTAssertThrowsError(try draft.edits(from: before))
        draft.email = " "
        draft.billingLines = "  Plaza del Sol \n  Local Ñ "
        XCTAssertEqual(
            try draft.edits(from: before), ["email": .clear, "billingLines": .lines(["Plaza del Sol", "Local Ñ"])])
        draft.phone = "letters"
        XCTAssertThrowsError(try draft.edits(from: before))
        draft.phone = "+593 (2) 555-1212"
        draft.email = "two addresses"
        XCTAssertThrowsError(try draft.edits(from: before))
        draft.email = " BEFORE@EXAMPLE.TEST "
        XCTAssertNil(try draft.edits(from: before)["email"])
        XCTAssertNil(try draft.edits(from: before)["displayName"])
        draft.billingLines = "Line one\n\nLine three"
        XCTAssertThrowsError(try draft.edits(from: before))
    }

    func testCustomerDetailsRequiresExplicitConfirmationAndValidatesTheWholeReceipt() async throws {
        let http = DetailTestHTTP()
        let client = AdminCustomerDirectoryClient(apiClient: http)
        let model = AdminCustomerDetailsModel()
        http.response = try review()
        await model.load("a+b", allowed: true, client: client, origin: http.scope)
        model.draft.notes = "Updated"
        model.prepare(nil, allowed: true, origin: http.scope)
        XCTAssertNil(model.pending)
        model.prepare(.correction, allowed: true, origin: http.scope)
        let selected = try XCTUnwrap(model.review)
        let command = try XCTUnwrap(model.pending)
        let key = UUID()
        XCTAssertEqual(command.changes, ["notes": .text("Updated")])
        await model.save(confirmed: false, allowed: true, client: client, origin: http.scope)
        XCTAssertTrue(http.bodies.isEmpty)
        for overrides: [String: Any] in [
            ["customer": "other"], ["version": 9], ["commandKey": UUID().uuidString],
            ["reviewToken": String(repeating: "c", count: 64)], ["reason": "CUSTOMER_REQUEST"],
            ["changedFields": ["email"]], ["changedFields": ["notes", "notes"]],
        ] {
            http.response = try receipt(key, overrides)
            do {
                _ = try await client.saveDetails(command, review: selected, key: key, origin: http.scope)
                XCTFail()
            } catch { XCTAssertTrue(error is AppError) }
        }
        http.response = try receipt(key)
        let saved = try await client.saveDetails(command, review: selected, key: key, origin: http.scope)
        XCTAssertEqual(saved.commandKey, key)
        XCTAssertEqual(http.endpoints.last?.customerMatchContext, http.scope)
    }

    func testCustomerDetailsRetryUsesTheFrozenChangesReasonAndKeyAndClearsTheDraft() async throws {
        let http = DetailTestHTTP()
        let client = AdminCustomerDirectoryClient(apiClient: http)
        let model = AdminCustomerDetailsModel()
        http.response = try review()
        await model.load("a+b", allowed: true, client: client, origin: http.scope)
        model.draft.notes = "Reviewed change"
        model.prepare(.correction, allowed: true, origin: http.scope)
        http.error = AppError.transport("Offline")
        await model.save(confirmed: true, allowed: true, client: client, origin: http.scope)
        XCTAssertTrue(model.uncertain)
        let key = try XCTUnwrap(http.endpoints.last?.idempotencyKey.flatMap(UUID.init(uuidString:)))
        model.editAgain()
        model.draft.notes = "Unreviewed change"
        model.prepare(.customer, allowed: true, origin: http.scope)
        http.error = nil
        http.response = try receipt(key)
        await model.save(confirmed: true, allowed: true, client: client, origin: http.scope)
        XCTAssertEqual(http.bodies.count, 2)
        let bodies = try http.bodies.map { try XCTUnwrap(JSONSerialization.jsonObject(with: $0) as? NSDictionary) }
        XCTAssertEqual(bodies.first, bodies.last)
        XCTAssertEqual(bodies.last?["changes"] as? [String: String], ["notes": "Reviewed change"])
        XCTAssertEqual(bodies.last?["reason"] as? String, "DATA_CORRECTION")
        XCTAssertEqual(bodies.last?["confirmation"] as? String, "UPDATE_CUSTOMER_DETAILS")
        XCTAssertEqual(http.endpoints.last?.idempotencyKey, key.uuidString.lowercased())
        XCTAssertEqual(model.receipt?.version, 8)
        XCTAssertNil(model.review)
        XCTAssertNil(model.pending)
        XCTAssertEqual(model.draft, CustomerDetailDraft())
    }

    func testCustomerDetailsDiscardsPrivateValuesOnConflictOrLossOfPermission() async throws {
        let http = DetailTestHTTP()
        let client = AdminCustomerDirectoryClient(apiClient: http)
        let model = AdminCustomerDetailsModel()
        http.response = try review()
        for allowed in [true, false] {
            await model.load("a+b", allowed: true, client: client, origin: http.scope)
            model.draft.notes = "Private"
            model.prepare(.correction, allowed: true, origin: http.scope)
            http.error = CustomerMatchRequestError.rejected(409)
            await model.save(confirmed: true, allowed: allowed, client: client, origin: http.scope)
            XCTAssertNil(model.review)
            XCTAssertNil(model.pending)
            XCTAssertFalse(model.uncertain)
            XCTAssertEqual(model.draft, CustomerDetailDraft())
            http.error = nil
        }
        XCTAssertEqual(http.bodies.count, 1)
        http.changedSession = true
        await model.load("a+b", allowed: true, client: client, origin: http.scope)
        XCTAssertNil(model.review)
        XCTAssertNotNil(model.message)
    }

    #if canImport(UIKit)
        func testCustomerDetailsRealTransportScopesReadsAndWritesAndRejectsUnscopedCommands() async throws {
            let host = UUID().uuidString.lowercased() + ".invalid"
            let config = URLSessionConfiguration.ephemeral
            config.protocolClasses = [RegistrationURLProtocol.self]
            let session = URLSession(configuration: config)
            defer {
                RegistrationURLProtocol.install(host, nil)
                session.invalidateAndCancel()
            }
            let tokens = SessionTokens(
                accessToken: "fixture", accessTokenExpiresAt: "2099-01-01T00:00:00Z", refreshToken: "r",
                refreshTokenExpiresAt: "2099-01-01T00:00:00Z", sessionId: "s", userId: "u",
                mustChangePassword: false)
            let env = AppEnvironment(
                baseURL: URL(string: "https://" + host)!, appName: "Nexo Admin", apiVersion: "v1",
                buildConfiguration: .debug)
            let network = DefaultAPIClient(
                environment: env, session: session, tokenStore: InMemoryAuthTokenStore(tokens: tokens),
                organizationSelectionStore: InMemoryOrganizationSelectionStore(selectedOrganizationId: "org"),
                tokenRefreshCoordinator: TokenRefreshCoordinator())
            let client = AdminCustomerDirectoryClient(apiClient: network)
            let scope = try network.currentReadContext()
            let key = UUID()
            let initial = try review()
            let saved = try receipt(key)
            RegistrationURLProtocol.install(host) { request in
                let url = try XCTUnwrap(request.url)
                XCTAssertEqual(url.path, AdminCustomerDirectoryClient.detailsPath)
                XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer fixture")
                XCTAssertEqual(request.value(forHTTPHeaderField: "X-Organization-Id"), "org")
                XCTAssertEqual(request.cachePolicy, .reloadIgnoringLocalCacheData)
                if request.httpMethod == "GET" {
                    XCTAssertTrue(url.absoluteString.contains("customer=a%2Bb"))
                    XCTAssertNil(request.value(forHTTPHeaderField: "Idempotency-Key"))
                    return (200, initial)
                }
                XCTAssertEqual(request.httpMethod, "POST")
                XCTAssertNil(url.query)
                XCTAssertEqual(request.value(forHTTPHeaderField: "Idempotency-Key"), key.uuidString.lowercased())
                return (200, saved)
            }
            let selected = try await client.detailReview(for: "a+b", origin: scope)
            let command = CustomerDetailCommand(
                customer: "a+b", reviewToken: token, reason: .correction, changes: ["notes": .text("Updated")])
            _ = try await client.saveDetails(command, review: selected, key: key, origin: scope)
            RegistrationURLProtocol.install(host) { _ in (409, Data("{}".utf8)) }
            do {
                _ = try await client.saveDetails(command, review: selected, key: key, origin: scope)
                XCTFail()
            } catch CustomerMatchRequestError.rejected(let code) { XCTAssertEqual(code, 409) }
            let unscoped = APIEndpoint(
                path: AdminCustomerDirectoryClient.detailsPath, method: .post, requiresOrganization: true,
                idempotencyKey: key.uuidString)
            do {
                let _: AdminCustomerDetailReceipt = try await network.send(unscoped, body: command)
                XCTFail()
            } catch { XCTAssertEqual(error as? APICommandError, .invalidRequest) }
        }
    #endif
}
