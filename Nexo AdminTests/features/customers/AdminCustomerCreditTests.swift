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
    private func policyReview(_ values: [String:Any] = [:]) throws -> Data {
        let fields: [String:Any] = ["customer":"a+b","currency":"USD","version":0,"limit":NSNull(),
                                    "editable":true,"reviewToken":String(repeating:"a",count:64)]
        return try JSONSerialization.data(withJSONObject:fields.merging(values) { _,v in v })
    }

    func testOrderLimitReviewChecksCurrencyVersionProtectionAndExactPrecision() throws {
        func valid(_ values: [String:Any]) throws -> Bool {
            try JSONDecoder().decode(CustomerOrderLimitReview.self,from:policyReview(values)).valid(for:"a+b",currency:"USD")
        }
        let wide = String(repeating:"9",count:26)
        XCTAssertEqual(CustomerOrderLimitReview.canonicalAmount(" "+wide+",000001 "), wide+".000001")
        XCTAssertNil(CustomerOrderLimitReview.canonicalAmount(wide+"1"))
        XCTAssertNil(CustomerOrderLimitReview.canonicalAmount("0.0000001"))
        XCTAssertTrue(try valid([:]))
        XCTAssertTrue(try valid(["version":2,"limit":"0"]))
        XCTAssertTrue(try valid(["editable":false,"reviewToken":NSNull()]))
        for value: [String:Any] in [["currency":"GBP"],["version":-1],["version":0,"limit":"0"],
                                   ["editable":false],["reviewToken":NSNull()],["version":1,"limit":"01"]] {
            XCTAssertFalse(try valid(value))
        }
        var incomplete = try XCTUnwrap(JSONSerialization.jsonObject(with:policyReview()) as? [String:Any])
        incomplete.removeValue(forKey:"limit")
        XCTAssertThrowsError(try JSONDecoder().decode(CustomerOrderLimitReview.self,from:JSONSerialization.data(withJSONObject:incomplete)))
    }

    func testOrderLimitReviewBindsTheCustomerCurrencyAndSessionToItsRead() async throws {
        let http = CreditHTTP()
        let client = AdminCustomerDirectoryClient(apiClient:http)
        http.data = try policyReview()
        _ = try await client.orderCreditLimit(for:"a+b",currency:"USD",origin:http.scope)
        let ep = try XCTUnwrap(http.calls.last)
        XCTAssertEqual(ep.queryItems,[.init(name:"customer",value:"a+b"),.init(name:"currency",value:"USD")])
        XCTAssertEqual(ep.readContext,http.scope)
        do { _ = try await client.orderCreditLimit(for:"a+b",currency:"GBP",origin:http.scope); XCTFail() }
        catch { XCTAssertTrue(error is AppError) }
        http.switchAfter=true
        do { _ = try await client.orderCreditLimit(for:"a+b",currency:"USD",origin:http.scope); XCTFail() }
        catch { XCTAssertTrue(error is APICommandError) }
    }

    func testOrderLimitWithdrawalSendsExplicitNullAndProtectedReviewsCannotSubmit() async throws {
        let http = CreditHTTP()
        let client = AdminCustomerDirectoryClient(apiClient:http)
        let model = AdminOrderCreditLimitModel()
        http.data=try policyReview(["limit":"0","version":1])
        await model.load("a+b",currency:"USD",client:client,origin:http.scope)
        model.prepare(amount:"0",withdraw:false,reason:.customerRequest,origin:http.scope)
        XCTAssertNil(model.pending)
        model.prepare(amount:"",withdraw:true,reason:.accountReview,origin:http.scope)
        let pending = try XCTUnwrap(model.pending)
        let cmd=CustomerOrderLimitCommand(customer:"a+b",currency:"USD",reviewToken:try XCTUnwrap(pending.review.reviewToken),
                                         expectedVersion:pending.review.version,limit:pending.amount,reason:pending.reason)
        let data=try XCTUnwrap(JSONSerialization.jsonObject(with:JSONEncoder().encode(cmd)) as? [String:Any])
        XCTAssertTrue(data["limit"] is NSNull)
        XCTAssertEqual(data["confirmation"] as? String,"CHANGE_ORDER_CREDIT_LIMIT")
        model.cancel()
        http.data=try policyReview(["editable":false,"reviewToken":NSNull()])
        await model.load("a+b",currency:"USD",client:client,origin:http.scope)
        model.prepare(amount:"10",withdraw:false,reason:.customerRequest,origin:http.scope)
        XCTAssertNil(model.pending)
    }

    #if canImport(UIKit)
    private func policyConnection() throws -> (String,URLSession,DefaultAPIClient) {
        let host=UUID().uuidString.lowercased()+".invalid"
        let config=URLSessionConfiguration.ephemeral
        config.protocolClasses=[RegistrationURLProtocol.self]
        let session=URLSession(configuration:config)
        let tokens=SessionTokens(accessToken:"fixture",accessTokenExpiresAt:"2099-01-01T00:00:00Z",refreshToken:"r",
                                 refreshTokenExpiresAt:"2099-01-01T00:00:00Z",sessionId:"s",userId:"u",mustChangePassword:false)
        let net=DefaultAPIClient(environment:.init(baseURL:try XCTUnwrap(URL(string:"https://"+host)),appName:"Admin",apiVersion:"v1",
                    buildConfiguration:.debug),session:session,tokenStore:InMemoryAuthTokenStore(tokens:tokens),
                    organizationSelectionStore:InMemoryOrganizationSelectionStore(selectedOrganizationId:"org"),tokenRefreshCoordinator:TokenRefreshCoordinator())
        return (host,session,net)
    }

    func testOrderLimitTransportRetriesTheConfirmedIntentWithTheSameReceiptKey() async throws {
        let (host,session,net)=try policyConnection()
        defer { RegistrationURLProtocol.install(host,nil); session.invalidateAndCancel() }
        let client=AdminCustomerDirectoryClient(apiClient:net), model=AdminOrderCreditLimitModel()
        let origin=try net.currentReadContext(), initial=try policyReview()
        RegistrationURLProtocol.install(host) { req in
            XCTAssertEqual(req.httpMethod,"GET")
            XCTAssertEqual(req.url?.query,"customer=a%2Bb&currency=USD")
            XCTAssertEqual(req.cachePolicy,.reloadIgnoringLocalCacheData)
            return (200,initial)
        }
        await model.load("a+b",currency:"USD",client:client,origin:origin)
        model.prepare(amount:"0,000005",withdraw:false,reason:.accountReview,origin:origin)
        let intent=try XCTUnwrap(model.pending)
        let id=intent.key.uuidString.lowercased()
        RegistrationURLProtocol.install(host) { req in
            XCTAssertEqual(req.value(forHTTPHeaderField:"Idempotency-Key"),id)
            throw URLError(.networkConnectionLost)
        }
        await model.confirm(client:client,origin:origin)
        XCTAssertTrue(model.uncertain)
        model.cancel()
        XCTAssertEqual(model.pending?.key,intent.key)
        let fields:[String:Any]=["customer":"a+b","currency":"USD","version":1,"limit":"0.000005","requestId":id,
                                 "reason":"ACCOUNT_REVIEW","reviewToken":try XCTUnwrap(intent.review.reviewToken)]
        let receipt=try JSONSerialization.data(withJSONObject:fields)
        RegistrationURLProtocol.install(host) { req in
            XCTAssertEqual(req.httpMethod,"POST")
            XCTAssertEqual(req.url?.path,AdminCustomerDirectoryClient.orderLimitPath)
            XCTAssertNil(req.url?.query)
            XCTAssertEqual(req.value(forHTTPHeaderField:"X-Organization-Id"),"org")
            XCTAssertEqual(req.value(forHTTPHeaderField:"Idempotency-Key"),id)
            return (200,receipt)
        }
        await model.confirm(client:client,origin:origin)
        XCTAssertNil(model.pending)
        XCTAssertFalse(model.uncertain)
        XCTAssertEqual(model.receipt?.requestId,intent.key)
        XCTAssertEqual(model.receipt?.limit,"0.000005")
    }

    func testOrderLimitRejectsAnUnexpectedReceiptAndUnsignedWrite() async throws {
        let (host,session,net)=try policyConnection()
        defer { RegistrationURLProtocol.install(host,nil); session.invalidateAndCancel() }
        let client=AdminCustomerDirectoryClient(apiClient:net), origin=try net.currentReadContext(), key=UUID()
        let row=try JSONDecoder().decode(CustomerOrderLimitReview.self,from:policyReview())
        let corrupt=try JSONSerialization.data(withJSONObject:["customer":"a+b","currency":"GBP","version":1,"limit":"10",
              "requestId":key.uuidString,"reason":"ACCOUNT_REVIEW","reviewToken":try XCTUnwrap(row.reviewToken)])
        RegistrationURLProtocol.install(host) { _ in (200,corrupt) }
        do { _ = try await client.saveOrderLimit(row,limit:"10",reason:.accountReview,key:key,origin:origin); XCTFail() }
        catch { XCTAssertTrue(error is AppError) }
        var unsigned=APIEndpoint(path:AdminCustomerDirectoryClient.orderLimitPath,method:.post,requiresOrganization:true)
        unsigned.customerMatchContext=origin
        do { let _: CustomerOrderLimitReceipt = try await net.send(unsigned,body:["limit":"10"]); XCTFail() }
        catch { XCTAssertEqual(error as? APICommandError,.invalidRequest) }
    }
    #endif
    private func revisions(_ versions: [Int], cursor: Any = NSNull(), replacement: [String:Any] = [:]) throws -> Data {
        let rows: [[String:Any]] = versions.map { version in
            let fields: [String:Any] = ["id":String(format:"00000000-0000-0000-0000-%012d", version),
                "version":version, "limit": version == 2 ? NSNull() as Any : "0" as Any,
                "recordedAt":"2026-12-02T12:18:13.000001Z", "reason":"ACCOUNT_REVIEW"]
            return fields.merging(replacement) { _, new in new }
        }
        return try JSONSerialization.data(withJSONObject: ["customer":"a+b", "currency":"USD", "revisions":rows, "nextCursor":cursor])
    }

    func testLimitChangeHistoryDistinguishesWithdrawalFromZeroAndKeepsExactAmounts() throws {
        let data = try revisions([2,1])
        let page = try JSONDecoder().decode(CustomerOrderLimitHistory.self, from:data)
        XCTAssertTrue(page.valid(for:"a+b",currency:"USD",before:nil))
        XCTAssertNil(page.revisions[0].limit)
        XCTAssertEqual(page.revisions[1].limit,"0")
        XCTAssertNotNil(page.revisions[0].date)
        let maximum = "12345678901234567890123456.123456"
        let high = try JSONDecoder().decode(CustomerOrderLimitHistory.self, from:revisions([1],replacement:["limit":maximum]))
        XCTAssertTrue(high.valid(for:"a+b",currency:"USD",before:nil))
        XCTAssertEqual(high.revisions.first?.limit,maximum)
        for change: [String:Any] in [["limit":"1.0000001"],["limit":"01"],["limit":"-1"],["recordedAt":"2026-12-02"],["version":0]] {
            let broken = try JSONDecoder().decode(CustomerOrderLimitHistory.self, from:revisions([1],replacement:change))
            XCTAssertFalse(broken.valid(for:"a+b",currency:"USD",before:nil))
        }
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String:Any])
        var items = try XCTUnwrap(object["revisions"] as? [[String:Any]])
        var incompletePage = object
        incompletePage.removeValue(forKey: "nextCursor")
        XCTAssertThrowsError(try JSONDecoder().decode(CustomerOrderLimitHistory.self, from:JSONSerialization.data(withJSONObject:incompletePage)))
        items[0].removeValue(forKey: "limit")
        object["revisions"] = items
        XCTAssertThrowsError(try JSONDecoder().decode(CustomerOrderLimitHistory.self, from:JSONSerialization.data(withJSONObject:object)))
    }

    func testLimitChangeHistoryChecksRevisionOrderCursorCustomerAndCurrency() throws {
        func checked(_ versions: [Int], _ cursor: Any = NSNull(), ref: String = "a+b", currency: String = "USD", before: UUID? = nil) throws -> Bool {
            try JSONDecoder().decode(CustomerOrderLimitHistory.self, from: revisions(versions,cursor:cursor))
                .valid(for: ref,currency:currency,before:before)
        }
        let one = "00000000-0000-0000-0000-000000000001"
        XCTAssertTrue(try checked(Array((1...20).reversed()),one))
        XCTAssertTrue(try checked([]))
        XCTAssertFalse(try checked([2,2]))
        XCTAssertFalse(try checked([1,2]))
        XCTAssertFalse(try checked([1],one))
        XCTAssertFalse(try checked([1],before:UUID(uuidString:one)))
        XCTAssertFalse(try checked([1],ref:"another"))
        XCTAssertFalse(try checked([1],currency:"GBP"))
    }

    func testLimitChangeHistoryRechecksSessionAndSendsScopedCurrencyAndCursor() async throws {
        let http = CreditHTTP()
        http.data = try revisions([1])
        let client = AdminCustomerDirectoryClient(apiClient:http)
        let cursor = UUID()
        let page = try await client.orderLimitHistory(for:"a+b",currency:"USD",before:cursor,origin:http.scope)
        XCTAssertEqual(page.revisions.count,1)
        let endpoint = try XCTUnwrap(http.calls.last)
        XCTAssertEqual(endpoint.path,AdminCustomerDirectoryClient.limitHistoryPath)
        XCTAssertEqual(endpoint.queryItems,[.init(name:"customer",value:"a+b"),.init(name:"currency",value:"USD"),
                                           .init(name:"before",value:cursor.uuidString.lowercased())])
        XCTAssertEqual(endpoint.readContext,http.scope)
        http.switchAfter = true
        do { _ = try await client.orderLimitHistory(for:"a+b",currency:"USD",before:nil,origin:http.scope); XCTFail() }
        catch { XCTAssertTrue(error is APICommandError) }
        let sent = http.calls.count
        do { _ = try await client.orderLimitHistory(for:"a+b",currency:"USD",before:nil,origin:http.scope); XCTFail() } catch {}
        XCTAssertEqual(http.calls.count,sent)
    }

    func testDecisionHistoryReadsLinkedActiveWithdrawnAndLegacyPolicies() throws {
        let id = UUID()
        func decision(_ fields: [String:Any]) throws -> CustomerOrderCreditDecision {
            let page = try JSONDecoder().decode(CustomerOrderCreditPage.self,from:orderPage(change:fields))
            return try XCTUnwrap(page.decisions.first)
        }
        let active: [String:Any] = ["id":id.uuidString,"version":1,"withdrawn":false]
        let withdrawn: [String:Any] = ["id":id.uuidString,"version":2,"withdrawn":true]
        let zero = try decision(["limit":"0","limitRevision":active])
        XCTAssertTrue(zero.valid)
        XCTAssertEqual(zero.limitRevision?.id,id)
        XCTAssertEqual(zero.limitRevision?.withdrawn,false)
        let fallback = try decision(["limit":"750.000000000001","limitRevision":withdrawn])
        XCTAssertTrue(fallback.valid)
        XCTAssertEqual(fallback.limitRevision?.withdrawn,true)
        let legacy = try decision([:])
        XCTAssertTrue(legacy.valid)
        XCTAssertNil(legacy.limitRevision)
        XCTAssertFalse(try decision(["limitRevision":["id":id.uuidString,"version":0,"withdrawn":true]]).valid)
    }

    #if canImport(UIKit)
    func testLimitChangeHistoryRealTransportUsesPrivateReadsAndEncodesCurrencyAndCursor() async throws {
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
        let data = try revisions([1])
        let cursor = UUID()
        RegistrationURLProtocol.install(host) { request in
            XCTAssertEqual(request.httpMethod,"GET")
            XCTAssertEqual(request.url?.path,AdminCustomerDirectoryClient.limitHistoryPath)
            XCTAssertEqual(request.url?.query,"customer=a%2Bb&currency=USD&before="+cursor.uuidString.lowercased())
            XCTAssertEqual(request.value(forHTTPHeaderField:"X-Organization-Id"),"org")
            XCTAssertNil(request.httpBody)
            XCTAssertNil(request.value(forHTTPHeaderField:"Idempotency-Key"))
            XCTAssertEqual(request.cachePolicy,.reloadIgnoringLocalCacheData)
            return (200,data)
        }
        _ = try await AdminCustomerDirectoryClient(apiClient:client).orderLimitHistory(for:"a+b",currency:"USD",before:cursor,origin:origin)
        for method: HTTPMethod in [.get,.post] {
            var wrong = APIEndpoint(path:AdminCustomerDirectoryClient.limitHistoryPath,method:method,
                                    queryItems:[.init(name:"customer",value:"a+b"),.init(name:"currency",value:"USD")],requiresOrganization:true)
            wrong.readContext = origin
            do { let _: CustomerOrderLimitHistory = try await client.send(wrong,body:["outcome":"PASS"]); XCTFail() }
            catch { XCTAssertEqual(error as? APICommandError,.invalidRequest) }
        }
    }
    #endif

    private func termsData(_ values: [String:Any] = [:]) throws -> Data {
        let fields: [String:Any] = ["customer":"a+b", "version":0, "days":NSNull(),
                                    "editable":true, "reviewToken":String(repeating:"b",count:64)]
        return try JSONSerialization.data(withJSONObject: fields.merging(values) { _, new in new })
    }

    func testOrderTermsDistinguishOmittedNullAndZeroAndBoundDeferredDays() throws {
        func review(_ values: [String:Any]) throws -> CustomerOrderTermsReview {
            try JSONDecoder().decode(CustomerOrderTermsReview.self,from:termsData(values))
        }
        XCTAssertTrue(try review([:]).valid(for:"a+b"))
        XCTAssertTrue(try review(["version":1,"days":0]).valid(for:"a+b"))
        XCTAssertTrue(try review(["version":2,"days":3650]).valid(for:"a+b"))
        for invalid: [String:Any] in [["days":0],["version":1,"days":3651],["version":1,"days":-1],
                                      ["reviewToken":NSNull()],["editable":false],["customer":"other"]] {
            XCTAssertFalse(try review(invalid).valid(for:"a+b"))
        }
        var missing = try XCTUnwrap(JSONSerialization.jsonObject(with:termsData()) as? [String:Any])
        missing.removeValue(forKey:"days")
        XCTAssertThrowsError(try JSONDecoder().decode(CustomerOrderTermsReview.self,from:JSONSerialization.data(withJSONObject:missing)))
        XCTAssertEqual(CustomerTermsChoice.deferredDays(" 3650 "),3650)
        XCTAssertEqual(CustomerTermsChoice.deferredDays("1"),1)
        for bad in ["", "0", "3651", "-1", "1.5", "+3", "３"] { XCTAssertNil(CustomerTermsChoice.deferredDays(bad)) }
    }

    func testOrderTermsReviewAndFormRequireSameSessionEligibleCustomerAndChangedTerms() async throws {
        let http = CreditHTTP(), model = AdminCustomerOrderTermsModel()
        let client = AdminCustomerDirectoryClient(apiClient:http)
        http.data = try termsData(["version":2,"days":15])
        await model.load("a+b",client:client,origin:http.scope)
        XCTAssertEqual(http.calls.last?.queryItems,[.init(name:"customer",value:"a+b")])
        XCTAssertEqual(http.calls.last?.readContext,http.scope)
        model.prepare(.deferred,input:"15",reason:.accountReview,origin:http.scope)
        XCTAssertNil(model.pending)
        model.prepare(.deferred,input:"12",reason:nil,origin:http.scope)
        XCTAssertNil(model.pending)
        model.prepare(.deferred,input:"30",reason:.customerRequest,origin:http.scope)
        XCTAssertEqual(model.pending?.days,30)
        model.edit()
        model.prepare(.immediate,input:"",reason:.accountReview,origin:http.scope)
        XCTAssertEqual(model.pending?.days,0)
        model.edit()
        http.data = try termsData(["editable":false,"reviewToken":NSNull()])
        await model.load("a+b",client:client,origin:http.scope)
        model.prepare(.immediate,input:"",reason:.accountReview,origin:http.scope)
        XCTAssertNil(model.pending)
        http.switchAfter = true
        do { _ = try await client.orderPaymentTerms(for:"a+b",origin:http.scope); XCTFail() }
        catch { XCTAssertTrue(error is APICommandError) }
        let count = http.calls.count
        do { _ = try await client.orderPaymentTerms(for:"a+b",origin:http.scope); XCTFail() } catch {}
        XCTAssertEqual(http.calls.count,count)
    }

    private final class TermsCommandHTTP: APIClient, APIReadContextProviding, @unchecked Sendable {
        let scope = APICommandContext(organizationId:"org",userId:"u",sessionId:"s")
        var review = Data()
        var patches = [[String:Any]]()
        var calls = [APIEndpoint]()
        var corrupt: [String:Any] = [:]
        var loseFirst = false
        func currentReadContext() throws -> APICommandContext { scope }
        func send<R: Decodable & Sendable>(_ endpoint: APIEndpoint) async throws -> R {
            try JSONDecoder().decode(R.self,from:review)
        }
        func send<B: Encodable & Sendable, R: Decodable & Sendable>(_ endpoint: APIEndpoint, body: B) async throws -> R {
            let fields = try XCTUnwrap(JSONSerialization.jsonObject(with:JSONEncoder().encode(body)) as? [String:Any])
            calls.append(endpoint)
            patches.append(fields)
            if loseFirst && calls.count == 1 { throw AppError.transport("Lost acknowledgement") }
            let receipt: [String:Any] = ["customer":try XCTUnwrap(fields["customer"]),
                "version":(try XCTUnwrap(fields["expectedVersion"] as? Int)) + 1, "days":try XCTUnwrap(fields["days"]),
                "requestId":try XCTUnwrap(endpoint.idempotencyKey), "reviewToken":try XCTUnwrap(fields["reviewToken"]),
                "reason":try XCTUnwrap(fields["reason"])]
            return try JSONDecoder().decode(R.self,from:JSONSerialization.data(withJSONObject:receipt.merging(corrupt){ _, v in v }))
        }
    }

    func testOrderTermsWithdrawalRetriesTheExactConfirmedBodyAndKeyAfterLostReceipt() async throws {
        let http = TermsCommandHTTP(), model = AdminCustomerOrderTermsModel()
        let client = AdminCustomerDirectoryClient(apiClient:http)
        http.review = try termsData(["version":3,"days":0])
        http.loseFirst = true
        await model.load("a+b",client:client,origin:http.scope)
        model.prepare(.remove,input:"",reason:.accountReview,origin:http.scope)
        let key = try XCTUnwrap(model.pending?.key)
        await model.save(client:client,origin:http.scope)
        XCTAssertTrue(model.uncertain)
        model.edit()
        XCTAssertEqual(model.pending?.key,key)
        await model.save(client:client,origin:http.scope)
        XCTAssertEqual(http.calls.count,2)
        XCTAssertEqual(http.calls.map(\.idempotencyKey),Array(repeating:key.uuidString.lowercased(),count:2))
        XCTAssertEqual(http.calls.map(\.customerMatchContext),Array(repeating:http.scope,count:2))
        let fields = try XCTUnwrap(http.patches.first)
        XCTAssertEqual(Set(fields.keys),["customer","days","expectedVersion","reviewToken","confirmation","reason"])
        XCTAssertEqual(fields["expectedVersion"] as? Int,3)
        XCTAssertEqual(fields["confirmation"] as? String,"CHANGE_ORDER_PAYMENT_TERMS")
        XCTAssertTrue(fields["days"] is NSNull)
        XCTAssertTrue(NSDictionary(dictionary:fields).isEqual(to:try XCTUnwrap(http.patches.last)))
        XCTAssertNil(model.pending)
        XCTAssertFalse(model.uncertain)
        XCTAssertEqual(model.receipt?.requestId,key)
        XCTAssertEqual(model.receipt?.version,4)
        XCTAssertNil(model.receipt?.days)
    }

    func testOrderTermsRejectMismatchedReceiptsIncludingDaysReasonRevisionAndKey() async throws {
        let http = TermsCommandHTTP(), client = AdminCustomerDirectoryClient(apiClient:http)
        let review = try JSONDecoder().decode(CustomerOrderTermsReview.self,from:termsData())
        let key = UUID()
        for mismatch: [String:Any] in [["days":NSNull()],["days":0],["version":2],["customer":"other"],
                                       ["requestId":UUID().uuidString],["reason":"CUSTOMER_REQUEST"],["reviewToken":"wrong"]] {
            http.corrupt = mismatch
            do { _ = try await client.saveOrderPaymentTerms(review,days:30,reason:.accountReview,key:key,origin:http.scope); XCTFail() }
            catch { XCTAssertTrue(error is AppError) }
        }
        http.corrupt = [:]
        let saved = try await client.saveOrderPaymentTerms(review,days:30,reason:.accountReview,key:key,origin:http.scope)
        XCTAssertEqual(saved.days,30)
    }

    #if canImport(UIKit)
    func testOrderTermsRealTransportEncodesSelectedCustomerAndSignsOnlyConfirmedChanges() async throws {
        let (host,session,network) = try policyConnection()
        defer { RegistrationURLProtocol.install(host,nil); session.invalidateAndCancel() }
        let client = AdminCustomerDirectoryClient(apiClient:network), origin = try network.currentReadContext()
        let data = try termsData(), key = UUID()
        RegistrationURLProtocol.install(host) { req in
            XCTAssertEqual(req.httpMethod,"GET")
            XCTAssertEqual(req.url?.path,AdminCustomerDirectoryClient.orderTermsPath)
            XCTAssertEqual(req.url?.query,"customer=a%2Bb")
            XCTAssertEqual(req.value(forHTTPHeaderField:"X-Organization-Id"),"org")
            XCTAssertEqual(req.cachePolicy,.reloadIgnoringLocalCacheData)
            XCTAssertNil(req.value(forHTTPHeaderField:"Idempotency-Key"))
            return (200,data)
        }
        let row = try await client.orderPaymentTerms(for:"a+b",origin:origin)
        let result = try JSONSerialization.data(withJSONObject:["customer":"a+b","days":0,"version":1,
            "reason":"CUSTOMER_REQUEST","requestId":key.uuidString,"reviewToken":try XCTUnwrap(row.reviewToken)])
        RegistrationURLProtocol.install(host) { req in
            XCTAssertEqual(req.httpMethod,"POST")
            XCTAssertEqual(req.url?.path,AdminCustomerDirectoryClient.orderTermsPath)
            XCTAssertNil(req.url?.query)
            XCTAssertEqual(req.value(forHTTPHeaderField:"X-Organization-Id"),"org")
            XCTAssertEqual(req.value(forHTTPHeaderField:"Idempotency-Key"),key.uuidString.lowercased())
            return (200,result)
        }
        let receipt = try await client.saveOrderPaymentTerms(row,days:0,reason:.customerRequest,key:key,origin:origin)
        XCTAssertEqual(receipt.days,0)
        var unsigned = APIEndpoint(path:AdminCustomerDirectoryClient.orderTermsPath,method:.post,requiresOrganization:true)
        unsigned.customerMatchContext = origin
        do { let _: CustomerOrderTermsReceipt = try await network.send(unsigned,body:["days":0]); XCTFail() }
        catch { XCTAssertEqual(error as? APICommandError,.invalidRequest) }
    }
    #endif

    private func termsHistoryFixture(_ section: PaymentTermsHistorySection, ids: [Int] = [2], cursor: Any = NSNull(),
                                     update: [String:Any] = [:], remove: String? = nil) throws -> Data {
        let records: [[String:Any]] = ids.map { n in
            var row: [String:Any] = ["id":String(format:"00000000-0000-0000-0000-%012d",n)]
            let stamp = "2026-12-02T14:15:16.123456Z"
            if section == .changes {
                row.merge(["version":n,"days":n == 2 ? NSNull() as Any : 0 as Any,"reason":"ACCOUNT_REVIEW","recordedAt":stamp]) { _,v in v }
            } else {
                row.merge(["source":"DIRECT","termsCode":"NET30","days":30,"defaultRevision":NSNull(),"createdAt":stamp]) { _,v in v }
            }
            row.merge(update) { _,v in v }
            if let remove { row.removeValue(forKey:remove) }
            return row
        }
        return try JSONSerialization.data(withJSONObject:["customer":"a+b","section":section.rawValue,
            section == .changes ? "changes" : "orders":records,"nextCursor":cursor])
    }

    func testTermsHistoryDecodesExplicitWithdrawalsAndImmediateTermsAndRequiresTheSection() throws {
        func decode(_ bytes: Data) throws -> CustomerPaymentTermsHistoryPage {
            try JSONDecoder().decode(CustomerPaymentTermsHistoryPage.self,from:bytes)
        }
        let page = try decode(termsHistoryFixture(.changes,ids:[2,1]))
        guard case .changes(let rows) = page.items else { return XCTFail() }
        XCTAssertNil(rows[0].days); XCTAssertEqual(rows[1].days,0)
        XCTAssertTrue(page.valid(for:"a+b",section:.changes,before:nil))
        XCTAssertFalse(page.valid(for:"a+b",section:.orders,before:nil))
        for field in ["days","reason","recordedAt","version"] {
            XCTAssertThrowsError(try decode(termsHistoryFixture(.changes,remove:field)))
        }
        for wrong: [String:Any] in [["days":3651],["days":-1],["version":0],["recordedAt":"yesterday"]] {
            XCTAssertFalse(try decode(termsHistoryFixture(.changes,update:wrong)).valid(for:"a+b",section:.changes,before:nil))
        }
        var mixed = try XCTUnwrap(JSONSerialization.jsonObject(with:termsHistoryFixture(.orders)) as? [String:Any])
        mixed["changes"] = []
        XCTAssertThrowsError(try decode(JSONSerialization.data(withJSONObject:mixed)))
        mixed.removeValue(forKey:"changes")
        mixed.removeValue(forKey:"nextCursor")
        XCTAssertThrowsError(try decode(JSONSerialization.data(withJSONObject:mixed)))
    }

    func testOrderTermsHistoryShowsTheStoredOriginAndNeverInfersADefaultFromMatchingDays() throws {
        func row(_ change: [String:Any] = [:]) throws -> PaymentTermsOrderRecord {
            let page = try JSONDecoder().decode(CustomerPaymentTermsHistoryPage.self,from:termsHistoryFixture(.orders,update:change))
            guard case .orders(let orders) = page.items else { throw APICommandError.invalidRequest }
            return try XCTUnwrap(orders.first)
        }
        let link: [String:Any] = ["id":UUID().uuidString,"version":7]
        XCTAssertEqual(try row().termsOrigin,"Recorded on direct order")
        XCTAssertEqual(try row(["source":"PROFORMA"]).termsOrigin,"From proforma")
        XCTAssertEqual(try row(["source":"IMPORT","termsCode":"old code"]).termsOrigin,"From imported order")
        let applied = try row(["defaultRevision":link])
        XCTAssertTrue(applied.valid)
        XCTAssertEqual(applied.termsOrigin,"Customer default · revision 7")
        XCTAssertFalse(try row(["defaultRevision":link,"source":"PROFORMA"]).valid)
        XCTAssertFalse(try row(["defaultRevision":link,"termsCode":"OTHER"]).valid)
        XCTAssertFalse(try row(["days":3651]).valid)
        XCTAssertTrue(try row(["defaultRevision":link,"days":0,"termsCode":"DUE_ON_RECEIPT"]).valid)
        XCTAssertThrowsError(try JSONDecoder().decode(CustomerPaymentTermsHistoryPage.self,from:termsHistoryFixture(.orders,remove:"defaultRevision")))
    }

    func testTermsHistoryChecksCursorAndPageOrderInBothSections() throws {
        let ids = Array((1...20).reversed()), last = "00000000-0000-0000-0000-000000000001"
        for section: PaymentTermsHistorySection in [.changes,.orders] {
            func page(_ ids: [Int], _ cursor: Any = NSNull()) throws -> CustomerPaymentTermsHistoryPage {
                try JSONDecoder().decode(CustomerPaymentTermsHistoryPage.self,from:termsHistoryFixture(section,ids:ids,cursor:cursor))
            }
            XCTAssertTrue(try page(ids,last).valid(for:"a+b",section:section,before:nil))
            XCTAssertTrue(try page([]).valid(for:"a+b",section:section,before:nil))
            XCTAssertFalse(try page([1,2]).valid(for:"a+b",section:section,before:nil))
            XCTAssertFalse(try page([2,2]).valid(for:"a+b",section:section,before:nil))
            XCTAssertFalse(try page([1],last).valid(for:"a+b",section:section,before:nil))
            XCTAssertFalse(try page(ids).valid(for:"a+b",section:section,before:UUID(uuidString:last)))
            XCTAssertFalse(try page(ids,last).valid(for:"another",section:section,before:nil))
        }
    }

    func testTermsHistoryRechecksOrganisationSessionAndSectionOnEveryPage() async throws {
        let http = CreditHTTP(), cursor = UUID()
        let client = AdminCustomerDirectoryClient(apiClient:http)
        http.data = try termsHistoryFixture(.changes)
        _ = try await client.paymentTermsHistory(for:"a+b",section:.changes,before:cursor,origin:http.scope)
        let ep = try XCTUnwrap(http.calls.last)
        XCTAssertEqual(ep.path,AdminCustomerDirectoryClient.termsHistoryPath)
        XCTAssertEqual(ep.queryItems,[.init(name:"customer",value:"a+b"),.init(name:"section",value:"CHANGES"),
                                    .init(name:"before",value:cursor.uuidString.lowercased())])
        XCTAssertEqual(ep.readContext,http.scope)
        do { _ = try await client.paymentTermsHistory(for:"a+b",section:.orders,before:nil,origin:http.scope); XCTFail() }
        catch { XCTAssertTrue(error is AppError) }
        http.switchAfter = true
        do { _ = try await client.paymentTermsHistory(for:"a+b",section:.changes,before:nil,origin:http.scope); XCTFail() }
        catch { XCTAssertTrue(error is APICommandError) }
        let sent = http.calls.count
        do { _ = try await client.paymentTermsHistory(for:"a+b",section:.changes,before:nil,origin:http.scope); XCTFail() } catch {}
        XCTAssertEqual(http.calls.count,sent)
    }

    #if canImport(UIKit)
    func testPaymentTermsHistoryRealTransportOnlyAllowsScopedPrivateReads() async throws {
        let (host,session,network) = try policyConnection()
        defer { RegistrationURLProtocol.install(host,nil); session.invalidateAndCancel() }
        let origin = try network.currentReadContext(), cursor = UUID()
        let data = try termsHistoryFixture(.orders)
        let path = AdminCustomerDirectoryClient.termsHistoryPath
        RegistrationURLProtocol.install(host) { req in
            XCTAssertEqual(req.httpMethod,"GET")
            XCTAssertEqual(req.url?.path,path)
            XCTAssertEqual(req.url?.query,"customer=a%2Bb&section=ORDERS&before="+cursor.uuidString.lowercased())
            XCTAssertEqual(req.value(forHTTPHeaderField:"X-Organization-Id"),"org")
            XCTAssertNil(req.value(forHTTPHeaderField:"Idempotency-Key"))
            XCTAssertNil(req.httpBody)
            XCTAssertEqual(req.cachePolicy,.reloadIgnoringLocalCacheData)
            return (200,data)
        }
        _ = try await AdminCustomerDirectoryClient(apiClient:network).paymentTermsHistory(for:"a+b",section:.orders,before:cursor,origin:origin)
        for method: HTTPMethod in [.get,.post] {
            var endpoint = APIEndpoint(path:path,method:method,queryItems:[.init(name:"customer",value:"a+b"),.init(name:"section",value:"ORDERS")],
                                       requiresOrganization:true)
            endpoint.readContext = origin
            do { let _: CustomerPaymentTermsHistoryPage = try await network.send(endpoint,body:["days":0]); XCTFail() }
            catch { XCTAssertEqual(error as? APICommandError,.invalidRequest) }
        }
        var invalid = APIEndpoint(path:path,method:.get,queryItems:[.init(name:"customer",value:"a+b"),.init(name:"section",value:"INVALID")],
                                  requiresOrganization:true)
        invalid.readContext = origin
        do { let _: CustomerPaymentTermsHistoryPage = try await network.send(invalid); XCTFail() }
        catch { XCTAssertEqual(error as? APICommandError,.invalidRequest) }
    }
    #endif

}

