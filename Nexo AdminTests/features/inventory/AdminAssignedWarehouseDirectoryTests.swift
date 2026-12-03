import XCTest
import Foundation
@testable import Nexo_Admin

private final class AssignedDirectoryHTTP: APIClient, APIReadContextProviding, @unchecked Sendable {
    let branch = "br+matriz"
    let origin = APICommandContext(organizationId: "org", userId: "u", sessionId: "s")
    var changed = false
    var deny = false
    var sent: [APIEndpoint] = []
    var responses: [[String:Any]] = []
    var duringRead: (() async -> Void)?

    func currentReadContext() throws -> APICommandContext { changed ? .init(organizationId:"otra",userId:"u",sessionId:"t") : origin }
    func row(_ code: String, id: String? = nil) -> [String:Any] {
        ["branchId":branch,"id":id ?? code,"code":code,"name":"Bodega " + code,"isDefault":false]
    }
    func page(_ rows: [[String:Any]] = [], next: String? = nil) -> [String:Any] {
        ["branchId":branch,"warehouses":rows,"nextCursor":next as Any]
    }
    func send<R: Decodable & Sendable>(_ endpoint: APIEndpoint) async throws -> R {
        sent.append(endpoint)
        if deny { throw AppError.forbidden }
        guard !responses.isEmpty else { throw APICommandError.invalidRequest }
        let data = try JSONSerialization.data(withJSONObject:responses.removeFirst())
        await duringRead?()
        return try JSONDecoder().decode(R.self,from:data)
    }
    func send<B: Encodable & Sendable,R: Decodable & Sendable>(_ endpoint: APIEndpoint, body: B) async throws -> R {
        XCTFail("Se intentó escribir desde el directorio personal")
        throw APICommandError.invalidRequest
    }
}

@MainActor final class AdminAssignedWarehouseDirectoryTests: XCTestCase {
    func testAssignedDirectoryAcceptsAnEmptyBranchAndUsesOnlyThePersonalRead() async throws {
        let http=AssignedDirectoryHTTP(), client=AdminWarehouseDirectoryClient(apiClient:http)
        http.responses=[http.page()]
        let model=AdminAssignedWarehouseDirectoryModel()
        await model.load(branch:http.branch,client:client,origin:http.origin)
        guard case .ready(let rows)=model.state else { return XCTFail("Falta la lista vacía") }
        XCTAssertTrue(rows.isEmpty)
        let request=try XCTUnwrap(http.sent.first)
        XCTAssertEqual(request.path,"/api/v1/business/inventory/warehouses/assigned")
        XCTAssertEqual(request.method,.get); XCTAssertEqual(request.readContext,http.origin); XCTAssertEqual(http.sent.count,1)
        XCTAssertEqual(request.queryItems.map(\.value),[http.branch,"100"])
        XCTAssertTrue(AdminWarehouseAccessClient.accepts(request,hasBody:false,matching:AdminWarehouseDirectoryClient.assignedPath))
        XCTAssertNil(request.idempotencyKey); XCTAssertTrue(request.headers.isEmpty)
    }

    func testAssignedDirectoryLoadsEveryPageInOrderAndKeepsBranchDirectoryIndependent() async throws {
        let http=AssignedDirectoryHTTP(), api=AdminWarehouseDirectoryClient(apiClient:http)
        let codes=(1...101).map { String(format:"W%03d",$0) }
        http.responses=[http.page(codes.prefix(100).map { http.row($0) },next:codes[99]),http.page([http.row(codes[100])])]
        let rows=try await api.all(branchId:http.branch,assignedTo:http.origin)
        XCTAssertEqual(rows.map(\.code),codes)
        XCTAssertEqual(http.sent.map(\.path),Array(repeating:AdminWarehouseDirectoryClient.assignedPath,count:2))
        XCTAssertEqual(http.sent.last?.queryItems.last,.init(name:"after",value:"W100"))
        http.responses=[["warehouses":[http.row("GEN")],"nextCursor":NSNull()]]
        let general=try await api.all(branchId:http.branch)
        XCTAssertEqual(general.map(\.code),["GEN"]); XCTAssertEqual(http.sent.last?.path,"/api/v1/business/inventory/warehouses")
    }

    func testAssignedDirectoryRejectsWrongScopesDuplicateIdsAndNonAdvancingCursors() async throws {
        let http=AssignedDirectoryHTTP(), api=AdminWarehouseDirectoryClient(apiClient:http)
        let badBranch=http.row("B").merging(["branchId":"otra"]) { _,v in v }
        let badPages:[[String:Any]]=[
            ["warehouses":[],"nextCursor":NSNull()], ["branchId":"otra","warehouses":[],"nextCursor":NSNull()],
            ["branchId":http.branch,"warehouses":[]],http.page([badBranch]),http.page([http.row("A")]),
            http.page([http.row("B"),http.row("C",id:"B")]),http.page([http.row("C"),http.row("B")]),
            http.page([http.row("B")],next:"B"),http.page([http.row("B"),http.row("C")],next:"D")
        ]
        for item in badPages {
            http.responses=[item]
            do { _=try await api.assignedPage(branchId:http.branch,after:"A",limit:2,origin:http.origin); XCTFail("Se aceptó una página inválida") }
            catch { }
        }
        let first=(1...100).map { http.row(String(format:"W%03d",$0)) }
        http.responses=[http.page(first,next:"W100"),http.page([http.row("W101",id:"W001")])]
        do { _=try await api.all(branchId:http.branch,assignedTo:http.origin); XCTFail("Se repitió una bodega entre páginas") }
        catch { }
    }

