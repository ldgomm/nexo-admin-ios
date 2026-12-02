import Foundation
import XCTest
@testable import Nexo_Admin

private final class ImportCustomerTestClient: APIClient, APIReadContextProviding, @unchecked Sendable {
    let scope=APICommandContext(organizationId:"org",userId:"u",sessionId:"s")
    var response=Data(), changed=false, switchAfter=false
    var sent=[APIEndpoint](), bodies=[Data]()
    func currentReadContext() throws -> APICommandContext { changed ? .init(organizationId:"other",userId:"u",sessionId:"s") : scope }
    func send<R:Decodable & Sendable>(_ endpoint:APIEndpoint) async throws -> R {
        sent.append(endpoint); if switchAfter { changed=true }; return try JSONDecoder().decode(R.self,from:response)
    }
    func send<B:Encodable & Sendable,R:Decodable & Sendable>(_ endpoint:APIEndpoint,body:B) async throws -> R {
        bodies.append(try JSONEncoder().encode(body)); return try await send(endpoint)
    }
}

@MainActor final class AdminCustomerImportTests: XCTestCase {
    private let raw=Data("displayName,identificationType,identificationNumber\r\nExample,passport,00012\r\n".utf8)
    private let token=String(repeating:"c",count:64)
    private func payload(_ file:AdminCustomerImportFile,_ batch:UUID,_ state:String="READY",_ rows:[[String:Any]]?=nil) throws -> Data {
        let row:[String:Any]=["line":2,"issues":state=="BLOCKED" ? ["EXISTING_ID"] : [],
                             "customer":state=="REGISTERED" ? "cust_fixture" as Any : NSNull()]
        return try JSONSerialization.data(withJSONObject:["state":state,"batchId":batch.uuidString,"sourceSHA256":file.digest,
            "template":"CUSTOMERS_V1","reviewToken":state=="READY" ? token as Any : NSNull(),"rows":rows ?? [row]])
    }
    private func report(_ data:Data) throws -> AdminCustomerImportReport { try JSONDecoder().decode(AdminCustomerImportReport.self,from:data) }

    func testCustomerImportPreviewSendsOriginalBytesWithNoApprovalOrKey() async throws {
        let http=ImportCustomerTestClient(), file=try AdminCustomerImportFile(raw), id=UUID();http.response=try payload(file,id)
        let result=try await AdminCustomerDirectoryClient(apiClient:http).previewImport(file,origin:http.scope)
        XCTAssertEqual(result.batchId,id);let e=try XCTUnwrap(http.sent.first)
        XCTAssertEqual(e.method,.post);XCTAssertEqual(e.path,AdminCustomerDirectoryClient.importPreviewPath);XCTAssertNil(e.idempotencyKey);XCTAssertEqual(e.customerImportContext,http.scope)
        let body=try XCTUnwrap(JSONSerialization.jsonObject(with:XCTUnwrap(http.bodies.first)) as? [String:String])
        XCTAssertEqual(body,["template":"CUSTOMERS_V1","contentBase64":raw.base64EncodedString()])
        XCTAssertThrowsError(try AdminCustomerImportFile(Data(repeating:65,count:AdminCustomerImportFile.maxBytes+1)))
    }

    func testCustomerImportBindsApprovalToFileBatchRowsAndTheFrozenSession() async throws {
        let http=ImportCustomerTestClient(),file=try AdminCustomerImportFile(raw),id=UUID(),client=AdminCustomerDirectoryClient(apiClient:http)
        let review=try report(payload(file,id));http.response=try payload(file,id,"REGISTERED")
        let receipt=try await client.registerImport(file,review:review,origin:http.scope)
        XCTAssertEqual(receipt.rows.first?.customer,"cust_fixture");XCTAssertEqual(http.sent.last?.idempotencyKey,id.uuidString.lowercased())
        let body=try XCTUnwrap(JSONSerialization.jsonObject(with:XCTUnwrap(http.bodies.last)) as? [String:String])
        XCTAssertEqual(body["reviewToken"],token);XCTAssertEqual(body["confirmation"],"REGISTER_ALL_ROWS")
        http.response=try payload(file,UUID(),"REGISTERED")
        do { _=try await client.registerImport(file,review:review,origin:http.scope);XCTFail() } catch { XCTAssertTrue(error is CustomerImportFailure) }
        http.switchAfter=true;http.response=try payload(file,id)
        do { _=try await client.previewImport(file,origin:http.scope);XCTFail() } catch { XCTAssertTrue(error is APICommandError) }
        let before=http.sent.count
        do { _=try await client.registerImport(file,review:review,origin:http.scope);XCTFail() } catch { XCTAssertTrue(error is APICommandError) }
        XCTAssertEqual(http.sent.count,before)
    }