extension AdminCustomerCreditTests {
    private func saleHeader(_ changes: [String:Any]=[:]) -> [String:Any] {
        let row: [String:Any]=[
            "id":"10000000-0000-0000-0000-000000000001","version":5,"status":"PARTIALLY_FULFILLED",
            "approval":"APPROVED","credit":"PASS","source":"DIRECT","currency":"USD","amount":"125.000000000001",
            "terms":"NET30","days":30,"lines":1,"reference":"PED-51","requestedDate":"2026-12-06",
            "createdAt":"2026-12-01T12:00:00.123456Z"
        ]
        return row.merging(changes) { _,new in new }
    }

    private func saleLine(_ changes: [String:Any]=[:]) -> [String:Any] {
        let row: [String:Any]=[
            "id":"20000000-0000-0000-0000-000000000002","number":1,"version":4,"kind":"PRODUCT",
            "description":"Paquetes","sourceUnit":"BOX","baseUnit":"EA","sourceVersion":1,"baseVersion":2,
            "conversion":"SNAPSHOT","ruleVersion":3,"snapshotId":"30000000-0000-0000-0000-000000000003",
            "source":"2","ordered":"24","reserved":"24","fulfilled":"8","cancelled":"0","backordered":"0",
            "remaining":"16","liveReservation":"15.999999999999","documented":"8","shipmentsPending":1,
            "shipmentsDelivered":0,"pickups":1,"services":0,"handoffIssues":0
        ]
        return row.merging(changes) { _,new in new }
    }

