import Foundation
import XCTest
@testable import Nexo_Admin

private final class ImportApplyDirectory: @unchecked Sendable {
    static let scope = APICommandContext(organizationId: "org_a", userId: "operator", sessionId: "session")
    var origin: APICommandContext? = scope
    var stored: [String: (String,SupplierImportReceipt)] = [:]
    var creates: [Int] = []
    var namesForReview = Set<String>()
    var loseReply: Int?
    var switchOnCreate = false
    var wrongReceipt = false
    var missingAcknowledgement = false
    var directoryReads = 0

    func inspect(_ draft: AdminSupplierWriteInput, _ frozen: APICommandContext) throws -> AdminSupplierRegistrationReview {
        guard origin == frozen, let source = draft.importSource else { throw APICommandError.contextChanged }
        var result = AdminSupplierRegistrationReview(decision: .clear, matchCount: 0, matches: [], reviewToken: nil)
        var status = SupplierImportStatus(source: source, state: .available)
        if let (original,receipt) = stored[source.commandKey] {
            status = original == draft.legalName
                ? .init(source:source, state:.registered, supplierId:receipt.supplierId, requestId:receipt.requestId)
                : .init(source:source, state:.sourceConflict)
        } else if namesForReview.contains(draft.legalName) {
            result = .init(decision:.reviewName, matchCount:1, matches:[.init(id:"sup_other",name:"Existing")],reviewToken:String(repeating:"a",count:64))
        }
        if !missingAcknowledgement { result.importStatus = status }
        return result
    }

    func submit(_ draft: AdminSupplierWriteInput, _ frozen: APICommandContext) throws -> SupplierImportReceipt {
        guard origin == frozen, let source = draft.importSource else { throw APICommandError.contextChanged }
        creates.append(source.line)
        if namesForReview.contains(draft.legalName) { throw AdminSupplierRegistrationError.nameReview }
        let key = source.commandKey
        let receipt = stored[key]?.1 ?? .init(supplierId:"sup_line_\(source.line)",requestId:UUID())
        stored[key] = (draft.legalName,receipt)
        if switchOnCreate { origin = nil }
        if loseReply == source.line { loseReply = nil; throw AppError.transport("Lost reply") }
        return wrongReceipt ? .init(supplierId:"sup_different",requestId:UUID()) : receipt
    }

    func preview(_ csv: String) async throws -> SupplierImportReport {
        try await AdminSupplierImportPreview.run(Data(csv.utf8), origin:Self.scope, permissions:["business.full_access"],
            current:{ self.origin },review:{ try self.inspect($0,$1) })
    }

    func apply(_ report: SupplierImportReport, permissions: Set<String> = ["business.full_access"]) async throws -> SupplierImportReport {
        try await AdminSupplierImportRegistration.apply(report, origin:Self.scope, permissions:permissions, current:{ self.origin },
            create:{ try self.submit($0,$1) },review:{ try self.inspect($0,$1) })
    }
}

extension ImportApplyDirectory: AdminSupplierRepository {
    func supplierReadContext() throws -> APICommandContext? { origin }
    func reviewSupplier(_ input: AdminSupplierWriteInput, origin: APICommandContext) async throws -> AdminSupplierRegistrationReview {
        try inspect(input, origin)
    }
    func registerImportRow(_ input: AdminSupplierWriteInput, origin: APICommandContext) async throws -> SupplierImportReceipt {
        try submit(input, origin)
    }
    func listSuppliers(query: AdminSupplierListQuery) async throws -> AdminSupplierPage {
        directoryReads += 1
        return .init(suppliers: [], nextCursor: nil, hasMore: false)
    }
    func getSupplier(id: String) async throws -> AdminSupplier { throw AppError.forbidden }
    func createSupplier(_ input: AdminSupplierWriteInput) async throws -> AdminSupplierMutationResult { throw AppError.forbidden }
    func updateSupplier(id: String, input: AdminSupplierWriteInput) async throws -> AdminSupplierMutationResult { throw AppError.forbidden }
    func changeSupplierStatus(id: String, input: AdminSupplierStatusInput) async throws -> AdminSupplierMutationResult { throw AppError.forbidden }
}

final class AdminSupplierImportApplyTests: XCTestCase {
    func testImportSourceKeyIsStableAcrossLanguagesAndPreservesLine() {
        let source = SupplierImportSource(sha256: String(repeating:"a",count:64),line:2)
        XCTAssertEqual(source.commandKey,"1d5db448-adad-860c-9f04-1099e3d28b01")
        XCTAssertNotEqual(source.commandKey,SupplierImportSource(sha256:source.sha256,line:3).commandKey)
        XCTAssertNotEqual(source.commandKey,SupplierImportSource(sha256:String(repeating:"b",count:64),line:2).commandKey)
    }

