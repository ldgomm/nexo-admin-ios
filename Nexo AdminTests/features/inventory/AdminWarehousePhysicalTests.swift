import XCTest
import Foundation
@testable import Nexo_Admin

private final class PhysicalHTTP: APIClient, APIInventoryContextProviding, @unchecked Sendable {
    let inventoryServerURL = URL(string:"https://warehouse.invalid")!
    let origin = APICommandContext(organizationId:"org",userId:"u",sessionId:"s")
    let choice = WarehouseDefaultSelection(branchId:"br+matriz",warehouseId:"wh+cocina")
    let token = String(repeating:"a",count:64)
    var switched=false, switchAfter=false, failReceipt=false, deny=false, conflict=false
    var state="ABSENT", current=["aisle":"","bin":""]
    var overrides:[String:Any]=[:], receipts:[String:Data]=[:]
    var afterRead: (@Sendable () async -> Void)?
    var sent:[(APIEndpoint,[String:String])]=[]
    var updates=0
    func currentReadContext() throws -> APICommandContext { switched ? .init(organizationId:"otra",userId:"u",sessionId:"t") : origin }
    var snapshot:[String:Any] {
        ["branchId":choice.branchId,"warehouseId":choice.warehouseId,"warehouseCode":"COC","warehouseName":"Cocina","state":state,"address":current]
    }
    func decode<R:Decodable>(_ obj:[String:Any]) throws -> R {
        try JSONDecoder().decode(R.self,from:JSONSerialization.data(withJSONObject:obj.merging(overrides) { _,rhs in rhs }))
    }
    func send<R:Decodable & Sendable>(_ e:APIEndpoint) async throws -> R {
        sent.append((e,[:])); if deny { throw AppError.forbidden }
        if switchAfter { switched=true }
        await afterRead?()
        return try decode(snapshot)
    }
    func send<B:Encodable & Sendable,R:Decodable & Sendable>(_ e:APIEndpoint,body:B) async throws -> R {
        let fields=try XCTUnwrap(JSONSerialization.jsonObject(with:JSONEncoder().encode(body)) as? [String:String])
        sent.append((e,fields)); if deny { throw AppError.forbidden }
        if switchAfter { switched=true }
        let proposed=["aisle":try XCTUnwrap(fields["aisle"]),"bin":try XCTUnwrap(fields["bin"])]
        if e.path==AdminWarehousePhysicalClient.previewPath {
            return try decode(["current":snapshot,"proposed":proposed,"reviewToken":state=="UNAVAILABLE" || current==proposed ? NSNull() as Any : token as Any])
        }
        guard e.path==AdminWarehousePhysicalClient.updatePath, let key=e.idempotencyKey else { throw APICommandError.invalidRequest }
        if conflict { throw WarehouseCommandFailure.conflict }
        if let data=receipts[key] { return try JSONDecoder().decode(R.self,from:data) }
        let previous=current; current=proposed; state="ACTIVE"; updates+=1
        let result:[String:Any]=["branchId":choice.branchId,"warehouseId":choice.warehouseId,"previous":previous,"applied":current,
                                 "requestId":key,"reviewToken":token]
        receipts[key]=try JSONSerialization.data(withJSONObject:result)
        if failReceipt { failReceipt=false; throw URLError(.networkConnectionLost) }
        return try decode(result)
    }
}

