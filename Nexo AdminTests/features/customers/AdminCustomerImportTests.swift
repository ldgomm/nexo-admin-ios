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
}