    func testCustomerImportRejectsContradictoryReportsAndEscapesExportedReferences() throws {
        let file=try AdminCustomerImportFile(raw),id=UUID()
        for (state,rows) in [("READY",[]),("BLOCKED",[["line":2,"issues":[],"customer":NSNull()]]),
            ("REGISTERED",[["line":2,"issues":[],"customer":NSNull()]]),
            ("READY",[["line":3,"issues":[],"customer":NSNull()],["line":2,"issues":[],"customer":NSNull()]])] as [(String,[[String:Any]])] {
            XCTAssertThrowsError(try report(payload(file,id,state,rows)).validate(file.digest))
        }
        let unsafe=try report(payload(file,id,"REGISTERED",[["line":2,"issues":[],"customer":"=formula"]]))
        XCTAssertTrue(unsafe.csv.contains("'=formula"));XCTAssertFalse(unsafe.csv.contains("Example"));XCTAssertTrue(unsafe.csv.contains(file.digest))
        XCTAssertThrowsError(try unsafe.validate(String(repeating:"0",count:64)))
    }

    func testCustomerImportRegistersOnlyAfterConfirmationAndRecoversAnAmbiguousReceipt() async throws {
        let model=AdminCustomerImportModel(), http=ImportCustomerTestClient(), file=try AdminCustomerImportFile(raw), id=UUID()
        let ready=try report(payload(file,id)),receipt=try report(payload(file,id,"REGISTERED"));var approvals=[UUID]()
        await model.preview(allowed:true,origin:http.scope,load:{self.raw}) { _,_ in ready }
        await model.register(confirmed:false,allowed:true,origin:http.scope) { _,_,_ in XCTFail();return receipt }
        XCTAssertEqual(model.report?.state,.ready)
        await model.register(confirmed:true,allowed:true,origin:http.scope) { _,r,_ in approvals.append(r.batchId);throw AppError.transport("offline") }
        XCTAssertTrue(model.ambiguous)
        await model.register(confirmed:true,allowed:true,origin:http.scope) { _,r,_ in approvals.append(r.batchId);return receipt }
        XCTAssertEqual(approvals,[id,id]);XCTAssertEqual(model.report?.state,.registered);XCTAssertFalse(model.ambiguous)
    }

    func testCustomerImportBlockedRowsAndStaleReviewsCannotBeRegistered() async throws {
        let model=AdminCustomerImportModel(), http=ImportCustomerTestClient(), file=try AdminCustomerImportFile(raw), id=UUID()
        let blocked=try report(payload(file,id,"BLOCKED")),ready=try report(payload(file,id))
        await model.preview(allowed:false,origin:http.scope,load:{XCTFail();return self.raw}) { _,_ in XCTFail();return ready }
        await model.preview(allowed:true,origin:http.scope,load:{self.raw}) { _,_ in blocked }
        await model.register(confirmed:true,allowed:true,origin:http.scope) { _,_,_ in XCTFail();return ready }
        XCTAssertEqual(model.report?.state,.blocked)
        await model.preview(allowed:true,origin:http.scope,load:{self.raw}) { _,_ in ready }
        await model.register(confirmed:true,allowed:true,origin:http.scope) { _,_,_ in throw CustomerImportFailure.rejected("CUSTOMER_IMPORT_REVIEW_CHANGED") }
        XCTAssertNil(model.report);XCTAssertFalse(model.ambiguous);XCTAssertNotNil(model.message)
    }

