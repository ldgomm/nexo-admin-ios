import Foundation
import XCTest
@testable import Nexo_Admin

private final class WarehouseAccessHTTP: APIClient, APIReadContextProviding, @unchecked Sendable {
    let origin = APICommandContext(organizationId: "org", userId: "u", sessionId: "s")
    var switched = false
    var afterRead: (@Sendable () async -> Void)?
    var failure: AppError?
    var sent: [APIEndpoint] = []
    var branch = "br+matriz"
    var warehouse = "wh+cocina"
    var report: [String: Any] {
        ["branchId": branch, "warehouseId": warehouse, "warehouseCode": "COC", "warehouseName": "Cocina",
         "asOf": "2026-12-03T19:04:09.123456Z", "operations": rows]
    }
    var rows: [[String: Any]] = WarehouseOperation.allCases.map {
        ["operation": $0.rawValue, "operators": 0, "warehouseOperators": 0, "locationOperators": 0, "locations": 0]
    }
    var overrides: [String: Any] = [:]
    func currentReadContext() throws -> APICommandContext {
        switched ? .init(organizationId: "otra", userId: "u", sessionId: "otra") : origin
    }
    func send<R: Decodable & Sendable>(_ endpoint: APIEndpoint) async throws -> R {
        sent.append(endpoint)
        if let failure { throw failure }
        let data = try JSONSerialization.data(withJSONObject: report.merging(overrides) { _, new in new })
        await afterRead?()
        return try JSONDecoder().decode(R.self, from: data)
    }
    func send<B: Encodable & Sendable, R: Decodable & Sendable>(_ endpoint: APIEndpoint, body: B) async throws -> R {
        XCTFail("La cobertura debe consultarse sin cuerpo")
        throw APICommandError.invalidRequest
    }
}

@MainActor final class AdminWarehouseAccessTests: XCTestCase {
    private let selection = WarehouseDefaultSelection(branchId: "br+matriz", warehouseId: "wh+cocina")

    func testWarehouseAccessReturnsEightOrderedOperationsAndCountsOverlapOnce() async throws {
        let http = WarehouseAccessHTTP()
        let client = AdminWarehouseAccessClient(apiClient: http)
        let empty = try await client.coverage(for: selection, origin: http.origin)
        XCTAssertEqual(empty.operations.map(\.operation), WarehouseOperation.allCases)
        XCTAssertTrue(empty.operations.allSatisfy { $0.operators == 0 })
        http.rows[2] = ["operation":"PICK", "operators":2, "warehouseOperators":1, "locationOperators":2, "locations":3]
        let report = try await client.coverage(for: selection, origin: http.origin)
        let pick = report.operations[2]
        XCTAssertEqual([pick.operators, pick.warehouseOperators, pick.locationOperators, pick.locations], [2,1,2,3])
        XCTAssertNotNil(report.evaluatedAt)
        let endpoint = try XCTUnwrap(http.sent.last)
        XCTAssertEqual(endpoint.readContext, http.origin)
        XCTAssertTrue(AdminWarehouseAccessClient.accepts(endpoint, hasBody: false))
        XCTAssertEqual(endpoint.queryItems.map(\.value), [selection.branchId, selection.warehouseId])
    }

    func testWarehouseAccessRejectsInconsistentScopeDatesOperationsAndCounts() async throws {
        let http = WarehouseAccessHTTP()
        let client = AdminWarehouseAccessClient(apiClient: http)
        let sample = http.rows
        var invalid: [[String: Any]] = [
            ["branchId":"otra"], ["warehouseId":"otra"], ["warehouseName":""], ["warehouseCode":"invalid code"],
            ["asOf":"ayer"], ["asOf":"2026-12-03T00:00:00.1234567Z"], ["asOf":"2026-12-03T00:00:00-05:00"],
            ["operations": Array(sample.dropLast())], ["operations": [sample[0]] + sample.dropLast()],
            ["operations": Array(sample.reversed())]
        ]
        for (key, value): (String, Any) in [("operation","UNDEFINED"), ("operators",-1), ("operators",1),
                                          ("warehouseOperators",1), ("locationOperators",1), ("locations",1)] {
            var rows = sample
            rows[0][key] = value
            invalid.append(["operations": rows])
        }
        for fields in invalid {
            http.overrides = fields
            do { _ = try await client.coverage(for: selection, origin: http.origin); XCTFail("Se aceptó una respuesta inválida") }
            catch { }
        }
    }