@MainActor final class AdminWarehousePhysicalTests: XCTestCase {
    private let target=WarehousePhysicalAddress(aisle:"Frío 2",bin:"07")
    private func journal() -> WarehouseCommandJournal {
        .init(directory:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true))
    }

    func testPhysicalLocationReadsOnlyTheSelectedWarehouseAndReviewsBeforeSending() async throws {
        let http=PhysicalHTTP(),model=AdminWarehousePhysicalModel(journal:journal()),client=AdminWarehousePhysicalClient(apiClient:http)
        let current=try await client.read(http.choice,origin:http.origin)
        XCTAssertEqual(current.address,.empty); XCTAssertEqual(current.state,.absent)
        let read=try XCTUnwrap(http.sent.first?.0)
        XCTAssertEqual(read.path,AdminWarehousePhysicalClient.readPath); XCTAssertEqual(read.readContext,http.origin)
        XCTAssertEqual(read.method,.get); XCTAssertEqual(read.queryItems.map(\.value),[http.choice.branchId,http.choice.warehouseId])
        await model.propose(http.choice,address:target,client:client,origin:http.origin)
        let preview=try XCTUnwrap(model.review)
        XCTAssertEqual(preview.current,current); XCTAssertEqual(preview.proposed,target)
        XCTAssertNil(http.sent.last?.0.idempotencyKey); XCTAssertEqual(http.updates,0)
        await model.confirm(client:client,origin:http.origin)
        let receipt=try XCTUnwrap(model.receipt)
        XCTAssertEqual(receipt.applied,target); XCTAssertEqual(receipt.previous,.empty)
        XCTAssertEqual(http.sent.last?.1["confirmation"],"SET_PHYSICAL_LOCATION")
        XCTAssertEqual(http.sent.last?.0.idempotencyKey,receipt.requestId.uuidString.lowercased())
        XCTAssertEqual(http.sent.last?.0.warehouseCommandContext,http.origin)
        await model.confirm(client:client,origin:http.origin); XCTAssertEqual(http.updates,1)
    }

    func testPhysicalLocationLeavesUnchangedAndUnavailableReviewsWithoutAConfirmation() async throws {
        let http=PhysicalHTTP(),client=AdminWarehousePhysicalClient(apiClient:http)
        for state in ["ACTIVE","UNAVAILABLE"] {
            http.state=state; http.current=state=="ACTIVE" ? ["aisle":target.aisle,"bin":target.bin] : ["aisle":"","bin":""]
            let review=try await client.preview(http.choice,address:target,origin:http.origin)
            XCTAssertNil(review.reviewToken)
            do { _=try await client.confirm(review,key:UUID(),origin:http.origin); XCTFail() }
            catch { XCTAssertEqual(error as? APICommandError,.invalidRequest) }
        }
        XCTAssertEqual(http.updates,0)
        let invalid=[WarehousePhysicalAddress.empty,.init(aisle:" A",bin:""),.init(aisle:"A\nB",bin:""),.init(aisle:String(repeating:"x",count:65),bin:"")]
        for address in invalid {
            do { _=try await client.preview(http.choice,address:address,origin:http.origin); XCTFail() }
            catch { XCTAssertEqual(error as? APICommandError,.invalidRequest) }
        }
        XCTAssertEqual(http.sent.count,2)
        XCTAssertTrue(WarehousePhysicalAddress(aisle:"",bin:"A-1").canPropose)
    }

    func testPhysicalLocationRejectsWrongScopeFieldsTokensAndUnrelatedReceipts() async throws {
        let http=PhysicalHTTP(),client=AdminWarehousePhysicalClient(apiClient:http)
        for fields:[String:Any] in [["branchId":"other"],["warehouseId":"other"],["state":"UNKNOWN"],
                                    ["address":["aisle":"x","bin":"y"]],["address":["aisle":""]]] {
            http.overrides=fields
            do { _=try await client.read(http.choice,origin:http.origin); XCTFail() } catch { }
        }
        for fields:[String:Any] in [["proposed":["aisle":"B","bin":""]],["reviewToken":NSNull()],["reviewToken":"bad"]] {
            http.overrides=fields
            do { _=try await client.preview(http.choice,address:target,origin:http.origin); XCTFail() } catch { }
        }
        http.overrides=[:]
        let review=try await client.preview(http.choice,address:target,origin:http.origin)
        for fields:[String:Any] in [["requestId":UUID().uuidString],["reviewToken":"other"],["warehouseId":"wrong"],
                                    ["applied":["aisle":"wrong","bin":""]],["previous":["aisle":"wrong","bin":""]]] {
            http.overrides=fields
            do { _=try await client.confirm(review,key:UUID(),origin:http.origin); XCTFail() } catch { }
        }
    }

    func testPhysicalLocationPinsSessionDeniesReadsAndClearsRejectedReviews() async throws {
        let http=PhysicalHTTP(),client=AdminWarehousePhysicalClient(apiClient:http),model=AdminWarehousePhysicalModel(journal:journal())
        http.deny=true
        do { _=try await client.read(http.choice,origin:http.origin); XCTFail() } catch { XCTAssertEqual(error as? AppError,.forbidden) }
        http.deny=false; http.switchAfter=true
        for _ in 0..<2 {
            do { _=try await client.read(http.choice,origin:http.origin); XCTFail() }
            catch { XCTAssertEqual(error as? APICommandError,.contextChanged) }
        }
        XCTAssertEqual(http.sent.count,2)
        http.switchAfter=false; http.switched=false
        await model.propose(http.choice,address:target,client:client,origin:http.origin)
        http.conflict=true; await model.confirm(client:client,origin:http.origin)
        XCTAssertNil(model.review); XCTAssertNil(model.receipt); XCTAssertFalse(model.uncertain); XCTAssertEqual(http.updates,0)
    }

    func testPhysicalLocationRestoresOnlyConfirmedRequestsAndRetriesTheSamePayload() async throws {
        let http=PhysicalHTTP(),client=AdminWarehousePhysicalClient(apiClient:http),store=journal()
        let first=AdminWarehousePhysicalModel(journal:store)
        await first.propose(http.choice,address:target,client:client,origin:http.origin)
        let unconfirmed=AdminWarehousePhysicalModel(journal:store)
        unconfirmed.restore(http.choice.branchId,client:client,origin:http.origin); XCTAssertNil(unconfirmed.review)
        http.failReceipt=true; await first.confirm(client:client,origin:http.origin); XCTAssertTrue(first.uncertain)
        let recovered=AdminWarehousePhysicalModel(journal:store)
        recovered.restore("other-branch",client:client,origin:http.origin); XCTAssertNil(recovered.review)
        recovered.restore(http.choice.branchId,client:client,origin:http.origin)
        XCTAssertEqual(recovered.review?.proposed,target); XCTAssertTrue(recovered.uncertain)
        let original=try XCTUnwrap(http.sent.last)
        await recovered.confirm(client:client,origin:http.origin)
        XCTAssertEqual(recovered.receipt?.applied,target); XCTAssertEqual(recovered.receipt?.previous,.empty)
        XCTAssertEqual(original.0.idempotencyKey,http.sent.last?.0.idempotencyKey); XCTAssertEqual(original.1,http.sent.last?.1)
        XCTAssertEqual(http.updates,1)
        let clean=AdminWarehousePhysicalModel(journal:store)
        clean.restore(http.choice.branchId,client:client,origin:http.origin); XCTAssertNil(clean.review)
    }

    #if canImport(UIKit)
    func testPhysicalLocationUsesScopedUncachedNetworkTransportAndAnExplicitConfirmation() async throws {
        let host=UUID().uuidString.lowercased()+".invalid", config=URLSessionConfiguration.ephemeral
        config.protocolClasses=[RegistrationURLProtocol.self]
        let session=URLSession(configuration:config)
        defer { RegistrationURLProtocol.install(host,nil); session.invalidateAndCancel() }
        let tokens=SessionTokens(accessToken:"fixture",accessTokenExpiresAt:"2099-01-01T00:00:00Z",refreshToken:"r",
            refreshTokenExpiresAt:"2099-01-01T00:00:00Z",sessionId:"s",userId:"u",mustChangePassword:false)
        let net=DefaultAPIClient(environment:.init(baseURL:try XCTUnwrap(URL(string:"https://"+host)),appName:"Admin",apiVersion:"v1",buildConfiguration:.debug),
            session:session,tokenStore:InMemoryAuthTokenStore(tokens:tokens),organizationSelectionStore:InMemoryOrganizationSelectionStore(selectedOrganizationId:"org"),
            tokenRefreshCoordinator:TokenRefreshCoordinator())
        let client=AdminWarehousePhysicalClient(apiClient:net),origin=try net.currentReadContext(),fixture=PhysicalHTTP(),key=UUID()
        let address=["aisle":"Frío 2","bin":"07"]
        let current=try JSONSerialization.data(withJSONObject:fixture.snapshot)
        let preview=try JSONSerialization.data(withJSONObject:["current":fixture.snapshot,"proposed":address,"reviewToken":fixture.token])
        let receipt=try JSONSerialization.data(withJSONObject:["branchId":fixture.choice.branchId,"warehouseId":fixture.choice.warehouseId,
            "previous":fixture.current,"applied":address,"requestId":key.uuidString,"reviewToken":fixture.token])
        RegistrationURLProtocol.install(host) { request in
            XCTAssertEqual(request.value(forHTTPHeaderField:"Authorization"),"Bearer fixture")
            XCTAssertEqual(request.value(forHTTPHeaderField:"X-Organization-Id"),"org"); XCTAssertNil(request.value(forHTTPHeaderField:"X-Branch-Id"))
            XCTAssertEqual(request.cachePolicy,.reloadIgnoringLocalCacheData)
            switch request.url?.path {
            case AdminWarehousePhysicalClient.readPath:
                XCTAssertEqual(request.httpMethod,"GET"); XCTAssertTrue(request.url?.absoluteString.contains("br%2Bmatriz") == true)
                XCTAssertNil(request.value(forHTTPHeaderField:"Idempotency-Key")); return (200,current)
            case AdminWarehousePhysicalClient.previewPath:
                XCTAssertEqual(request.httpMethod,"POST"); XCTAssertNil(request.value(forHTTPHeaderField:"Idempotency-Key")); return (200,preview)
            case AdminWarehousePhysicalClient.updatePath:
                XCTAssertEqual(request.httpMethod,"POST"); XCTAssertEqual(request.value(forHTTPHeaderField:"Idempotency-Key"),key.uuidString.lowercased())
                return (200,receipt)
            default: XCTFail("Ruta inesperada"); return (404,Data())
            }
        }
        _=try await client.read(fixture.choice,origin:origin)
        let review=try await client.preview(fixture.choice,address:target,origin:origin)
        let saved=try await client.confirm(review,key:key,origin:origin); XCTAssertEqual(saved.applied,target)
    }
    #endif
}