    #if canImport(UIKit)
    func testCustomerImportRealTransportValidatesHeadersRejectsApprovalOnPreviewAndHandlesConflicts() async throws {
        let host=UUID().uuidString.lowercased()+".invalid",cfg=URLSessionConfiguration.ephemeral
        cfg.protocolClasses=[RegistrationURLProtocol.self];let session=URLSession(configuration:cfg)
        defer { RegistrationURLProtocol.install(host,nil);session.invalidateAndCancel() }
        let tokens=SessionTokens(accessToken:"fixture",accessTokenExpiresAt:"2099-01-01T00:00:00Z",refreshToken:"r",refreshTokenExpiresAt:"2099-01-01T00:00:00Z",sessionId:"s",userId:"u",mustChangePassword:false)
        let env=AppEnvironment(baseURL:URL(string:"https://"+host)!,appName:"Nexo Admin",apiVersion:"v1",buildConfiguration:.debug)
        let net=DefaultAPIClient(environment:env,session:session,tokenStore:InMemoryAuthTokenStore(tokens:tokens),
            organizationSelectionStore:InMemoryOrganizationSelectionStore(selectedOrganizationId:"org"),tokenRefreshCoordinator:TokenRefreshCoordinator())
        let file=try AdminCustomerImportFile(raw),id=UUID(),ready=try payload(file,id),receipt=try payload(file,id,"REGISTERED")
        RegistrationURLProtocol.install(host) { req in
            XCTAssertEqual(req.httpMethod,"POST");XCTAssertEqual(req.value(forHTTPHeaderField:"X-Organization-Id"),"org")
            XCTAssertEqual(req.cachePolicy,.reloadIgnoringLocalCacheData)
            if req.url?.path==AdminCustomerDirectoryClient.importPreviewPath {
                XCTAssertNil(req.value(forHTTPHeaderField:"Idempotency-Key"));return (200,ready)
            }
            XCTAssertEqual(req.url?.path,AdminCustomerDirectoryClient.importRegisterPath)
            XCTAssertEqual(req.value(forHTTPHeaderField:"Idempotency-Key"),id.uuidString.lowercased());return (200,receipt)
        }
        let client=AdminCustomerDirectoryClient(apiClient:net),scope=try net.currentReadContext()
        let r=try await client.previewImport(file,origin:scope);_=try await client.registerImport(file,review:r,origin:scope)
        var malformed=APIEndpoint(path:AdminCustomerDirectoryClient.importPreviewPath,method:.post,requiresOrganization:true,idempotencyKey:id.uuidString)
        malformed.customerImportContext=scope
        do { let _:AdminCustomerImportReport=try await net.send(malformed,body:["x":"y"]);XCTFail() } catch { XCTAssertTrue(error is APICommandError) }
        RegistrationURLProtocol.install(host) { _ in (409,Data("{\"error\":\"CUSTOMER_IMPORT_REVIEW_CHANGED\"}".utf8)) }
        do { _=try await client.registerImport(file,review:r,origin:scope);XCTFail() } catch { XCTAssertTrue(error is CustomerImportFailure) }
    }
    #endif
    private func reversalPayload(_ batch: UUID,_ digest: String,_ state: String,_ entries: [(Int,String,String)],receipt: UUID? = nil) throws -> Data {
        try JSONSerialization.data(withJSONObject:["state":state,"batchId":batch.uuidString,"sourceSHA256":digest,
            "reviewToken":state=="ELIGIBLE" ? token as Any : NSNull(),"receiptId":receipt?.uuidString as Any,
            "rows":entries.map { ["line":$0.0,"customer":$0.1,"state":$0.2] as [String:Any] }])
    }

