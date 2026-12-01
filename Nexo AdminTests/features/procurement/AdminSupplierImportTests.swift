import Foundation
import XCTest
@testable import Nexo_Admin

private final class SupplierImportSpy: @unchecked Sendable {
    static let origin = APICommandContext(organizationId: "org_a", userId: "operator", sessionId: "s1")
    var current: APICommandContext? = origin
    var calls: [AdminSupplierWriteInput] = []
    var changeAfterRead = false
    var failAfterFirst = false
    var response: (AdminSupplierWriteInput) throws -> AdminSupplierRegistrationReview = { _ in
        .init(decision: .clear, matchCount: 0, matches: [], reviewToken: nil)
    }

    func acknowledged(_ input: AdminSupplierWriteInput) throws -> AdminSupplierRegistrationReview {
        var decision = try response(input)
        if let source = input.importSource { decision.importStatus = .init(source: source, state: .available) }
        return decision
    }

    func run(_ bytes: Data, permissions: Set<String> = ["business.full_access"]) async throws -> SupplierImportReport {
        try await AdminSupplierImportPreview.run(bytes, origin: Self.origin, permissions: permissions, current: { self.current }) { input, frozen in
            XCTAssertEqual(frozen, Self.origin)
            self.calls.append(input)
            if self.changeAfterRead { self.current = nil }
            if self.failAfterFirst && self.calls.count == 2 { throw AppError.transport("offline") }
            return try self.acknowledged(input)
        }
    }
}

private final class SupplierImportNetworkSpy: APIClient, APIReadContextProviding, @unchecked Sendable {
    var origin = SupplierImportSpy.origin
    var endpoints: [APIEndpoint] = []
    func currentReadContext() throws -> APICommandContext { origin }
    func send<Response: Decodable & Sendable>(_ endpoint: APIEndpoint) async throws -> Response {
        XCTFail("Unexpected GET"); throw AppError.forbidden
    }
    func send<Body: Encodable & Sendable, Response: Decodable & Sendable>(_ endpoint: APIEndpoint, body: Body) async throws -> Response {
        endpoints.append(endpoint)
        let json = #"{"decision":"CLEAR","matchCount":0,"matches":[],"reviewToken":null}"#
        return try JSONDecoder().decode(Response.self, from: Data(json.utf8))
    }
}

final class AdminSupplierImportTests: XCTestCase {
    private func bytes(_ text: String) -> Data { Data(text.utf8) }

    func testSupplierCSVReadsBOMSemicolonQuotedFieldsAndPhysicalLines() throws {
        let csv = try AdminSupplierImportCSV(bytes("\u{feff}tradeName;legalName\r\n\"A;B\";\"Café \"\"Sol\"\"\r\nLtda.\"\r\n\r\n;Mercado\r\n"))
        XCTAssertEqual(csv.header, ["tradeName","legalName"])
        XCTAssertEqual(csv.rows.map(\.line), [2,5])
        XCTAssertEqual(csv.rows.map(\.fields), [["A;B","Café \"Sol\"\r\nLtda."],["","Mercado"]])
    }

    func testSupplierCSVRejectsUnknownRepeatedAndIncompleteHeaders() throws {
        for text in ["legalName,email\nA,B", "legalName,legalName\nA,B", "legalName,identificationType\nA,RUC",
                     "tradeName\nA", "legalName;identificationNumber\nA;0"] {
            XCTAssertThrowsError(try AdminSupplierImportCSV(bytes(text))) { XCTAssertEqual($0 as? SupplierImportFileError,.header) }
        }
        XCTAssertThrowsError(try AdminSupplierImportCSV(bytes("legalName\n\n"))) { XCTAssertEqual($0 as? SupplierImportFileError,.noRows) }
    }

    func testSupplierCSVRejectsBrokenQuotingBeforeAnyRequest() async {
        let spy = SupplierImportSpy()
        for bad in ["\"unfinished", "\"closed\"junk", "bad\"quote"] {
            do { _ = try await spy.run(bytes("legalName\nGood\n"+bad)); XCTFail("Expected invalid file") }
            catch { XCTAssertEqual(error as? SupplierImportFileError,.quoting(3)) }
        }
        XCTAssertTrue(spy.calls.isEmpty)
    }

    func testSupplierCSVEnforcesByteEncodingAndRecordLimits() throws {
        XCTAssertThrowsError(try AdminSupplierImportCSV(Data(repeating: 65, count: AdminSupplierImportCSV.maxBytes + 1))) {
            XCTAssertEqual($0 as? SupplierImportFileError,.size)
        }
        for data in [Data([0xff]), Data([65,0,66])] {
            XCTAssertThrowsError(try AdminSupplierImportCSV(data)) { XCTAssertEqual($0 as? SupplierImportFileError,.encoding) }
        }
        let full = "legalName\n" + String(repeating: "A\n", count: 200)
        XCTAssertEqual(try AdminSupplierImportCSV(bytes(full)).rows.count,200)
        XCTAssertThrowsError(try AdminSupplierImportCSV(bytes(full + "Z"))) { XCTAssertEqual($0 as? SupplierImportFileError,.rowLimit) }
    }