    func testWarehouseAccessPinsTheSessionBeforeAndAfterTheRead() async throws {
        let http = WarehouseAccessHTTP()
        let client = AdminWarehouseAccessClient(apiClient: http)
        http.afterRead = { [weak http] in http?.switched = true }
        for _ in 0..<2 {
            do { _ = try await client.coverage(for: selection, origin: http.origin); XCTFail("Se aceptó el cambio de sesión") }
            catch { XCTAssertEqual(error as? APICommandError, .contextChanged) }
        }
        XCTAssertEqual(http.sent.count, 1)
        do {
            _ = try await client.coverage(for: .init(branchId: " ", warehouseId: "x"), origin: http.origin)
            XCTFail("Se aceptó una sucursal inválida")
        } catch { XCTAssertEqual(error as? APICommandError, .invalidRequest) }
        XCTAssertEqual(http.sent.count, 1)
    }

    func testWarehouseAccessClearsPreviousCoverageOnDenialAndDiscardsLateReads() async throws {
        let http = WarehouseAccessHTTP()
        let client = AdminWarehouseAccessClient(apiClient: http)
        let model = AdminWarehouseAccessModel()
        await model.load(selection, client: client, origin: http.origin)
        guard case .ready = model.state else { return XCTFail("Falta la lectura inicial") }
        http.failure = .forbidden
        await model.load(selection, client: client, origin: http.origin)
        guard case .failed(let message) = model.state else { return XCTFail("Quedó visible una cobertura anterior") }
        XCTAssertTrue(message.contains("acceso"))
        http.failure = nil
        http.afterRead = { await model.clear() }
        await model.load(selection, client: client, origin: http.origin)
        guard case .loading = model.state else { return XCTFail("Una respuesta anterior restauró la cobertura") }
    }

    func testWarehouseAccessAllowsOnlyTheScopedBodylessRead() async throws {
        let http = WarehouseAccessHTTP()
        _ = try await AdminWarehouseAccessClient(apiClient: http).coverage(for: selection, origin: http.origin)
        let good = try XCTUnwrap(http.sent.first)
        XCTAssertFalse(AdminWarehouseAccessClient.accepts(good, hasBody: true))
        for mutate: (inout APIEndpoint) -> Void in [
            { $0.readContext = nil }, { $0.idempotencyKey = "x" }, { $0.requiresAuth = false },
            { $0.requiresOrganization = false }, { $0.branchId = "x" }, { $0.headers = ["X-Branch-Id":"x"] },
            { $0.warehouseCommandContext = http.origin }, { $0.queryItems.append($0.queryItems[0]) },
            { $0.queryItems.removeLast() }, { $0.queryItems[0].value = " " }
        ] {
            var endpoint = good
            mutate(&endpoint)
            XCTAssertFalse(AdminWarehouseAccessClient.accepts(endpoint, hasBody: false))
        }
    }

    #if canImport(UIKit)
    func testWarehouseAccessUsesAuthenticatedUncachedGETAndEncodesLiteralPlusSigns() async throws {
        let host = UUID().uuidString.lowercased() + ".invalid"
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [RegistrationURLProtocol.self]
        let session = URLSession(configuration: config)
        defer { RegistrationURLProtocol.install(host, nil); session.invalidateAndCancel() }
        let tokens = SessionTokens(accessToken:"fixture", accessTokenExpiresAt:"2099-01-01T00:00:00Z", refreshToken:"r",
            refreshTokenExpiresAt:"2099-01-01T00:00:00Z", sessionId:"s", userId:"u", mustChangePassword:false)
        let net = DefaultAPIClient(environment: .init(baseURL: try XCTUnwrap(URL(string:"https://" + host)),
            appName:"Admin", apiVersion:"v1", buildConfiguration:.debug), session: session,
            tokenStore: InMemoryAuthTokenStore(tokens: tokens), organizationSelectionStore: InMemoryOrganizationSelectionStore(selectedOrganizationId:"org"),
            tokenRefreshCoordinator: TokenRefreshCoordinator())
        let data = try JSONSerialization.data(withJSONObject: WarehouseAccessHTTP().report)
        RegistrationURLProtocol.install(host) { request in
            XCTAssertEqual(request.url?.path, AdminWarehouseAccessClient.path)
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertNil(request.httpBody)
            XCTAssertEqual(request.value(forHTTPHeaderField:"Authorization"), "Bearer fixture")
            XCTAssertEqual(request.value(forHTTPHeaderField:"X-Organization-Id"), "org")
            XCTAssertNil(request.value(forHTTPHeaderField:"X-Branch-Id"))
            XCTAssertNil(request.value(forHTTPHeaderField:"Idempotency-Key"))
            XCTAssertEqual(request.cachePolicy, .reloadIgnoringLocalCacheData)
            XCTAssertTrue(request.url?.absoluteString.contains("branchId=br%2Bmatriz&warehouseId=wh%2Bcocina") == true)
            return (200, data)
        }
        let report = try await AdminWarehouseAccessClient(apiClient: net).coverage(for: selection, origin: net.currentReadContext())
        XCTAssertEqual(report.operations.count, 8)
    }
    #endif
}