    func testCustomerReversalPreviewSendsOnlyBatchAndDigestInTheCurrentOrganisation() async throws {
        let http=ImportCustomerTestClient(),file=try AdminCustomerImportFile(raw),batch=UUID()
        http.response=try reversalPayload(batch,file.digest,"ELIGIBLE",[(2,"cust_one","ELIGIBLE")])
        let review=try await AdminCustomerDirectoryClient(apiClient:http).reviewImportReversal(batch:batch,digest:file.digest,origin:http.scope)
        XCTAssertEqual(review.state,.eligible);let endpoint=try XCTUnwrap(http.sent.first)
        XCTAssertEqual(endpoint.customerImportContext,http.scope);XCTAssertEqual(endpoint.path,AdminCustomerDirectoryClient.reversalPreviewPath)
        XCTAssertNil(endpoint.idempotencyKey)
        let body=try XCTUnwrap(JSONSerialization.jsonObject(with:XCTUnwrap(http.bodies.first)) as? [String:String])
        XCTAssertEqual(body,["batchId":batch.uuidString.lowercased(),"sourceSHA256":file.digest])
    }

    func testCustomerReversalApprovalBindsTheBatchRowsAndFrozenSession() async throws {
        let http=ImportCustomerTestClient(),client=AdminCustomerDirectoryClient(apiClient:http),batch=UUID(),id=UUID()
        let digest=try AdminCustomerImportFile(raw).digest
        http.response=try reversalPayload(batch,digest,"ELIGIBLE",[(2,"cust_one","ELIGIBLE")])
        let review=try await client.reviewImportReversal(batch:batch,digest:digest,origin:http.scope)
        http.response=try reversalPayload(batch,digest,"REVERSED",[(2,"cust_one","REVERSED")],receipt:id)
        let receipt=try await client.reverseImport(review,origin:http.scope)
        XCTAssertEqual(receipt.receiptId,id);XCTAssertEqual(http.sent.last?.idempotencyKey,batch.uuidString.lowercased())
        let body=try XCTUnwrap(JSONSerialization.jsonObject(with:XCTUnwrap(http.bodies.last)) as? [String:String])
        XCTAssertEqual(body,["batchId":batch.uuidString.lowercased(),"sourceSHA256":digest,"confirmation":"DEACTIVATE_ALL_IMPORTED_CUSTOMERS","reviewToken":token])
        http.response=try reversalPayload(batch,digest,"REVERSED",[(2,"cust_different","REVERSED")],receipt:id)
        do { _=try await client.reverseImport(review,origin:http.scope);XCTFail() } catch { XCTAssertTrue(error is CustomerImportFailure) }
        http.switchAfter=true
        do { _=try await client.reverseImport(review,origin:http.scope);XCTFail() } catch { XCTAssertTrue(error is APICommandError) }
    }

    func testCustomerReversalRejectsBlockedOrInconsistentReceiptsBeforeSending() async throws {
        let http=ImportCustomerTestClient(),batch=UUID(),file=try AdminCustomerImportFile(raw),client=AdminCustomerDirectoryClient(apiClient:http)
        for (state,rows,receipt) in [
            ("BLOCKED",[(2,"cust_one","ELIGIBLE")],nil as UUID?),
            ("ELIGIBLE",[(2,"cust_one","CHANGED")],nil),
            ("REVERSED",[(2,"cust_one","REVERSED")],nil),
            ("REVERSED",[(2,"cust_one","REVERSED"),(3,"cust_one","REVERSED")],UUID()),
            ("REVERSED",[(4,"cust_two","REVERSED"),(2,"cust_one","REVERSED")],UUID())
        ] {
            let report=try JSONDecoder().decode(AdminCustomerReversalReport.self,from:reversalPayload(batch,file.digest,state,rows,receipt:receipt))
            XCTAssertThrowsError(try report.validate(batch:batch,digest:file.digest))
        }
        http.response=try reversalPayload(batch,file.digest,"BLOCKED",[(2,"cust_one","IN_USE")])
        let blocked=try await client.reviewImportReversal(batch:batch,digest:file.digest,origin:http.scope)
        do { _=try await client.reverseImport(blocked,origin:http.scope);XCTFail() } catch { XCTAssertTrue(error is CustomerImportFailure) }
        XCTAssertEqual(http.sent.count,1)
    }