    private func salePayload(_ detail: Bool, cursor: UUID?=nil) throws -> Data {
        var data: [String:Any]=["customer":"a+b","readOnly":true]
        data["cursor"]=cursor?.uuidString.lowercased()
        if detail { data["order"]=saleHeader(); data["lines"]=[saleLine()] }
        else { data["orders"]=[saleHeader()] }
        return try JSONSerialization.data(withJSONObject:data)
    }

    func testCustomerOrdersRequireCanonicalNumbersCoverageAndVersionedConversion() throws {
        func line(_ changes: [String:Any]) throws -> CustomerSalesLine {
            try JSONDecoder().decode(CustomerSalesLine.self,from:JSONSerialization.data(withJSONObject:saleLine(changes)))
        }
        let value=try line([:])
        XCTAssertTrue(value.valid)
        XCTAssertTrue(value.missingReservation)
        XCTAssertEqual(value.shipmentsPending,1)
        XCTAssertEqual(value.shipmentsDelivered,0)
        XCTAssertFalse(try line(["liveReservation":"16"]).missingReservation)
        XCTAssertFalse(try line(["kind":"SERVICE"]).missingReservation)
        XCTAssertTrue(try line(["cancelled":"0.000000000001","remaining":"15.999999999999"]).valid)
        for invalid: [String:Any] in [
            ["fulfilled":"8.0"],["liveReservation":"1e1"],["remaining":"16.000000000001"],["ordered":"24.0000000000001"],
            ["source":"0"],["cancelled":"30"],["shipmentsPending":-1],["ruleVersion":0],["snapshotId":NSNull()],
            ["conversion":"SAME","snapshotId":NSNull(),"ruleVersion":0],["backordered":"17"],["number":0]
        ] { XCTAssertFalse(try line(invalid).valid) }
    }