    func testSupplierPreviewMarksBothSidesOfNameAndIdentityMatches() async throws {
        let spy = SupplierImportSpy()
        let file = AdminSupplierImportCSV.template + "Café,TIENDA   SUR,PASSPORT,AB-01\nTienda Sur,,PASSPORT,ab01\nOther,Other,OTHER,AB01\n"
        let report = try await spy.run(bytes(file))
        XCTAssertEqual(report.rows.map(\.findings), [[.duplicateIdentity,.duplicateName],[.duplicateIdentity,.duplicateName],[]])
        XCTAssertEqual(spy.calls.map(\.legalName),["Other"])
        XCTAssertEqual(report.clearCount,1)
        let numbers = AdminSupplierImportCSV.template + "First,,PASSPORT,X²1\nSecond,,PASSPORT,X1\n"
        let again = try await spy.run(bytes(numbers))
        XCTAssertEqual(again.rows.map(\.findings),[[.duplicateIdentity],[.duplicateIdentity]])
    }

    func testSupplierPreviewIncludesUsableKeysFromAnInvalidRow() async throws {
        let spy = SupplierImportSpy()
        let file = AdminSupplierImportCSV.template + ",,PASSPORT,00-3\nValid,,PASSPORT,003\n,,UNKNOWN,x\nshort,row\n"
        let report = try await spy.run(bytes(file))
        XCTAssertEqual(report.rows.map(\.findings), [[.legalName,.duplicateIdentity],[.duplicateIdentity],[.legalName,.identification],[.columnCount]])
        XCTAssertTrue(spy.calls.isEmpty)
    }

    func testSupplierPreviewUsesDirectoryDecisionsAndRedactsTheRowReport() async throws {
        let spy = SupplierImportSpy()
        spy.response = { row in
            switch row.legalName {
            case "Private Name": return .init(decision: .reviewName,matchCount: 1,matches: [.init(id: "sup_A",name:"Private Match")],reviewToken:String(repeating:"a",count:64))
            case "Secret": return .init(decision: .identityConflict,matchCount: 0,matches: [],reviewToken: nil)
            default: return .init(decision: .clear,matchCount: 0,matches: [],reviewToken: nil)
            }
        }
        let file = AdminSupplierImportCSV.template + "Private Name,,,\nSecret,,OTHER,0007\n=FORMULA(),,,\n"
        let report = try await spy.run(bytes(file))
        XCTAssertEqual(report.rows.map(\.findings), [[.registeredName],[.registeredIdentity],[]])
        XCTAssertEqual(report.rows.map(\.matches),[1,0,0])
        XCTAssertEqual(spy.calls[1].identificationNumber,"0007")
        XCTAssertTrue(spy.calls.allSatisfy { $0.idempotencyKey.isEmpty })
        for privateValue in ["Private", "Secret", "0007", "sup_A", "FORMULA"] { XCTAssertFalse(report.csv.contains(privateValue)) }
        XCTAssertTrue(report.csv.contains(",2,REVIEW,REGISTERED_NAME,1\r\n"))
    }

    func testSupplierPreviewRetainsExactFingerprintAndSourceLine() async throws {
        let spy = SupplierImportSpy()
        let report = try await spy.run(bytes("legalName\nSample\n"))
        XCTAssertEqual(report.sourceSHA256,"86e4509727c9c6af0fcd75f17d6fd9c3f5037d70a4c39a6fc74fb2ec19ebd3e2")
        XCTAssertTrue(report.csv.hasSuffix(report.sourceSHA256 + ",2,CLEAR,,0\r\n"))
        let crlf = try await spy.run(bytes("legalName\r\nSample\r\n"))
        XCTAssertNotEqual(report.sourceSHA256,crlf.sourceSHA256)
    }

    func testSupplierPreviewWithholdsIdentificationWithoutSensitivePermission() async throws {
        let spy = SupplierImportSpy()
        let report = try await spy.run(bytes(AdminSupplierImportCSV.template + "A,,PASSPORT,P1\n"), permissions: ["suppliers.create","suppliers.view"])
        XCTAssertEqual(report.rows.first?.findings,[.identityUnchecked])
        XCTAssertEqual(report.clearCount,0)
        XCTAssertNil(spy.calls.first?.identificationType)
        XCTAssertEqual(spy.calls.first?.identificationNumber,"")
    }