    func testAssignedDirectoryDiscardsRevokedInterruptedAndPreviousSessionResults() async throws {
        let http=AssignedDirectoryHTTP(), api=AdminWarehouseDirectoryClient(apiClient:http), model=AdminAssignedWarehouseDirectoryModel()
        http.responses=[http.page([http.row("A")])]
        await model.load(branch:http.branch,client:api,origin:http.origin)
        guard case .ready(let first)=model.state, first.count==1 else { return XCTFail("Falta la asignación vigente") }
        http.deny=true
        await model.load(branch:http.branch,client:api,origin:http.origin)
        guard case .denied=model.state else { return XCTFail("Quedaron filas después de perder el permiso") }
        http.deny=false; http.responses=[http.page([http.row("A")])]; http.duringRead={ await model.clear() }
        await model.load(branch:http.branch,client:api,origin:http.origin)
        guard case .loading=model.state else { return XCTFail("Una respuesta interrumpida repobló el directorio") }
        http.responses=[http.page()]; http.duringRead={ http.changed=true }
        do { _=try await api.all(branchId:http.branch,assignedTo:http.origin); XCTFail() }
        catch { XCTAssertEqual(error as? APICommandError,.contextChanged) }
        let count=http.sent.count
        do { _=try await api.assignedPage(branchId:http.branch,after:nil,limit:2,origin:http.origin); XCTFail() }
        catch { XCTAssertEqual(error as? APICommandError,.contextChanged) }
        XCTAssertEqual(http.sent.count,count)
    }

    func testAssignedDirectoryValidatesPaginationAndRejectsCallerSuppliedIdentityOrCommands() async throws {
        let http=AssignedDirectoryHTTP(), api=AdminWarehouseDirectoryClient(apiClient:http)
        for (branch,after,limit) in [(" ",nil,2),(http.branch,"lower",2),(http.branch,nil,201)] as [(String,String?,Int)] {
            do { _=try await api.assignedPage(branchId:branch,after:after,limit:limit,origin:http.origin); XCTFail() }
            catch { XCTAssertEqual(error as? APICommandError,.invalidRequest) }
        }
        XCTAssertTrue(http.sent.isEmpty)
        http.responses=[http.page()]
        _=try await api.assignedPage(branchId:http.branch,after:"A",limit:2,origin:http.origin)
        let valid=try XCTUnwrap(http.sent.first)
        let path=AdminWarehouseDirectoryClient.assignedPath
        XCTAssertFalse(AdminWarehouseAccessClient.accepts(valid,hasBody:true,matching:path))
        for change: (inout APIEndpoint) -> Void in [
            { $0.queryItems.append(.init(name:"actorId",value:"u")) }, { $0.queryItems.append(.init(name:"after",value:"B")) },
            { $0.branchId="another" }, { $0.readContext=nil }, { $0.headers=["X-User-Id":"u"] },
            { $0.warehouseCommandContext=http.origin }, { $0.idempotencyKey=UUID().uuidString }
        ] {
            var modified=valid; change(&modified)
            XCTAssertFalse(AdminWarehouseAccessClient.accepts(modified,hasBody:false,matching:path))
        }
    }

    #if canImport(UIKit)
    func testAssignedDirectoryUsesUncachedAuthenticatedURLSessionAndEscapesBranchId() async throws {
        let host=UUID().uuidString.lowercased()+".invalid", config=URLSessionConfiguration.ephemeral
        config.protocolClasses=[RegistrationURLProtocol.self]
        let session=URLSession(configuration:config)
        defer { RegistrationURLProtocol.install(host,nil); session.invalidateAndCancel() }
        let tokens=SessionTokens(accessToken:"fixture",accessTokenExpiresAt:"2099-01-01T00:00:00Z",refreshToken:"r",
            refreshTokenExpiresAt:"2099-01-01T00:00:00Z",sessionId:"s",userId:"u",mustChangePassword:false)
        let net=DefaultAPIClient(environment:.init(baseURL:try XCTUnwrap(URL(string:"https://"+host)),appName:"Admin",apiVersion:"v1",buildConfiguration:.debug),
            session:session,tokenStore:InMemoryAuthTokenStore(tokens:tokens),organizationSelectionStore:InMemoryOrganizationSelectionStore(selectedOrganizationId:"org"),
            tokenRefreshCoordinator:TokenRefreshCoordinator())
        let fixture=AssignedDirectoryHTTP(), data=try JSONSerialization.data(withJSONObject:fixture.page())
        RegistrationURLProtocol.install(host) { request in
            XCTAssertEqual(request.httpMethod,"GET"); XCTAssertNil(request.httpBody)
            XCTAssertEqual(request.value(forHTTPHeaderField:"Authorization"),"Bearer fixture")
            XCTAssertEqual(request.value(forHTTPHeaderField:"X-Organization-Id"),"org")
            XCTAssertNil(request.value(forHTTPHeaderField:"X-Branch-Id")); XCTAssertNil(request.value(forHTTPHeaderField:"Idempotency-Key"))
            XCTAssertEqual(request.cachePolicy,.reloadIgnoringLocalCacheData)
            XCTAssertEqual(request.url?.path,AdminWarehouseDirectoryClient.assignedPath)
            XCTAssertTrue(request.url?.absoluteString.contains("br%2Bmatriz") == true)
            return (200,data)
        }
        let page=try await AdminWarehouseDirectoryClient(apiClient:net).assignedPage(branchId:fixture.branch,after:nil,limit:1,origin:net.currentReadContext())
        XCTAssertEqual(page.branchId,fixture.branch); XCTAssertTrue(page.warehouses.isEmpty)
    }
    #endif
}