    func testCustomerOrdersRejectMisplacedOrDuplicatedPagesAndChangedHeaders() throws {
        func list(_ orders: [[String:Any]], next: Any=NSNull()) throws -> SalesOrderPage {
            let data=try JSONSerialization.data(withJSONObject:["customer":"a+b","orders":orders,"nextCursor":next,"readOnly":true])
            return try JSONDecoder().decode(SalesOrderPage.self,from:data)
        }
        let reversed=(1...20).reversed().map { saleHeader(["id":String(format:"10000000-0000-0000-0000-%012d",$0)]) }
        let end="10000000-0000-0000-0000-000000000001"
        XCTAssertTrue(try list(reversed,next:end).valid("a+b",nil))
        XCTAssertFalse(try list(Array(reversed.reversed())).valid("a+b",nil))
        XCTAssertFalse(try list([saleHeader(),saleHeader()]).valid("a+b",nil))
        XCTAssertFalse(try list([saleHeader()],next:end).valid("a+b",nil))
        XCTAssertFalse(try list([saleHeader(["credit":"OK"])]).valid("a+b",nil))
        let page=try JSONDecoder().decode(SalesLinesPage.self,from:salePayload(true))
        let other=try XCTUnwrap(list([saleHeader(["version":6])]).orders.first)
        XCTAssertTrue(page.valid("a+b",page.order,nil))
        XCTAssertFalse(page.valid("a+b",other,nil))
        XCTAssertFalse(page.valid("other",page.order,nil))
        XCTAssertFalse(page.valid("a+b",page.order,UUID()))
    }