    func testSupplierPreviewChecksViewCreateAndFrozenSessionBeforeReview() async {
        let spy = SupplierImportSpy()
        for permissions: Set<String> in [[], ["suppliers.view"], ["suppliers.create"]] {
            do { _ = try await spy.run(bytes("legalName\nA"), permissions: permissions); XCTFail("Expected permission refusal") } catch {}
        }
        spy.current = .init(organizationId: "org_b", userId: "operator", sessionId: "s2")
        do { _ = try await spy.run(bytes("legalName\nA")); XCTFail("Expected changed session") } catch {}
        XCTAssertTrue(spy.calls.isEmpty)
    }

    func testSupplierPreviewDropsPartialReportOnScopeChangeOrTransportFailure() async {
        for change in [true,false] {
            let spy = SupplierImportSpy()
            spy.changeAfterRead = change
            spy.failAfterFirst = !change
            do { _ = try await spy.run(bytes("legalName\nA\nB\nC")); XCTFail("Unexpected partial report") } catch {}
            XCTAssertEqual(spy.calls.count,change ? 1 : 2)
        }
    }

    func testSupplierPreviewKeepsInvalidDraftOnItsRowAndRejectsMalformedResponse() async throws {
        let spy = SupplierImportSpy()
        spy.response = { input in
            if input.legalName == "A" { throw AdminSupplierRegistrationError.invalidDraft }
            return .init(decision: .clear, matchCount: 0,matches: [],reviewToken: nil)
        }
        let report = try await spy.run(bytes("legalName\nA\nB"))
        XCTAssertEqual(report.rows.map(\.findings),[[.invalidDraft],[]])
        spy.response = { _ in .init(decision:.reviewName, matchCount: 1,matches: [],reviewToken: nil) }
        do { _ = try await spy.run(bytes("legalName\nC")); XCTFail("Malformed decision") }
        catch AdminSupplierRegistrationError.invalidResponse {}
    }

    func testSupplierPreviewClientBindsRequestToOriginalSessionAndPreviewRoute() async throws {
        let spy = SupplierImportSpy()
        _ = try await spy.run(bytes("legalName\nExample"))
        let draft = try XCTUnwrap(spy.calls.first).toDTO()
        let network = SupplierImportNetworkSpy()
        let client = AdminSupplierDirectoryClient(apiClient: network)
        let original = network.origin
        _ = try await client.review(draft, origin: original)
        let endpoint = try XCTUnwrap(network.endpoints.first)
        XCTAssertEqual(endpoint.path,AdminProcurementRoutes.suppliers + "/preview")
        XCTAssertEqual(endpoint.supplierRegistrationContext,original)
        XCTAssertNil(endpoint.idempotencyKey)
        XCTAssertTrue(endpoint.headers.isEmpty)
        network.origin = .init(organizationId: "org_a", userId: "operator", sessionId: "new")
        do { _ = try await client.review(draft, origin: original); XCTFail("Stale session") } catch {}
        XCTAssertEqual(network.endpoints.count,1)
    }

    @MainActor
    func testSupplierImportScreenUsesTheScopedReviewAndEnforcesCreatePermission() async throws {
        let spy = SupplierImportSpy()
        let allowed = AdminSupplierViewModel(repository: spy, permissions: ["business.full_access"])
        let frozen = try allowed.supplierImportOrigin()
        let report = try await allowed.previewSupplierCSV(Data("legalName\nSample".utf8), origin: frozen)
        XCTAssertEqual(report.clearCount,1)
        XCTAssertEqual(spy.calls.map(\.legalName),["Sample"])
        let denied = AdminSupplierViewModel(repository: spy, permissions: ["suppliers.view"])
        XCTAssertThrowsError(try denied.supplierImportOrigin())
        do { _ = try await denied.previewSupplierCSV(Data("legalName\nOther".utf8), origin: frozen); XCTFail("View-only access") } catch {}
        spy.current = nil
        XCTAssertThrowsError(try allowed.supplierImportOrigin())
        XCTAssertEqual(spy.calls.count,1)
    }
}

extension SupplierImportSpy: AdminSupplierRepository {
    func supplierReadContext() throws -> APICommandContext? { current }
    func reviewSupplier(_ input: AdminSupplierWriteInput, origin: APICommandContext) async throws -> AdminSupplierRegistrationReview {
        XCTAssertEqual(origin,Self.origin)
        calls.append(input)
        return try acknowledged(input)
    }
    func getSupplier(id: String) async throws -> AdminSupplier { throw AppError.forbidden }
    func listSuppliers(query: AdminSupplierListQuery) async throws -> AdminSupplierPage { throw AppError.forbidden }
    func createSupplier(_ input: AdminSupplierWriteInput) async throws -> AdminSupplierMutationResult { throw AppError.forbidden }
    func updateSupplier(id: String, input: AdminSupplierWriteInput) async throws -> AdminSupplierMutationResult { throw AppError.forbidden }
    func changeSupplierStatus(id: String, input: AdminSupplierStatusInput) async throws -> AdminSupplierMutationResult { throw AppError.forbidden }
}