    @MainActor
    func testImportRegistrationWritesOnlyClearRowsAndExportsRedactedReceipts() async throws {
        let f = ImportApplyDirectory()
        f.namesForReview = ["Existing"]
        let csv = "legalName\nFirst\nExisting\nRepeated\nRepeated\nLast\n"
        let preview = try await f.preview(csv)
        XCTAssertEqual(preview.clearCount,2)
        XCTAssertTrue(f.creates.isEmpty)
        let viewModel = AdminSupplierViewModel(repository: f, permissions: ["business.full_access"])
        let result = try await viewModel.registerClearSupplierRows(preview, origin: ImportApplyDirectory.scope)
        XCTAssertEqual(f.directoryReads, 1)
        XCTAssertEqual(f.creates,[2,6])
        XCTAssertEqual(result.registeredCount,2)
        XCTAssertEqual(result.reviewCount,3)
        XCTAssertEqual(result.clearCount,0)
        XCTAssertTrue(result.csv.contains(",2,REGISTERED,,0\r\n"))
        XCTAssertFalse(result.csv.contains("sup_line"))
        XCTAssertFalse(result.csv.contains("First"))
        XCTAssertTrue(result.rows.allSatisfy { $0.draft == nil })
        let again = try await f.preview(csv)
        _ = try await f.apply(again)
        XCTAssertEqual(f.creates,[2,6])
    }

    @MainActor
    func testImportRegistrationRecoversLostResponseBeforeContinuingTheSameFile() async throws {
        let f = ImportApplyDirectory()
        let csv = "legalName\nA\nB\nC"
        f.loseReply = 3
        let first = try await f.preview(csv)
        let viewModel = AdminSupplierViewModel(repository: f, permissions: ["business.full_access"])
        do { _ = try await viewModel.registerClearSupplierRows(first, origin: ImportApplyDirectory.scope); XCTFail("Expected interrupted registration") } catch {}
        XCTAssertEqual(f.directoryReads, 1)
        XCTAssertEqual(f.creates,[2,3])
        let reopened = try await f.preview(csv)
        XCTAssertEqual(reopened.registeredCount,2)
        let finished = try await f.apply(reopened)
        XCTAssertEqual(f.creates,[2,3,4])
        XCTAssertEqual(finished.registeredCount,3)
    }

    func testImportRegistrationStopsWhenAnEligibleSupplierAcquiresAMatch() async throws {
        let f = ImportApplyDirectory()
        let csv = "legalName\nA\nB\nC"
        let preview = try await f.preview(csv)
        f.namesForReview = ["B"]
        do { _ = try await f.apply(preview); XCTFail("Expected review") } catch {}
        XCTAssertEqual(f.stored.count,1)
        let fresh = try await f.preview(csv)
        XCTAssertEqual(fresh.rows[1].findings,[.registeredName])
        let finished = try await f.apply(fresh)
        XCTAssertEqual(finished.registeredCount,2)
        XCTAssertEqual(finished.reviewCount,1)
    }

    func testImportRegistrationRechecksPermissionSessionAndPostWriteReceipt() async throws {
        let f = ImportApplyDirectory()
        let report = try await f.preview("legalName\nA\nB")
        do { _ = try await f.apply(report,permissions:["suppliers.view"]); XCTFail("Permission gate") } catch {}
        f.origin = nil
        do { _ = try await f.apply(report); XCTFail("Scope gate") } catch {}
        XCTAssertTrue(f.creates.isEmpty)
        f.origin = ImportApplyDirectory.scope
        f.switchOnCreate = true
        do { _ = try await f.apply(report); XCTFail("Late session change") } catch {}
        XCTAssertEqual(f.creates,[2])
        f.origin = ImportApplyDirectory.scope
        f.switchOnCreate = false
        f.wrongReceipt = true
        let next = try await f.preview("legalName\nA\nB")
        do { _ = try await f.apply(next); XCTFail("Wrong receipt") } catch {}
        XCTAssertEqual(f.creates,[2,3])
    }

    func testImportRegistrationRejectsMissingAcknowledgementAndDifferentSource() async throws {
        let f = ImportApplyDirectory()
        f.missingAcknowledgement = true
        do { _ = try await f.preview("legalName\nA"); XCTFail("Missing source acknowledgement") } catch {}
        let s = SupplierImportSource(sha256:String(repeating:"a",count:64),line:2)
        var review = AdminSupplierRegistrationReview(decision:.clear,matchCount:0,matches:[],reviewToken:nil)
        review.importStatus = .init(source:s,state:.registered,supplierId:"sup_bad\n",requestId:UUID())
        XCTAssertThrowsError(try review.status(for:s))
        review.importStatus = .init(source:s,state:.sourceConflict)
        XCTAssertThrowsError(try review.status(for:.init(sha256:s.sha256,line:3)))
        XCTAssertNil(try review.status(for:s).receipt)
        XCTAssertTrue(f.creates.isEmpty)
    }
}