    func testCustomerOrdersCheckSessionBeforeAndAfterBothRequests() async throws {
        let http=CreditHTTP(), before=UUID(), after=UUID()
        let client=AdminCustomerDirectoryClient(apiClient:http)
        http.data=try salePayload(false,cursor:before)
        let list=try await client.salesOrders("a+b",before:before,origin:http.scope)
        let order=try XCTUnwrap(list.orders.first)
        XCTAssertEqual(http.calls.first?.readContext,http.scope)
        XCTAssertEqual(http.calls.first?.queryItems.last?.value,before.uuidString.lowercased())
        http.data=try salePayload(true,cursor:after)
        let detail=try await client.salesLines("a+b",order:order,after:after,origin:http.scope)
        XCTAssertEqual(detail.order,order)
        XCTAssertEqual(http.calls.last?.queryItems.map(\.name),["customer","order","version","after"])
        do { _=try await client.salesLines("other",order:order,after:after,origin:http.scope); XCTFail() }
        catch { XCTAssertTrue(error is AppError) }
        http.switchAfter=true
        do { _=try await client.salesLines("a+b",order:order,after:after,origin:http.scope); XCTFail() }
        catch { XCTAssertTrue(error is APICommandError) }
        let sent=http.calls.count
        do { _=try await client.salesOrders("a+b",before:nil,origin:http.scope); XCTFail() } catch {}
        XCTAssertEqual(http.calls.count,sent)
    }

    #if canImport(UIKit)
    func testCustomerOrderTransportOnlyAllowsScopedPrivateReads() async throws {
        let (host,session,network)=try policyConnection()
        defer { RegistrationURLProtocol.install(host,nil); session.invalidateAndCancel() }
        let origin=try network.currentReadContext()
        let client=AdminCustomerDirectoryClient(apiClient:network)
        let orders=try salePayload(false),detail=try salePayload(true)
        let path=AdminCustomerDirectoryClient.salesOrdersPath, lines=AdminCustomerDirectoryClient.salesLinesPath
        RegistrationURLProtocol.install(host) { req in
            XCTAssertEqual(req.httpMethod,"GET")
            XCTAssertEqual(req.value(forHTTPHeaderField:"X-Organization-Id"),"org")
            XCTAssertNil(req.value(forHTTPHeaderField:"Idempotency-Key"))
            XCTAssertNil(req.httpBody)
            XCTAssertEqual(req.cachePolicy,.reloadIgnoringLocalCacheData)
            if req.url?.path==path {
                XCTAssertEqual(req.url?.query,"customer=a%2Bb")
                return (200,orders)
            }
            XCTAssertEqual(req.url?.path,lines)
            XCTAssertEqual(req.url?.query,"customer=a%2Bb&order=10000000-0000-0000-0000-000000000001&version=5")
            return (200,detail)
        }
        let page=try await client.salesOrders("a+b",before:nil,origin:origin)
        let order=try XCTUnwrap(page.orders.first)
        _=try await client.salesLines("a+b",order:order,after:nil,origin:origin)
        for target in [path,lines] {
            var ep=APIEndpoint(path:target,method:.post,queryItems:[.init(name:"customer",value:"a+b")],requiresOrganization:true)
            ep.readContext=origin
            do { let _: SalesOrderPage=try await network.send(ep,body:["version":"5"]); XCTFail() }
            catch { XCTAssertEqual(error as? APICommandError,.invalidRequest) }
        }
        var ep=APIEndpoint(path:lines,method:.get,queryItems:[.init(name:"customer",value:"a+b"),
            .init(name:"order",value:order.id.uuidString.lowercased()),.init(name:"version",value:"05")],requiresOrganization:true)
        ep.readContext=origin
        do { let _: SalesLinesPage=try await network.send(ep); XCTFail() }
        catch { XCTAssertEqual(error as? APICommandError,.invalidRequest) }
    }
    #endif
}

extension AdminCustomerCreditTests {
    private func confirmHeader(_ changes: [String:Any]=[:]) -> [String:Any] {
        saleHeader(["status":"APPROVED","version":2].merging(changes) { _,b in b })
    }
    private func confirmExpected() throws -> CustomerSalesOrder {
        try JSONDecoder().decode(CustomerSalesOrder.self,from:JSONSerialization.data(withJSONObject:confirmHeader()))
    }
    private func confirmData(key: UUID?=nil,values: [String:Any]=[:]) throws -> Data {
        var row: [String:Any]=[
            "operation":"CONFIRM_ORDER","organizationId":"org","customer":"a+b","order":confirmHeader(),
            "impact":["products":1,"converted":1,"openLines":1,"issues":[]] as [String:Any],
            "impactHash":String(repeating:"a",count:64)
        ]
        if let key {
            row["requestKey"]=key.uuidString; row["auditId"]=UUID().uuidString
            row["recordedAt"]="2026-12-01T13:01:00.123456Z"; row["reason"]="Verificado"
            row["result"]=["order":confirmHeader(["version":3,"status":"CONFIRMED"])]
        } else {
            row["asOf"]="2026-12-01T13:00:00.123456Z"
            row["readOnly"]=true;row["canConfirm"]=true;row["reviewToken"]=String(repeating:"b",count:64)
        }
        return try JSONSerialization.data(withJSONObject:row.merging(values) { _,v in v })
    }

