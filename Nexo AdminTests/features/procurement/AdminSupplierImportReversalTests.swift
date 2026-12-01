import Foundation
import XCTest
@testable import Nexo_Admin

private final class ReversalFixture: @unchecked Sendable {
    static let origin = APICommandContext(organizationId:"org_a",userId:"user",sessionId:"session")
    let digest = String(repeating:"a",count:64)
    var current: APICommandContext? = origin
    var entries: [Int: SupplierImportReversalState] = [:]
    var reversed: [Int: UUID] = [:]
    var writes: [Int] = []
    var previews: [Int] = []
    var loseReply: Int?
    var changeSession = false
    func report() -> SupplierImportReport {
        let rows = (2...7).map { line -> SupplierImportRow in
            let receipt = SupplierImportReceipt(supplierId:"sup_\(line)",requestId:UUID(uuidString:String(format:"00000000-0000-4000-8000-%012d",line))!)
            return .init(line:line,name:"Private \(line)",findings:line==7 ? [.duplicateName] : [],matches:0,
                         registered:line < 6 ? receipt : nil,reversalId:reversed[line])
        }
        return .init(origin:Self.origin,sourceSHA256:digest,rows:rows)
    }
    func send(_ request: SupplierImportReversalRequest, _ origin: APICommandContext, _ operation: SupplierImportReversalOperation) throws -> SupplierImportReversalDecision {
        let line = request.source.line
        guard current == origin else { throw APICommandError.contextChanged }
        let state = reversed[line] != nil ? .reversed : (entries[line] ?? .eligible)
        var result = SupplierImportReversalDecision(supplierId:request.supplierId,registrationId:request.registrationId,
                                                  source:request.source,state:state,reversalId:reversed[line])
        if operation == .preview { previews.append(line); return result }
        guard state == .eligible || state == .reversed else { throw AppError.forbidden }
        writes.append(line)
        let id = reversed[line] ?? UUID()
        reversed[line] = id
        result = .init(supplierId:request.supplierId,registrationId:request.registrationId,source:request.source,state:.reversed,
            reversalId:id,requestId:id,idempotencyReplayed:state == .reversed,appliedVersion:2,appliedStatus:"INACTIVE")
        if changeSession { current = nil }
        if loseReply == line { loseReply = nil; throw AppError.transport("Lost reply") }
        return result
    }
    func preview(_ permissions: Set<String> = ["business.full_access"]) async throws -> SupplierImportReversalPlan {
        try await AdminSupplierImportReversal.preview(report(),origin:Self.origin,permissions:permissions,
            current:{self.current},perform:{try self.send($0,$1,$2)})
    }
    func apply(_ plan: SupplierImportReversalPlan, _ permissions: Set<String> = ["business.full_access"]) async throws -> SupplierImportReversalPlan {
        try await AdminSupplierImportReversal.apply(plan,origin:Self.origin,permissions:permissions,
            current:{self.current},perform:{try self.send($0,$1,$2)})
    }
}

private final class ReversalNetwork: APIClient, APIReadContextProviding, @unchecked Sendable {
    var requests: [APIEndpoint] = []
    var payloads: [Set<String>] = []
    var reply: [String:Any] = [:]
    var context = ReversalFixture.origin
    func currentReadContext() throws -> APICommandContext { context }
    func send<Response: Decodable & Sendable>(_ endpoint: APIEndpoint) async throws -> Response { throw AppError.forbidden }
    func send<Body: Encodable & Sendable,Response: Decodable & Sendable>(_ endpoint: APIEndpoint, body: Body) async throws -> Response {
        requests.append(endpoint)
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(body)) as! [String:Any]
        payloads.append(Set(json.keys))
        return try JSONDecoder().decode(Response.self,from:JSONSerialization.data(withJSONObject:reply))
    }
}

final class AdminSupplierImportReversalTests: XCTestCase {
    func testReversalPreviewClassifiesOnlyReceiptedRowsAndConfirmsEligibleRows() async throws {
        let f=ReversalFixture(); f.entries=[3:.changed,4:.inUse]
        let plan=try await f.preview()
        XCTAssertEqual(plan.eligibleCount,2); XCTAssertEqual(plan.protectedCount,2)
        XCTAssertEqual(f.previews,[2,3,4,5]); XCTAssertTrue(f.writes.isEmpty)
        let done=try await f.apply(plan)
        XCTAssertEqual(f.writes,[2,5]); XCTAssertEqual(done.rows.map(\.state),[.reversed,.changed,.inUse,.reversed])
        XCTAssertTrue(done.csv.contains(",4,IN_USE\r\n")); XCTAssertFalse(done.csv.contains("Private")); XCTAssertFalse(done.csv.contains("sup_"))
    }

    func testReversalCanResumeAfterAnUncertainResponseWithoutRepeatingARow() async throws {
        let f=ReversalFixture(); f.loseReply=3
        let plan=try await f.preview()
        do { _=try await f.apply(plan); XCTFail("Lost reply") }
        catch let stopped as AdminSupplierImportReversal.InterruptedRow { XCTAssertEqual(stopped.line,3) }
        XCTAssertEqual(f.writes,[2,3])
        let reopened=try await f.preview()
        XCTAssertEqual(reopened.rows.prefix(2).map(\.state),[.reversed,.reversed])
        let done=try await f.apply(reopened)
        XCTAssertEqual(f.writes,[2,3,4,5])
        XCTAssertEqual(done.eligibleCount,0); XCTAssertEqual(f.report().reversedCount,4)
    }