@MainActor final class AdminAssignedWarehouseLocationTests: XCTestCase {
    func testAssignedLocationUsesOnlyThePersonalReadRouteAndTheSelectedPair() async throws {
        let http=PhysicalHTTP(), reader=WarehousePhysicalReader(apiClient:http,access:.assignment)
        let row=try await reader.read(http.choice,origin:http.origin)
        XCTAssertEqual(row.selection,http.choice)
        let request=try XCTUnwrap(http.sent.first?.0)
        XCTAssertEqual(request.path,"/api/v1/business/inventory/warehouses/physical-location")
        XCTAssertTrue(AdminWarehouseAccessClient.accepts(request,hasBody:false,matching:WarehousePhysicalReader.assignedPath))
        XCTAssertEqual(request.queryItems.map(\.value),[http.choice.branchId,http.choice.warehouseId])
        XCTAssertEqual(request.readContext,http.origin); XCTAssertNil(request.warehouseCommandContext)
        XCTAssertEqual(http.sent.count,1); XCTAssertEqual(http.updates,0)
    }

    func testAssignedLocationCannotAddAnActorGrantOrCommandToTheRead() async throws {
        let http=PhysicalHTTP(), reader=WarehousePhysicalReader(apiClient:http,access:.assignment)
        _ = try await reader.read(http.choice,origin:http.origin)
        let valid=try XCTUnwrap(http.sent.first?.0)
        XCTAssertFalse(AdminWarehouseAccessClient.accepts(valid,hasBody:true,matching:reader.path))
        for mutate: (inout APIEndpoint) -> Void in [
            { $0.queryItems.append(.init(name:"actorId",value:"someone")) },
            { $0.queryItems.append(.init(name:"locationId",value:"area")) },
            { $0.warehouseCommandContext=http.origin }, { $0.idempotencyKey=UUID().uuidString },
            { $0.requiresAuth = false }, { $0.readContext=nil }, { $0.headers=["X-Branch-Id":"other"] }
        ] {
            var modified=valid; mutate(&modified)
            XCTAssertFalse(AdminWarehouseAccessClient.accepts(modified,hasBody:false,matching:reader.path))
        }
        let model=AdminAssignedWarehouseLocationModel()
        await model.load(http.choice,reader:.init(apiClient:http,access:.administration),origin:http.origin)
        guard case .denied=model.state else { return XCTFail("Se usó la ruta administrativa en la consulta personal") }
        XCTAssertEqual(http.sent.count,1)
    }