    func testOrderConfirmationCannotOfferAnActionForAnInvalidOrBlockedPreview() throws {
        let expected=try confirmExpected(), origin=CreditHTTP().scope
        func preview(_ fields: [String:Any]) throws -> SalesConfirmationPreview {
            try JSONDecoder().decode(SalesConfirmationPreview.self,from:confirmData(values:fields))
        }
        XCTAssertTrue(try preview([:]).valid("a+b",expected,origin))
        let blocked: [String:Any]=["products":1,"openLines":1,"converted":1,"issues":["INVENTORY"]]
        for fields: [String:Any] in [["operation":"APPROVE"],["customer":"other"],["organizationId":"new"],
            ["order":confirmHeader(["version":3])],["reviewToken":NSNull()],["readOnly":false],["canConfirm":false],
            ["impact":blocked],["impactHash":"1"],["asOf":"later"]] {
            XCTAssertFalse(try preview(fields).valid("a+b",expected,origin))
        }
        let held=try preview(["canConfirm":false,"reviewToken":NSNull(),"impact":blocked])
        XCTAssertTrue(held.valid("a+b",expected,origin)); XCTAssertFalse(held.canConfirm)
        for text in ["", "ab", " ok", "reason ", "bad\nline",String(repeating:"u",count:501)] {
            XCTAssertFalse(SalesActionWire.reason(text))
        }
    }

    func testOrderConfirmationReceiptPreservesCurrencyTermsReasonAndOrderVersion() throws {
        let origin=CreditHTTP().scope,key=UUID()
        let preview=try JSONDecoder().decode(SalesConfirmationPreview.self,from:confirmData())
        let intent=SalesConfirmationIntent(origin:origin,review:preview,reason:"Verificado",key:key)
        func valid(_ fields: [String:Any]) throws -> Bool {
            try JSONDecoder().decode(SalesConfirmationReceipt.self,from:confirmData(key:key,values:fields)).valid(intent)
        }
        XCTAssertTrue(try valid([:]))
        XCTAssertFalse(try valid(["requestKey":UUID().uuidString]))
        XCTAssertFalse(try valid(["reason":"Otro"]))
        XCTAssertFalse(try valid(["recordedAt":"2026-12-01T12:00:00.123456Z"]))
        for fields: [String:Any] in [["currency":"EUR"],["version":4],["status":"APPROVED"],["terms":"NET60"],["amount":"1"]] {
            let result=confirmHeader((["status":"CONFIRMED","version":3] as [String:Any]).merging(fields) { _,v in v })
            XCTAssertFalse(try valid(["result":["order":result]]))
        }
    }

    #if canImport(UIKit)
    func testOrderConfirmationKeepsOneIdempotencyKeyAndReasonAfterAnUncertainResponse() async throws {
        let (host,session,network)=try policyConnection()
        defer { RegistrationURLProtocol.install(host,nil); session.invalidateAndCancel() }
        let origin=try network.currentReadContext(), order=try confirmExpected()
        let client=AdminCustomerDirectoryClient(apiClient:network),model=SalesConfirmationModel()
        let path=AdminCustomerDirectoryClient.confirmOrderPath,review=try confirmData()
        RegistrationURLProtocol.install(host) { req in
            XCTAssertEqual(req.httpMethod,"POST")
            XCTAssertEqual(req.url?.path,path+"/preview")
            XCTAssertNil(req.url?.query)
            XCTAssertEqual(req.value(forHTTPHeaderField:"X-Organization-Id"),"org")
            XCTAssertNil(req.value(forHTTPHeaderField:"Idempotency-Key"))
            XCTAssertEqual(req.cachePolicy,.reloadIgnoringLocalCacheData)
            return (200,review)
        }
        await model.load("a+b",order,origin,client)
        XCTAssertEqual(model.review?.order,order)
        await model.confirm(reason:" ?",origin:origin,client:client)
        XCTAssertNil(model.pending)
        RegistrationURLProtocol.install(host) { request in
            XCTAssertEqual(request.url?.path,path)
            XCTAssertNotNil(request.value(forHTTPHeaderField:"Idempotency-Key"))
            throw URLError(.networkConnectionLost)
        }
        await model.confirm(reason:"Verificado",origin:origin,client:client)
        let saved=try XCTUnwrap(model.pending)
        model.resetReview()
        XCTAssertEqual(model.pending?.key,saved.key)
        XCTAssertEqual(saved.body["customerBase64"],Data("a+b".utf8).base64EncodedString())
        let different=APICommandContext(organizationId:origin.organizationId,userId:origin.userId,sessionId:"other")
        await model.confirm(reason:"Otro",origin:different,client:client)
        XCTAssertNil(model.receipt)
        let data=try confirmData(key:saved.key)
        RegistrationURLProtocol.install(host) { request in
            XCTAssertEqual(request.value(forHTTPHeaderField:"Idempotency-Key"),saved.key.uuidString.lowercased())
            XCTAssertEqual(request.url?.path,path)
            XCTAssertNil(request.url?.query)
            return (200,data)
        }
        await model.confirm(reason:"Otro",origin:origin,client:client)
        XCTAssertEqual(model.receipt?.result.order.status,.confirmed)
        XCTAssertEqual(model.receipt?.requestKey,saved.key)
        XCTAssertNil(model.pending)
    }

    func testOrderConfirmationTransportRejectsMissingContextKeysAndBranchOverrides() async throws {
        let (host,session,network)=try policyConnection()
        defer { RegistrationURLProtocol.install(host,nil); session.invalidateAndCancel() }
        let origin=try network.currentReadContext()
        let path=AdminCustomerDirectoryClient.confirmOrderPath
        RegistrationURLProtocol.install(host) { _ in XCTFail("Unexpected network call"); throw URLError(.badURL) }
        for attempt in 0..<5 {
            let key=attempt==0 ? nil : UUID().uuidString.lowercased()
            var endpoint=APIEndpoint(path:attempt==1 ? path+"/preview" : path,method:attempt==4 ? .get : .post,
                                     requiresOrganization:true,idempotencyKey:key)
            if attempt != 2 { endpoint.customerMatchContext=origin }
            if attempt==3 { endpoint.branchId="foreign" }
            do { let _: SalesConfirmationReceipt=try await network.send(endpoint,body:["order":"x"]); XCTFail() }
            catch { XCTAssertEqual(error as? APICommandError,.invalidRequest) }
        }
    }
    #endif
}

extension AdminCustomerCreditTests {
    private func proofFixture(_ changes: [String:Any]=[:]) -> [String:Any] {
        let body: [String:Any]=["id":"30000000-0000-0000-0000-000000000008","checksum":String(repeating:"c",count:64),
            "media":"application/pdf","size":321,"attachedAt":"2026-12-01T12:30:00.000001Z"]
        return body.merging(changes) { _,v in v }
    }
    private func deliverySelection(_ quantity: String="1") throws -> SalesDeliverySelection {
        let line=try JSONDecoder().decode(CustomerSalesLine.self,
            from:JSONSerialization.data(withJSONObject:saleLine(["liveReservation":"24"])))
        let proof=try JSONDecoder().decode(SalesOrderProof.self,from:JSONSerialization.data(withJSONObject:proofFixture()))
        let order=try JSONDecoder().decode(CustomerSalesOrder.self,from:JSONSerialization.data(withJSONObject:saleHeader()))
        return .init(customer:"a+b",order:order,line:line,proof:proof,quantity:quantity)
    }

    private func deliveryData(_ changes: [String:Any]=[:],proposal: [String:Any]=[:],key: UUID?=nil) throws -> Data {
        let selected: [String:Any]=[
            "line":"20000000-0000-0000-0000-000000000002","lineVersion":4,"number":1,"precision":0,
            "method":"PICKUP","quantity":"1","before":"16","remaining":"15","fulfilledBefore":"8","fulfilledAfter":"9",
            "handoff":"CUSTOMER_PICKUP","handoffStatus":"DELIVERED","unit":"EA","statusAfter":"PARTIALLY_FULFILLED",
            "proof":proofFixture()
        ]
        let impact: [String:Any]=["products":1,"converted":1,"openLines":1,"issues":[],"proposal":selected.merging(proposal) { _,v in v }]
        var body: [String:Any]=["operation":"RECORD_FULFILMENT","organizationId":"org","customer":"a+b","order":saleHeader(),
            "impactHash":String(repeating:"a",count:64),"impact":impact]
        if let key {
            body["requestKey"]=key.uuidString; body["auditId"]=UUID().uuidString; body["reason"]="Retiro confirmado"
            body["recordedAt"]="2026-12-01T14:00:22.123456Z"
            body["result"]=["order":saleHeader(["version":6]),"fulfilment":UUID().uuidString,"handoffId":UUID().uuidString,
                "link":UUID().uuidString,"lineVersion":5,"backordered":"15"] as [String:Any]
        } else {
            body["asOf"]="2026-12-01T14:00:00.123456Z";body["readOnly"]=true;body["canConfirm"]=true
            body["reviewToken"]=String(repeating:"a",count:64)
        }
        return try JSONSerialization.data(withJSONObject:body.merging(changes) { _,v in v })
    }