    func testReversalRequiresStatusPermissionAndStopsAtAChangedSessionOrUsedRow() async throws {
        let f=ReversalFixture()
        do { _=try await f.preview(["suppliers.view","suppliers.create"]); XCTFail("Permission required") } catch {}
        XCTAssertTrue(f.previews.isEmpty)
        let plan=try await f.preview()
        f.entries[3] = .inUse
        do { _=try await f.apply(plan); XCTFail("Late order") } catch {}
        XCTAssertEqual(f.writes,[2])
        let rest=try await f.preview()
        f.changeSession=true
        do { _=try await f.apply(rest); XCTFail("Changed session") } catch {}
        XCTAssertEqual(f.writes,[2,4])
        do { _=try await f.apply(rest); XCTFail("Old session") } catch {}
        XCTAssertEqual(f.writes,[2,4])
    }

    func testReversalReceiptIsBoundToTheCommandAndTheAppliedVersion() throws {
        let f=ReversalFixture(),id=UUID(),reverse=UUID()
        let source=SupplierImportSource(sha256:f.digest,line:2)
        let cmd=SupplierImportReversalRequest(source:source,registrationId:id,supplierId:"sup_test")
        var result=SupplierImportReversalDecision(supplierId:"sup_test",registrationId:id,source:source,state:.reversed,
                reversalId:reverse,requestId:reverse,idempotencyReplayed:false,appliedVersion:2,appliedStatus:"INACTIVE")
        XCTAssertNoThrow(try result.validate(cmd,operation:.apply))
        XCTAssertThrowsError(try result.validate(cmd,operation:.preview))
        result.appliedVersion=3
        XCTAssertThrowsError(try result.validate(cmd,operation:.apply))
        let other=SupplierImportReversalRequest(source:.init(sha256:f.digest,line:3),registrationId:id,supplierId:"sup_test")
        XCTAssertThrowsError(try result.validate(other,operation:.apply))
    }

    func testRegistrationPreviewReopensAReversedRowAndNeverOffersItForRegistration() async throws {
        let id=UUID(), undo=UUID(), ctx=ReversalFixture.origin
        let report=try await AdminSupplierImportPreview.run(Data("legalName\nPrivate".utf8),origin:ctx,permissions:["business.full_access"],
            current:{ctx},review:{ draft,_ in
                var r=AdminSupplierRegistrationReview(decision:.clear,matchCount:0,matches:[],reviewToken:nil)
                r.importStatus = .init(source:try XCTUnwrap(draft.importSource),state:.registered,supplierId:"sup_keep",requestId:id,reversalId:undo)
                return r
            })
        XCTAssertEqual(report.clearCount,0); XCTAssertEqual(report.reversedCount,1); XCTAssertEqual(report.registeredCount,0)
        XCTAssertTrue(report.csv.contains(",2,REVERSED,,0")); XCTAssertFalse(report.csv.contains(id.uuidString))
        _=try await AdminSupplierImportRegistration.apply(report,origin:ctx,permissions:["business.full_access"],
            current:{ctx},create:{_,_ in XCTFail("Recreated row"); throw AppError.forbidden},review:{_,_ in throw AppError.forbidden})
    }

    func testReversalClientBindsPreviewAndWriteToTheFrozenSessionAndOriginalReceipt() async throws {
        let net=ReversalNetwork(),ctx=ReversalFixture.origin
        let client=AdminSupplierDirectoryClient(apiClient:net), id=UUID(), undo=UUID()
        let src=SupplierImportSource(sha256:String(repeating:"a",count:64),line:4)
        let cmd=SupplierImportReversalRequest(source:src,registrationId:id,supplierId:"sup_abc")
        var object: [String:Any]=["source":["sha256":src.sha256,"line":4],"registrationId":id.uuidString,"supplierId":cmd.supplierId,"state":"ELIGIBLE"]
        net.reply=object
        _=try await client.importReversal(cmd,origin:ctx,operation:.preview)
        object.merge(["state":"REVERSED","reversalId":undo.uuidString,"requestId":undo.uuidString,"idempotencyReplayed":false,"appliedVersion":2,"appliedStatus":"INACTIVE"]){_,n in n}
        net.reply=["meta":object,"data":["id":cmd.supplierId,"version":2,"status":"INACTIVE"]]
        _=try await client.importReversal(cmd,origin:ctx,operation:.apply)
        XCTAssertTrue(net.requests[0].path.hasSuffix("/sup_abc/status/preview")); XCTAssertNil(net.requests[0].idempotencyKey)
        XCTAssertTrue(net.requests[1].path.hasSuffix("/sup_abc/status")); XCTAssertEqual(net.requests[1].idempotencyKey,id.uuidString.lowercased())
        XCTAssertEqual(net.requests[1].supplierChangeContext,ctx)
        XCTAssertEqual(net.payloads,[Set(["command","registrationId","source"]),Set(["command","registrationId","source"])])
        net.reply=["meta":object,"data":["id":cmd.supplierId,"version":2,"status":"ACTIVE"]]
        do { _=try await client.importReversal(cmd,origin:ctx,operation:.apply); XCTFail("Mismatched profile") } catch {}
        net.context = .init(organizationId:"org_b",userId:"user",sessionId:"other")
        do { _=try await client.importReversal(cmd,origin:ctx,operation:.apply); XCTFail("Stale origin") } catch {}
        XCTAssertEqual(net.requests.count,3)
    }
}