    func testAssignedLocationValidatesTheOriginAndClearsMismatchedWarehouseData() async throws {
        let http=PhysicalHTTP(), reader=WarehousePhysicalReader(apiClient:http,access:.assignment)
        let model=AdminAssignedWarehouseLocationModel()
        http.switchAfter=true
        for _ in 0..<2 {
            do { _=try await reader.read(http.choice,origin:http.origin); XCTFail("Se aceptó otra sesión") }
            catch { XCTAssertEqual(error as? APICommandError,.contextChanged) }
        }
        XCTAssertEqual(http.sent.count,1)
        http.switchAfter=false; http.switched=false
        for fields:[String:Any] in [["branchId":"other"],["warehouseId":"other"],["state":"UNAVAILABLE","address":["aisle":"X","bin":"Y"]]] {
            http.overrides=fields
            await model.load(http.choice,reader:reader,origin:http.origin)
            guard case .failed=model.state else { return XCTFail("Se mostró una ficha incompatible") }
        }
    }

    func testAssignedLocationRefetchesOnRevocationAndDiscardsAnInterruptedResponse() async throws {
        let http=PhysicalHTTP(), reader=WarehousePhysicalReader(apiClient:http,access:.assignment)
        let model=AdminAssignedWarehouseLocationModel()
        http.state="ACTIVE"; http.current=["aisle":"A","bin":"1"]
        await model.load(http.choice,reader:reader,origin:http.origin)
        guard case .ready(let row)=model.state else { return XCTFail("Falta la ubicación autorizada") }
        XCTAssertEqual(row.address.aisle,"A")
        http.deny=true
        await model.load(http.choice,reader:reader,origin:http.origin)
        guard case .denied=model.state else { return XCTFail("Quedó información en pantalla tras perder el permiso") }
        http.deny=false; http.afterRead = { await model.clear() }
        await model.load(http.choice,reader:reader,origin:http.origin)
        guard case .loading=model.state else { return XCTFail("Una consulta anterior restauró la ficha") }
        XCTAssertEqual(http.updates,0)
    }