    func testDeliveryProofsRejectDuplicatesForeignCustomersAndMismatchedOrderVersions() throws {
        let input=try deliverySelection()
        func valid(_ proofs: [[String:Any]],_ fields: [String:Any]=[:]) throws -> Bool {
            let body: [String:Any]=["customer":"a+b","readOnly":true,"order":saleHeader(),"proofs":proofs]
            let bytes=try JSONSerialization.data(withJSONObject:body.merging(fields) { _,v in v })
            return try JSONDecoder().decode(SalesProofPage.self,from:bytes).valid("a+b",input.order,nil)
        }
        XCTAssertTrue(try valid([proofFixture()]))
        XCTAssertFalse(try valid([proofFixture(),proofFixture()]))
        XCTAssertFalse(try valid([proofFixture(["media":"text/html"])]))
        XCTAssertFalse(try valid([proofFixture(["checksum":"unverified"])]))
        XCTAssertFalse(try valid([proofFixture()],["customer":"foreign"]))
        XCTAssertFalse(try valid([proofFixture()],["order":saleHeader(["version":6])]))
        XCTAssertFalse(try valid([proofFixture()],["nextCursor":input.proof.id.uuidString]))
    }

    func testDeliveryReviewMatchesTheExactRemainingUnitsStatusAndEvidence() throws {
        let input=try deliverySelection(),origin=CreditHTTP().scope
        for quantity in ["1e1","0","-1","16.000000000001","1.20"] {
            XCTAssertFalse(try deliverySelection(quantity).eligible)
        }
        func valid(_ values: [String:Any]) throws -> Bool {
            try JSONDecoder().decode(SalesDeliveryReview.self,from:deliveryData(proposal:values)).valid(input,origin)
        }
        XCTAssertTrue(try valid([:]))
        for change: [String:Any] in [["lineVersion":3],["number":2],["quantity":"2"],["remaining":"15.000000000001"],
            ["statusAfter":"FULFILLED"],["handoffStatus":"REQUESTED"],["unit":"BOX"],["fulfilledAfter":"8"],
            ["method":"SERVICE"],["proof":proofFixture(["id":UUID().uuidString])]] {
            XCTAssertFalse(try valid(change))
        }
    }

    func testDeliveryReceiptMustMatchTheSelectedProofAndRetainTheOrderTerms() throws {
        let input=try deliverySelection(),origin=CreditHTTP().scope,key=UUID()
        let review=try JSONDecoder().decode(SalesDeliveryReview.self,from:deliveryData())
        let intent=SalesDeliveryIntent(origin:origin,selection:input,review:review,key:key,reason:"Retiro confirmado")
        let receipt=try JSONDecoder().decode(SalesDeliveryReceipt.self,from:deliveryData(key:key))
        XCTAssertTrue(receipt.valid(intent))
        for change: [String:Any] in [["requestKey":UUID().uuidString],["customer":"else"],["reason":"Cambio"],
            ["order":saleHeader(["days":0])],["impactHash":String(repeating:"d",count:64)]] {
            let corrupt=try JSONDecoder().decode(SalesDeliveryReceipt.self,from:deliveryData(change,key:key))
            XCTAssertFalse(corrupt.valid(intent))
        }
    }


    #if canImport(UIKit)
    func testDeliveryTransportRechecksEvidenceAndRetainsTheSameIntentAfterNetworkLoss() async throws {
        let (host,session,network)=try policyConnection()
        defer { RegistrationURLProtocol.install(host,nil); session.invalidateAndCancel() }
        let input=try deliverySelection(), origin=try network.currentReadContext()
        let client=AdminCustomerDirectoryClient(apiClient:network),model=SalesDeliveryModel()
        let route=AdminCustomerDirectoryClient.fulfilmentPath
        let proofs=try JSONSerialization.data(withJSONObject:["customer":"a+b","readOnly":true,"order":saleHeader(),
            "proofs":[proofFixture()]] as [String:Any])
        let documents=AdminCustomerDirectoryClient.salesEvidencePath
        RegistrationURLProtocol.install(host) { req in
            XCTAssertEqual(req.httpMethod,"GET")
            XCTAssertEqual(req.url?.path,documents)
            XCTAssertEqual(req.url?.query,"customer=a%2Bb&order=10000000-0000-0000-0000-000000000001&version=5")
            XCTAssertEqual(req.value(forHTTPHeaderField:"X-Organization-Id"),"org")
            XCTAssertEqual(req.cachePolicy,.reloadIgnoringLocalCacheData)
            XCTAssertNil(req.value(forHTTPHeaderField:"Idempotency-Key"))
            return (200,proofs)
        }
        await model.load(input.customer,input.order,nil,origin,client)
        XCTAssertEqual(model.page?.proofs,[input.proof])
        let review=try deliveryData()
        RegistrationURLProtocol.install(host) { req in
            XCTAssertEqual(req.httpMethod,"POST")
            XCTAssertEqual(req.url?.path,route+"/preview")
            XCTAssertNil(req.url?.query)
            XCTAssertNil(req.value(forHTTPHeaderField:"Idempotency-Key"))
            return (200,review)
        }
        await model.preview(input,origin,client)
        XCTAssertEqual(model.review?.impact.proposal.remaining,"15")
        RegistrationURLProtocol.install(host) { req in
            XCTAssertEqual(req.url?.path,route)
            XCTAssertNotNil(req.value(forHTTPHeaderField:"Idempotency-Key"))
            throw URLError(.networkConnectionLost)
        }
        await model.confirm("Retiro confirmado",origin,client)
        let pending=try XCTUnwrap(model.pending)
        model.clear()
        XCTAssertEqual(model.pending?.key,pending.key)
        XCTAssertEqual(pending.fields["quantity"],"1"); XCTAssertEqual(pending.fields["method"],"PICKUP")
        XCTAssertEqual(pending.fields["evidence"],input.proof.id.uuidString.lowercased())
        let receipt=try deliveryData(key:pending.key)
        RegistrationURLProtocol.install(host) { req in
            XCTAssertEqual(req.url?.path,route)
            XCTAssertEqual(req.value(forHTTPHeaderField:"Idempotency-Key"),pending.key.uuidString.lowercased())
            return (200,receipt)
        }
        await model.confirm("Otro texto",origin,client)
        XCTAssertNil(model.pending)
        XCTAssertEqual(model.receipt?.reason,"Retiro confirmado")
        XCTAssertEqual(model.receipt?.result.backordered,"15")
    }
    #endif

    func testDeliveryProofPageRejectsAnOrganizationChangeWhileReading() async throws {
        let http=CreditHTTP(),client=AdminCustomerDirectoryClient(apiClient:http)
        let item=try deliverySelection()
        http.data=try JSONSerialization.data(withJSONObject:[
            "customer":item.customer,"readOnly":true,"order":saleHeader(),"proofs":[proofFixture()]
        ] as [String:Any])
        http.switchAfter=true
        do { _=try await client.orderProofs(item.customer,item.order,nil,http.scope); XCTFail() }
        catch { XCTAssertTrue(error is APICommandError) }
        XCTAssertEqual(http.calls.count,1)
        do { _=try await client.orderProofs(item.customer,item.order,nil,http.scope); XCTFail() } catch {}
        XCTAssertEqual(http.calls.count,1)
    }
}

extension AdminCustomerCreditTests {
    private func shipmentRecord(_ changes: [String:Any]=[:]) -> [String:Any] {
        let row: [String:Any]=["id":"40000000-0000-0000-0000-000000000003","quantity":"5",
            "recordedAt":"2026-12-01T13:00:00.000001Z","status":"DELIVERED","handoff":"REQUESTED",
            "shipment":"SH-13","delivery":"DL-5","scheduledAt":"2026-12-01T15:00:00.000001Z",
            "deliveredAt":"2026-12-01T15:10:00.000001Z"]
        return row.merging(changes) { _,value in value }
    }
    private func shipmentData(_ changes: [String:Any]=[:]) throws -> Data {
        let row: [String:Any]=["order":saleHeader(),"customer":"a+b","readOnly":true,
           "line":"20000000-0000-0000-0000-000000000002","lineVersion":4,"shipments":[shipmentRecord()]]
        return try JSONSerialization.data(withJSONObject:row.merging(changes) { _,new in new })
    }

    func testShipmentStatusDistinguishesTheRequestFromTheVerifiedDelivery() throws {
        func read(_ changes: [String:Any]) throws -> OrderShipment {
            try JSONDecoder().decode(OrderShipment.self,from:JSONSerialization.data(withJSONObject:shipmentRecord(changes)))
        }
        let row=try read([:])
        XCTAssertTrue(row.valid); XCTAssertEqual(row.handoff,"REQUESTED"); XCTAssertEqual(row.status,.delivered)
        let unknown: [String:Any]=["status":"UNLINKED","shipment":NSNull(),"delivery":NSNull(),
            "scheduledAt":NSNull(),"deliveredAt":NSNull()]
        XCTAssertTrue(try read(unknown).valid)
        XCTAssertTrue(try read(["status":"REVIEW","deliveredAt":NSNull()]).valid)
        for changes: [String:Any] in [["status":"SCHEDULED"],["quantity":"0"],["deliveredAt":NSNull()],["handoff":"FAILED"],
            ["delivery":NSNull()],["handoff":"UNKNOWN"],["scheduledAt":"yesterday"],["status":"UNLINKED","deliveredAt":NSNull()]] {
            XCTAssertFalse(try read(changes).valid)
        }
    }

    func testShipmentPagingRequiresTheSameOrderLineCustomerAndUniqueRecords() throws {
        let value=try deliverySelection()
        func valid(_ fields: [String:Any]) throws -> Bool {
            try JSONDecoder().decode(SalesShipmentsPage.self,from:shipmentData(fields)).valid("a+b",value.order,value.line,nil)
        }
        XCTAssertTrue(try valid([:]))
        XCTAssertTrue(try valid(["shipments":[]]))
        for fields: [String:Any] in [["order":saleHeader(["version":6])],["line":UUID().uuidString],
            ["lineVersion":5],["customer":"foreign"],["readOnly":false],["nextCursor":UUID().uuidString],
            ["shipments":[shipmentRecord(),shipmentRecord()]]] { XCTAssertFalse(try valid(fields)) }
    }

