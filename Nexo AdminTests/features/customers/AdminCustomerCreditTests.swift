import Foundation
import XCTest

@testable import Nexo_Admin

private final class CreditHTTP: APIClient, APIReadContextProviding, @unchecked Sendable {
    let scope = APICommandContext(organizationId: "org", userId: "user", sessionId: "s")
    var switched = false
    var switchAfter = false
    var data = Data()
    var calls = [APIEndpoint]()
    func currentReadContext() throws -> APICommandContext {
        switched ? .init(organizationId: "another", userId: "user", sessionId: "s") : scope
    }
    func send<R: Decodable & Sendable>(_ endpoint: APIEndpoint) async throws -> R {
        calls.append(endpoint)
        if switchAfter { switched = true }
        return try JSONDecoder().decode(R.self, from: data)
    }
    func send<B: Encodable & Sendable, R: Decodable & Sendable>(_ endpoint: APIEndpoint, body: B) async throws -> R
    {
        XCTFail("Credit previews are read-only")
        throw APICommandError.invalidRequest
    }
}

@MainActor final class AdminCustomerCreditTests: XCTestCase {
    private let pos = CustomerCreditPosition(
        currency: "USD", openCount: 2, overdueCount: 1, outstanding: "10.000001", overdue: "3")
    private func body(_ rows: [[String: Any]] = []) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "customer": "a+b", "asOf": "2026-12-02T12:18:13.14789Z", "baseCurrency": "USD", "positions": rows,
        ])
    }

    func testCreditPreviewUsesExactAmountsForEqualityExcessAndCapacity() async throws {
        XCTAssertEqual(CustomerCreditComparison(limit: "10,000001", position: pos), .atLimit)
        XCTAssertEqual(CustomerCreditComparison(limit: "9.999999", position: pos), .excess("0.000002"))
        XCTAssertEqual(CustomerCreditComparison(limit: "12", position: pos), .available("1.999999"))
        XCTAssertEqual(CustomerCreditComparison(limit: "0", position: pos), .excess("10.000001"))
        let wide = String(repeating: "9", count: 40)
        let item = CustomerCreditPosition(
            currency: "USD", openCount: 100, overdueCount: 0, outstanding: wide + ".999999", overdue: "0")
        XCTAssertEqual(
            CustomerCreditComparison(limit: "1" + String(repeating: "0", count: 40), position: item),
            .available("0.000001"))
        for invalid in ["1e4", "-1", "1.0000009", "1,000.25", "", String(repeating: "9", count: 53)] {
            XCTAssertNil(CustomerCreditComparison(limit: invalid, position: pos))
        }
    }

    func testCreditPreviewSeparatesCurrenciesAndRejectsInconsistentExposure() async throws {
        let row: [String: Any] = [
            "currency": "EUR", "openCount": 2, "overdueCount": 1, "outstanding": "12", "overdue": "3",
        ]
        func decode(_ entries: [[String: Any]]) throws -> CustomerCreditReview {
            try JSONDecoder().decode(CustomerCreditReview.self, from: body(entries))
        }
        let result = try decode([row])
        XCTAssertTrue(result.valid(for: "a+b"))
        XCTAssertEqual(result.currencies, ["USD", "EUR"])
        XCTAssertEqual(result.position("USD"), .zero("USD"))
        XCTAssertNil(result.position("GBP"))
        XCTAssertFalse(try decode([row, row]).valid(for: "a+b"))
        for update: [String: Any] in [
            ["currency": "eur"], ["openCount": 0], ["outstanding": "0"], ["outstanding": "1e3"],
            ["overdue": "20"], ["overdueCount": 2], ["overdueCount": -1], ["overdueCount": 0],
        ] {
            XCTAssertFalse(try decode([row.merging(update) { _, v in v }]).valid(for: "a+b"))
        }
    }

    func testCreditPreviewChecksOrganisationSessionAndCustomerOnEveryRead() async throws {
        let http = CreditHTTP()
        let client = AdminCustomerDirectoryClient(apiClient: http)
        http.data = try body()
        let result = try await client.creditReview(for: "a+b", origin: http.scope)
        XCTAssertEqual(result.positions, [])
        let endpoint = try XCTUnwrap(http.calls.last)
        XCTAssertEqual(endpoint.method, .get)
        XCTAssertEqual(endpoint.readContext, http.scope)
        XCTAssertNil(endpoint.idempotencyKey)
        XCTAssertEqual(endpoint.queryItems, [.init(name: "customer", value: "a+b")])
        do {
            _ = try await client.creditReview(for: "other", origin: http.scope)
            XCTFail()
        } catch { XCTAssertTrue(error is AppError) }
        http.switchAfter = true
        do {
            _ = try await client.creditReview(for: "a+b", origin: http.scope)
            XCTFail()
        } catch { XCTAssertTrue(error is APICommandError) }
        let sent = http.calls.count
        do {
            _ = try await client.creditReview(for: "a+b", origin: http.scope)
            XCTFail()
        } catch {}
        XCTAssertEqual(http.calls.count, sent)
    }

    #if canImport(UIKit)
        func testCreditPreviewRealTransportSendsOnlyTheSelectedCustomerAndRejectsWrites() async throws {
            let host = UUID().uuidString.lowercased() + ".invalid"
            let cfg = URLSessionConfiguration.ephemeral
            cfg.protocolClasses = [RegistrationURLProtocol.self]
            let session = URLSession(configuration: cfg)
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
            let origin = try network.currentReadContext()
            let response = try body()
            RegistrationURLProtocol.install(host) { request in
                XCTAssertEqual(request.url?.path, AdminCustomerDirectoryClient.creditPath)
                XCTAssertEqual(request.httpMethod, "GET")
                XCTAssertEqual(request.url?.query, "customer=a%2Bb")
                XCTAssertEqual(request.value(forHTTPHeaderField: "X-Organization-Id"), "org")
                XCTAssertNil(request.value(forHTTPHeaderField: "Idempotency-Key"))
                XCTAssertEqual(request.cachePolicy, .reloadIgnoringLocalCacheData)
                return (200, response)
            }
            _ = try await client.creditReview(for: "a+b", origin: origin)
            var endpoint = APIEndpoint(
                path: AdminCustomerDirectoryClient.creditPath, method: .post, requiresOrganization: true,
                idempotencyKey: UUID().uuidString)
            endpoint.customerMatchContext = origin
            do {
                let _: CustomerCreditReview = try await network.send(endpoint, body: ["limit": "30"])
                XCTFail()
            } catch { XCTAssertEqual(error as? APICommandError, .invalidRequest) }
        }
    #endif
    private func orderPage(ids: [Int] = [2], cursor: Any = NSNull(), change: [String:Any] = [:]) throws -> Data {
        let records: [[String:Any]] = ids.map { n in
            let id = String(format: "00000000-0000-0000-0000-%012d", n)
            let row: [String:Any] = ["id":id, "orderId":"10000000-0000-0000-0000-000000000001", "outcome":"HOLD",
                "decidedAt":"2026-12-02T12:18:13.000001Z", "orderCurrency":"GBP",
                "limit":"12345678901234567890123456.123456789012", "exposure":"0.000000000001"]
            return row.merging(change) { _, replacement in replacement }
        }
        return try JSONSerialization.data(withJSONObject: ["customer":"a+b", "decisions":records, "nextCursor":cursor])
    }

    func testOrderCreditHistoryRetainsTwelveDecimalPlacesAndRejectsMalformedSnapshots() async throws {
        func valid(_ change: [String:Any]) throws -> Bool {
            try JSONDecoder().decode(CustomerOrderCreditPage.self, from: orderPage(change:change)).valid(for:"a+b",before:nil)
        }
        XCTAssertTrue(try valid([:]))
        for update: [String:Any] in [["limit":"0.0000000000001"],["limit":"01"],["exposure":"1.00"],["exposure":"-5"],
                                    ["limit":String(repeating:"1",count:27)],["orderCurrency":"gbp"],["decidedAt":"2026-12-02"]] {
            XCTAssertFalse(try valid(update))
        }
        XCTAssertThrowsError(try valid(["outcome":"APPROVE"]))
    }

    func testOrderCreditHistoryChecksTheLastVisibleDecisionAndTieOrdering() async throws {
        func valid(_ ids: [Int], _ cursor: Any = NSNull(), _ before: UUID? = nil) throws -> Bool {
            try JSONDecoder().decode(CustomerOrderCreditPage.self, from: orderPage(ids:ids,cursor:cursor)).valid(for:"a+b",before:before)
        }
        let last = "00000000-0000-0000-0000-000000000001"
        XCTAssertTrue(try valid(Array((1...20).reversed()),last))
        XCTAssertTrue(try valid([]))
        XCTAssertFalse(try valid([2,1],last))
        XCTAssertFalse(try valid([1,2]))
        XCTAssertFalse(try valid([2,2]))
        XCTAssertFalse(try valid([2,1],NSNull(),UUID(uuidString:last)))
        XCTAssertFalse(try valid(Array((1...21).reversed())))
    }

    func testOrderCreditHistoryBindsEveryPageToTheCustomerOrganisationAndSession() async throws {
        let http = CreditHTTP()
        http.data = try orderPage()
        let client = AdminCustomerDirectoryClient(apiClient:http)
        let cursor = UUID()
        let page = try await client.orderCreditHistory(for:"a+b",before:cursor,origin:http.scope)
        XCTAssertEqual(page.decisions.first?.exposure,"0.000000000001")
        let endpoint = try XCTUnwrap(http.calls.last)
        XCTAssertEqual(endpoint.queryItems,[.init(name:"customer",value:"a+b"),.init(name:"before",value:cursor.uuidString.lowercased())])
        XCTAssertEqual(endpoint.readContext,http.scope)
        do { _ = try await client.orderCreditHistory(for:"other",before:nil,origin:http.scope); XCTFail() }
        catch { XCTAssertTrue(error is AppError) }
        http.switchAfter = true
        do { _ = try await client.orderCreditHistory(for:"a+b",before:nil,origin:http.scope); XCTFail() }
        catch { XCTAssertTrue(error is APICommandError) }
        let sent = http.calls.count
        do { _ = try await client.orderCreditHistory(for:"a+b",before:nil,origin:http.scope); XCTFail() } catch {}
        XCTAssertEqual(sent,http.calls.count)
    }

    #if canImport(UIKit)
    func testOrderCreditHistoryRealTransportUsesPrivateReadsAndRejectsWrites() async throws {
        let host = UUID().uuidString.lowercased() + ".invalid"
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [RegistrationURLProtocol.self]
        let session = URLSession(configuration:config)
        defer { RegistrationURLProtocol.install(host,nil); session.invalidateAndCancel() }
        let tokens = SessionTokens(accessToken:"fixture",accessTokenExpiresAt:"2099-01-01T00:00:00Z",
                                  refreshToken:"r",refreshTokenExpiresAt:"2099-01-01T00:00:00Z",sessionId:"s",userId:"u",mustChangePassword:false)
        let client = DefaultAPIClient(environment: AppEnvironment(baseURL:URL(string:"https://"+host)!,appName:"Admin",apiVersion:"v1",buildConfiguration:.debug),
            session:session,tokenStore:InMemoryAuthTokenStore(tokens:tokens),organizationSelectionStore:InMemoryOrganizationSelectionStore(selectedOrganizationId:"org"),
            tokenRefreshCoordinator:TokenRefreshCoordinator())
        let origin = try client.currentReadContext()
        let data = try orderPage()
        let cursor = UUID()
        RegistrationURLProtocol.install(host) { request in
            XCTAssertEqual(request.httpMethod,"GET")
            XCTAssertEqual(request.url?.path,AdminCustomerDirectoryClient.orderCreditPath)
            XCTAssertEqual(request.url?.query,"customer=a%2Bb&before="+cursor.uuidString.lowercased())
            XCTAssertEqual(request.value(forHTTPHeaderField:"X-Organization-Id"),"org")
            XCTAssertNil(request.httpBody)
            XCTAssertNil(request.value(forHTTPHeaderField:"Idempotency-Key"))
            XCTAssertEqual(request.cachePolicy,.reloadIgnoringLocalCacheData)
            return (200,data)
        }
        _ = try await AdminCustomerDirectoryClient(apiClient:client).orderCreditHistory(for:"a+b",before:cursor,origin:origin)
        for method: HTTPMethod in [.get,.post] {
            var wrong = APIEndpoint(path:AdminCustomerDirectoryClient.orderCreditPath,method:method,
                                    queryItems:[.init(name:"customer",value:"a+b")],requiresOrganization:true)
            wrong.readContext = origin
            do { let _: CustomerOrderCreditPage = try await client.send(wrong,body:["outcome":"PASS"]); XCTFail() }
            catch { XCTAssertEqual(error as? APICommandError,.invalidRequest) }
        }
    }
    #endif
}