    func testAssignedLocationDistinguishesMissingAndUnavailableMetadataFromDeniedAccess() async throws {
        let http=PhysicalHTTP(), reader=WarehousePhysicalReader(apiClient:http,access:.assignment)
        let model=AdminAssignedWarehouseLocationModel()
        for state in ["ABSENT","UNAVAILABLE"] {
            http.state=state
            await model.load(http.choice,reader:reader,origin:http.origin)
            guard case .ready(let row)=model.state else { return XCTFail("No se mostró el estado de la ficha") }
            XCTAssertEqual(row.state.rawValue,state); XCTAssertEqual(row.address,.empty)
        }
        do { _=try await reader.read(.init(branchId:" ",warehouseId:"W"),origin:http.origin); XCTFail() }
        catch { XCTAssertEqual(error as? APICommandError,.invalidRequest) }
        XCTAssertEqual(http.sent.count,2)
    }

    #if canImport(UIKit)
    func testAssignedLocationUsesAuthenticatedUncachedTransportWithoutAWriteOrActorHeader() async throws {
        let host=UUID().uuidString.lowercased()+".invalid", config=URLSessionConfiguration.ephemeral
        config.protocolClasses=[RegistrationURLProtocol.self]
        let session=URLSession(configuration:config)
        defer { RegistrationURLProtocol.install(host,nil); session.invalidateAndCancel() }
        let tokens=SessionTokens(accessToken:"fixture",accessTokenExpiresAt:"2099-01-01T00:00:00Z",refreshToken:"r",
            refreshTokenExpiresAt:"2099-01-01T00:00:00Z",sessionId:"s",userId:"u",mustChangePassword:false)
        let net=DefaultAPIClient(environment:.init(baseURL:try XCTUnwrap(URL(string:"https://"+host)),appName:"Admin",apiVersion:"v1",buildConfiguration:.debug),
            session:session,tokenStore:InMemoryAuthTokenStore(tokens:tokens),organizationSelectionStore:InMemoryOrganizationSelectionStore(selectedOrganizationId:"org"),
            tokenRefreshCoordinator:TokenRefreshCoordinator())
        let fixture=PhysicalHTTP(), reader=WarehousePhysicalReader(apiClient:net,access:.assignment)
        let data=try JSONSerialization.data(withJSONObject:fixture.snapshot)
        RegistrationURLProtocol.install(host) { request in
            XCTAssertEqual(request.httpMethod,"GET"); XCTAssertNil(request.httpBody)
            XCTAssertEqual(request.value(forHTTPHeaderField:"Authorization"),"Bearer fixture")
            XCTAssertEqual(request.value(forHTTPHeaderField:"X-Organization-Id"),"org")
            for header in ["X-Branch-Id","X-Actor-Id","Idempotency-Key"] { XCTAssertNil(request.value(forHTTPHeaderField:header)) }
            XCTAssertEqual(request.url?.path,WarehousePhysicalReader.assignedPath)
            XCTAssertEqual(request.cachePolicy,.reloadIgnoringLocalCacheData)
            XCTAssertTrue(request.url?.absoluteString.contains("br%2Bmatriz") == true)
            XCTAssertTrue(request.url?.absoluteString.contains("wh%2Bcocina") == true)
            return (200,data)
        }
        let row=try await reader.read(fixture.choice,origin:try net.currentReadContext())
        XCTAssertEqual(row.selection,fixture.choice)
    }
    #endif
}