    func testShipmentReadsDiscardAResponseAfterAnAccountChange() async throws {
        let input=try deliverySelection(),http=CreditHTTP()
        let client=AdminCustomerDirectoryClient(apiClient:http)
        http.data=try shipmentData()
        http.switchAfter=true
        do { _=try await client.orderShipments(input.customer,input.order,input.line,nil,http.scope); XCTFail() }
        catch { XCTAssertTrue(error is APICommandError) }
        do { _=try await client.orderShipments(input.customer,input.order,input.line,nil,http.scope); XCTFail() } catch {}
        XCTAssertEqual(http.calls.count,1)
    }

    #if canImport(UIKit)
    func testShipmentReadTransportRejectsOverridesAndStaleVersionsBeforeSending() async throws {
        let (host,session,network)=try policyConnection()
        defer { RegistrationURLProtocol.install(host,nil); session.invalidateAndCancel() }
        let input=try deliverySelection(),origin=try network.currentReadContext()
        let route=AdminCustomerDirectoryClient.salesShipmentsPath
        let body=try shipmentData()
        RegistrationURLProtocol.install(host) { req in
            XCTAssertEqual(req.httpMethod,"GET")
            XCTAssertEqual(req.url?.path,route)
            XCTAssertEqual(req.url?.query,"customer=a%2Bb&order=10000000-0000-0000-0000-000000000001&version=5&line=20000000-0000-0000-0000-000000000002&lineVersion=4")
            XCTAssertNil(req.value(forHTTPHeaderField:"Idempotency-Key"))
            XCTAssertNil(req.httpBody)
            XCTAssertEqual(req.cachePolicy,.reloadIgnoringLocalCacheData)
            return (200,body)
        }
        let client=AdminCustomerDirectoryClient(apiClient:network)
        _=try await client.orderShipments(input.customer,input.order,input.line,nil,origin)
        for value in ["04","0","-1","4.0"] {
            let items=[URLQueryItem(name:"customer",value:"a+b"),.init(name:"order",value:input.order.id.uuidString.lowercased()),
                .init(name:"version",value:"5"),.init(name:"line",value:input.line.id.uuidString.lowercased()),.init(name:"lineVersion",value:value)]
            var endpoint=APIEndpoint(path:route,method:.get,queryItems:items,requiresOrganization:true)
            endpoint.readContext=origin
            do { let _: SalesShipmentsPage=try await network.send(endpoint); XCTFail() }
            catch { XCTAssertEqual(error as? APICommandError,.invalidRequest) }
        }
    }
    #endif
}

extension AdminCustomerCreditTests {
    private func verifiedDoc(_ changes: [String:Any]=[:]) -> [String:Any] {
        let row: [String:Any]=["line":"20000000-0000-0000-0000-000000000002","lineVersion":4,
            "shipment":"SH-43","delivery":"DL-2","deliveredAt":"2026-12-01T12:00:00.000001Z",
            "revision":String(repeating:"d",count:64)]
        return proofFixture(["shipment":row.merging(changes) { _,v in v }])
    }

    private func shippedChoice(_ changes: [String:Any]=[:]) throws -> SalesDeliverySelection {
        let value=try deliverySelection()
        let data=try JSONSerialization.data(withJSONObject:verifiedDoc(changes))
        let proof=try JSONDecoder().decode(SalesOrderProof.self,from:data)
        return .init(customer:value.customer,order:value.order,line:value.line,proof:proof,quantity:value.quantity)
    }
    private func shippedPage(_ changes: [String:Any]=[:]) throws -> Data {
        let page: [String:Any]=["customer":"a+b","readOnly":true,"order":saleHeader(),"proofs":[verifiedDoc()],
            "line":"20000000-0000-0000-0000-000000000002","lineVersion":4]
        return try JSONSerialization.data(withJSONObject:page.merging(changes) { _,v in v })
    }

    private func shippedResponse(_ changes: [String:Any]=[:],key: UUID?=nil) throws -> Data {
        let proposal: [String:Any]=["proof":verifiedDoc(),"method":"SHIPMENT","handoff":"X_F_LOGISTICS","handoffStatus":"REQUESTED"]
        return try deliveryData(proposal:proposal.merging(changes) { _,v in v },key:key)
    }

    func testDeliveredShipmentUsesTheRecordedProofWithoutLettingTheCallerSelectAnExternalId() throws {
        let input=try shippedChoice()
        XCTAssertTrue(input.eligible)
        XCTAssertEqual(input.method,"SHIPMENT")
        XCTAssertEqual(input.fields["method"],"SHIPMENT")
        XCTAssertEqual(input.fields["evidence"],input.proof.id.uuidString.lowercased())
        XCTAssertNil(input.fields["delivery"]);XCTAssertNil(input.fields["shipment"])
        XCTAssertEqual(try deliverySelection().method,"PICKUP")
        for change: [String:Any] in [["line":UUID().uuidString],["lineVersion":3],["shipment":""],["delivery":"\n"],
            ["deliveredAt":"today"],["revision":"missing"]] {
            XCTAssertFalse(try shippedChoice(change).eligible)
        }
    }

    func testShipmentEvidenceCannotBeMixedWithOrderAttachmentsOrAnotherLine() throws {
        let input=try shippedChoice()
        func valid(_ changes: [String:Any], shipment: Bool=true) throws -> Bool {
            try JSONDecoder().decode(SalesProofPage.self,from:shippedPage(changes))
                .valid(input.customer,input.order,nil,shipment:shipment ? input.line : nil)
        }
        XCTAssertTrue(try valid([:]));XCTAssertTrue(try valid(["proofs":[]]))
        XCTAssertFalse(try valid([:],shipment:false))
        for changes: [String:Any] in [["line":UUID().uuidString],["lineVersion":5],["proofs":[proofFixture()]],
            ["proofs":[verifiedDoc(["lineVersion":6])]],["proofs":[verifiedDoc(),verifiedDoc()]],["customer":"other"]] {
            XCTAssertFalse(try valid(changes))
        }
    }

    func testShipmentReviewRejectsAPretendHandoffOrChangedDeliveryAndBindsTheReceipt() throws {
        let input=try shippedChoice(),origin=CreditHTTP().scope,key=UUID()
        func read(_ changes: [String:Any]) throws -> SalesDeliveryReview {
            try JSONDecoder().decode(SalesDeliveryReview.self,from:shippedResponse(changes))
        }
        let review=try read([:])
        XCTAssertTrue(review.valid(input,origin))
        for change: [String:Any] in [["handoffStatus":"DELIVERED"],["method":"PICKUP"],["handoff":"CUSTOMER_PICKUP"],
            ["proof":verifiedDoc(["delivery":"DL-9"])],["proof":verifiedDoc(["revision":String(repeating:"f",count:64)])]] {
            XCTAssertFalse(try read(change).valid(input,origin))
        }
        let command=SalesDeliveryIntent(origin:origin,selection:input,review:review,key:key,reason:"Retiro confirmado")
        XCTAssertTrue(try JSONDecoder().decode(SalesDeliveryReceipt.self,from:shippedResponse(key:key)).valid(command))
        XCTAssertFalse(try JSONDecoder().decode(SalesDeliveryReceipt.self,from:deliveryData(key:key)).valid(command))
    }

    #if canImport(UIKit)
    func testShipmentEvidenceTransportUsesTheSelectedLineAndDropsAnObsoleteAccount() async throws {
        let (host,session,network)=try policyConnection()
        defer { RegistrationURLProtocol.install(host,nil); session.invalidateAndCancel() }
        let input=try shippedChoice(), origin=try network.currentReadContext()
        let client=AdminCustomerDirectoryClient(apiClient:network),model=SalesDeliveryModel()
        let docs=try shippedPage(),route=AdminCustomerDirectoryClient.shipmentProofPath
        RegistrationURLProtocol.install(host) { req in
            XCTAssertEqual(req.httpMethod,"GET");XCTAssertEqual(req.url?.path,route)
            XCTAssertEqual(req.url?.query,"customer=a%2Bb&order=10000000-0000-0000-0000-000000000001&version=5&line=20000000-0000-0000-0000-000000000002&lineVersion=4")
            XCTAssertNil(req.value(forHTTPHeaderField:"Idempotency-Key"))
            XCTAssertEqual(req.value(forHTTPHeaderField:"X-Organization-Id"),"org")
            XCTAssertEqual(req.cachePolicy,.reloadIgnoringLocalCacheData)
            return (200,docs)
        }
        await model.load(input.customer,input.order,nil,origin,client,shipment:input.line)
        XCTAssertEqual(model.page?.proofs.first,input.proof)
        let preview=try shippedResponse()
        RegistrationURLProtocol.install(host) { _ in (200,preview) }
        await model.preview(input,origin,client)
        XCTAssertEqual(model.review?.impact.proposal.handoffStatus,"REQUESTED")
        let http=CreditHTTP()
        http.data=docs;http.switchAfter=true
        do {
            _=try await AdminCustomerDirectoryClient(apiClient:http).orderProofs(input.customer,input.order,nil,http.scope,shipment:input.line)
            XCTFail()
        } catch { XCTAssertTrue(error is APICommandError) }
        XCTAssertEqual(http.calls.count,1)
    }
    #endif
}