    func testCustomerReversalUpdatesTheOriginalReportOnlyForMatchingSourceRows() async throws {
        let http=ImportCustomerTestClient(),batch=UUID(),file=try AdminCustomerImportFile(raw)
        let model=AdminCustomerImportModel(),source=try report(payload(file,batch,"REGISTERED"))
        await model.preview(allowed:true,origin:http.scope,load:{ self.raw },read:{ _,_ in source })
        func reversed(_ ref: String) throws -> AdminCustomerReversalReport {
            try JSONDecoder().decode(AdminCustomerReversalReport.self,from:reversalPayload(batch,file.digest,"REVERSED",[(2,ref,"REVERSED")],receipt:UUID()))
        }
        model.acceptReversal(try reversed("cust_wrong"));XCTAssertEqual(model.report?.state,.registered)
        model.acceptReversal(try reversed("cust_fixture"));let result=try XCTUnwrap(model.report)
        try result.validate(file.digest);XCTAssertEqual(result.state,.reversed);XCTAssertTrue(result.csv.contains("REVERSED"));XCTAssertFalse(result.csv.contains("REGISTERED"))
    }

    #if canImport(UIKit)
    func testCustomerReversalRealTransportRestrictsPathsAndIdempotencyKeys() async throws {
        let host=UUID().uuidString.lowercased()+".invalid",cfg=URLSessionConfiguration.ephemeral
        cfg.protocolClasses=[RegistrationURLProtocol.self];let session=URLSession(configuration:cfg)
        defer { RegistrationURLProtocol.install(host,nil);session.invalidateAndCancel() }
        let tokens=SessionTokens(accessToken:"fixture",accessTokenExpiresAt:"2099-01-01T00:00:00Z",refreshToken:"r",refreshTokenExpiresAt:"2099-01-01T00:00:00Z",sessionId:"s",userId:"u",mustChangePassword:false)
        let env=AppEnvironment(baseURL:URL(string:"https://"+host)!,appName:"Nexo Admin",apiVersion:"v1",buildConfiguration:.debug)
        let net=DefaultAPIClient(environment:env,session:session,tokenStore:InMemoryAuthTokenStore(tokens:tokens),
            organizationSelectionStore:InMemoryOrganizationSelectionStore(selectedOrganizationId:"org"),tokenRefreshCoordinator:TokenRefreshCoordinator())
        let batch=UUID(),digest=try AdminCustomerImportFile(raw).digest
        let ready=try reversalPayload(batch,digest,"ELIGIBLE",[(2,"cust_one","ELIGIBLE")])
        let receipt=try reversalPayload(batch,digest,"REVERSED",[(2,"cust_one","REVERSED")],receipt:UUID())
        RegistrationURLProtocol.install(host) { req in
            XCTAssertEqual(req.httpMethod,"POST");XCTAssertEqual(req.value(forHTTPHeaderField:"X-Organization-Id"),"org")
            if req.url?.path==AdminCustomerDirectoryClient.reversalPreviewPath { XCTAssertNil(req.value(forHTTPHeaderField:"Idempotency-Key"));return (200,ready) }
            XCTAssertEqual(req.url?.path,AdminCustomerDirectoryClient.reverseImportPath)
            XCTAssertEqual(req.value(forHTTPHeaderField:"Idempotency-Key"),batch.uuidString.lowercased());return (200,receipt)
        }
        let client=AdminCustomerDirectoryClient(apiClient:net),scope=try net.currentReadContext()
        let r=try await client.reviewImportReversal(batch:batch,digest:digest,origin:scope);_=try await client.reverseImport(r,origin:scope)
        var invalid=APIEndpoint(path:AdminCustomerDirectoryClient.reverseImportPath,method:.post,requiresOrganization:true)
        invalid.customerImportContext=scope
        do { let _:AdminCustomerReversalReport=try await net.send(invalid,body:["x":"y"]);XCTFail() } catch { XCTAssertTrue(error is APICommandError) }
    }
    #endif

}