extension AdminAssignedWarehouseLocationTests {
    private func assignment(_ http: PhysicalHTTP, until: String = "2026-02-01T09:00:20.245678Z") -> [String:Any] {
        let rows: [[String:Any]] = [
            ["operation":"RECEIVE","validUntil":NSNull()],
            ["operation":"PACK","validUntil":until]
        ]
        return ["organizationId":"org","readOnly":true,"asOf":"2026-02-01T09:00:00.123456Z",
                "location":http.snapshot,"operations":rows]
    }

    func testPersonalHandlingUsesOnlyTheAssignedRouteAndSubtractsElapsedTime() async throws {
        let http = PhysicalHTTP(), reader = WarehousePhysicalReader(apiClient:http,access:.assignment)
        http.overrides = assignment(http)
        let report = try await reader.assignedOperations(http.choice, origin:http.origin)
        XCTAssertEqual(report.operations.map(\.operation),[.receive,.pack])
        XCTAssertNil(report.operations[0].validUntil)
        XCTAssertEqual(try report.refreshAfter(http.choice, origin:http.origin, elapsed:3),17.122222,accuracy:0.000001)
        XCTAssertThrowsError(try report.refreshAfter(http.choice, origin:http.origin, elapsed:21))
        let request = try XCTUnwrap(http.sent.first?.0)
        XCTAssertEqual(request.path,"/api/v1/business/inventory/warehouses/assigned/operations")
        XCTAssertTrue(AdminWarehouseAccessClient.accepts(request,hasBody:false,matching:WarehousePhysicalReader.operationsPath))
        XCTAssertEqual(request.queryItems.map(\.value),[http.choice.branchId,http.choice.warehouseId])
        XCTAssertEqual(request.readContext,http.origin)
        XCTAssertEqual(http.sent.count,1)
        XCTAssertEqual(http.updates,0)
    }

    func testPersonalHandlingRejectsInvalidDatesLocationsOperationsAndOrganisations() async throws {
        let http = PhysicalHTTP(), reader = WarehousePhysicalReader(apiClient:http,access:.assignment)
        let one: [String:Any] = ["operation":"PICK","validUntil":NSNull()]
        for delta: [String:Any] in [
            ["organizationId":"other"], ["readOnly":false], ["asOf":"2026-02-29T09:00:00.123456Z"],
            ["location":http.snapshot.merging(["warehouseId":"other"]) { _,value in value }],
            ["location":http.snapshot.merging(["branchId":"other"]) { _,value in value }],
            ["operations":[]], ["operations":[one,one]],
            ["operations":[["operation":"RETURN"]]],
            ["operations":[["operation":"TRANSPORT_COST","validUntil":NSNull()]]],
            ["operations":[["operation":"UNKNOWN","validUntil":NSNull()]]],
            ["operations":[one,["operation":"RECEIVE","validUntil":NSNull()]]],
            ["operations":[["operation":"PICK","validUntil":"2026-02-01T09:00:00.123456Z"]]],
            ["operations":[["operation":"PICK","validUntil":"2026-02-01T08:59:59.123456Z"]]],
            ["operations":[["operation":"PICK","validUntil":"2026-02-01T10:00:00+01:00"]]]
        ] {
            http.overrides = assignment(http).merging(delta) { _,rhs in rhs }
            do {
                _ = try await reader.assignedOperations(http.choice, origin:http.origin)
                XCTFail("Se aceptó una asignación inválida")
            } catch {}
        }
        XCTAssertEqual(http.updates,0)
    }

    func testPersonalHandlingPinsContextAndRejectsAdministrativeReaders() async throws {
        let http = PhysicalHTTP(), reader = WarehousePhysicalReader(apiClient:http,access:.assignment)
        http.overrides = assignment(http)
        let administrative = WarehousePhysicalReader(apiClient:http,access:.administration)
        do {
            _ = try await administrative.assignedOperations(http.choice,origin:http.origin)
            XCTFail("Ruta de administración")
        } catch {}
        XCTAssertTrue(http.sent.isEmpty)
        http.switchAfter = true
        do {
            _ = try await reader.assignedOperations(http.choice,origin:http.origin)
            XCTFail("Cambio de sesión")
        } catch APICommandError.contextChanged {}
        XCTAssertEqual(http.sent.count,1)
    }

    func testPersonalHandlingClearsResponsibilitiesOnRevocationAndInterruptedRefresh() async throws {
        let http = PhysicalHTTP(), reader = WarehousePhysicalReader(apiClient:http,access:.assignment)
        let model = AdminAssignedWarehouseLocationModel()
        http.overrides = assignment(http,until:"2027-01-01T00:00:00.000000Z")
        let report = try await reader.assignedOperations(http.choice,origin:http.origin)
        XCTAssertEqual(try report.refreshAfter(http.choice,origin:http.origin,elapsed:1.5),58.5)
        await model.load(http.choice,reader:reader,origin:http.origin,includeOperations:true)
        XCTAssertEqual(model.operations.map(\.operation),[.receive,.pack])
        http.deny = true
        await model.load(http.choice,reader:reader,origin:http.origin,includeOperations:true)
        guard case .denied = model.state else { return XCTFail("Revocación") }
        XCTAssertTrue(model.operations.isEmpty)
        http.deny = false
        http.afterRead = { await model.clear() }
        await model.load(http.choice,reader:reader,origin:http.origin,includeOperations:true)
        guard case .loading = model.state else { return XCTFail("Solicitud anterior") }
        XCTAssertTrue(model.operations.isEmpty)
    }

    func testPersonalHandlingAutomaticallyRefreshesAtTheFirstExpiry() async throws {
        let http = PhysicalHTTP(), reader = WarehousePhysicalReader(apiClient:http,access:.assignment)
        let model = AdminAssignedWarehouseLocationModel()
        http.overrides = assignment(http,until:"2026-02-01T09:00:00.523456Z")
        await model.load(http.choice,reader:reader,origin:http.origin,includeOperations:true)
        XCTAssertEqual(model.operations.count,2)
        http.deny = true
        let timeout = ContinuousClock.now.advanced(by:.seconds(4))
        while !model.operations.isEmpty && ContinuousClock.now < timeout {
            try await Task.sleep(for:.milliseconds(20))
        }
        guard case .denied = model.state else { return XCTFail("No se volvió a validar la asignación") }
        XCTAssertTrue(model.operations.isEmpty)
        XCTAssertEqual(http.sent.count,2)
        XCTAssertEqual(http.updates,0)
    }

    #if DEBUG
    func testPersonalHandlingUsesAuthenticatedUncachedTransportWithoutImpersonation() async throws {
        let host=UUID().uuidString.lowercased()+".invalid", config=URLSessionConfiguration.ephemeral
        config.protocolClasses=[RegistrationURLProtocol.self]
        let session=URLSession(configuration:config)
        defer { RegistrationURLProtocol.install(host,nil); session.invalidateAndCancel() }
        let tokens=SessionTokens(accessToken:"fixture",accessTokenExpiresAt:"2099-01-01T00:00:00Z",refreshToken:"r",
            refreshTokenExpiresAt:"2099-01-01T00:00:00Z",sessionId:"s",userId:"u",mustChangePassword:false)
        let net=DefaultAPIClient(environment:.init(baseURL:try XCTUnwrap(URL(string:"https://"+host)),appName:"Admin",apiVersion:"v1",buildConfiguration:.debug),
            session:session,tokenStore:InMemoryAuthTokenStore(tokens:tokens),organizationSelectionStore:InMemoryOrganizationSelectionStore(selectedOrganizationId:"org"),
            tokenRefreshCoordinator:TokenRefreshCoordinator())
        let fixture=PhysicalHTTP(), reader=WarehousePhysicalReader(apiClient:net,access:.assignment)
        let data=try JSONSerialization.data(withJSONObject:assignment(fixture))
        RegistrationURLProtocol.install(host) { request in
            XCTAssertEqual(request.httpMethod,"GET"); XCTAssertNil(request.httpBody)
            XCTAssertEqual(request.value(forHTTPHeaderField:"Authorization"),"Bearer fixture")
            XCTAssertEqual(request.value(forHTTPHeaderField:"X-Organization-Id"),"org")
            for header in ["X-Branch-Id","X-Actor-Id","Idempotency-Key"] { XCTAssertNil(request.value(forHTTPHeaderField:header)) }
            XCTAssertEqual(request.url?.path,WarehousePhysicalReader.operationsPath)
            XCTAssertEqual(request.cachePolicy,.reloadIgnoringLocalCacheData)
            XCTAssertTrue(request.url?.absoluteString.contains("br%2Bmatriz") == true)
            XCTAssertTrue(request.url?.absoluteString.contains("wh%2Bcocina") == true)
            return (200,data)
        }
        let row=try await reader.assignedOperations(fixture.choice,origin:try net.currentReadContext())
        XCTAssertEqual(row.location.selection,fixture.choice)
    }
    #endif
}
