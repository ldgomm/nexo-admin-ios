//
//  AdminSupplierStatementViewModelTests.swift
//  Nexo AdminTests
//
//  Created by José Ruiz on 29/7/26.
//
//  27R.N — Supplier context, canonical pagination and backend CSV export.
//

import Foundation
import XCTest
@testable import Nexo_Admin

@MainActor
class AdminSupplierStatementViewModelTests: XCTestCase {
    func testInitialSupplierCreatesExactContextAndNormalizedQuery() async {
        let repository = AdminProcurementTestRepository()
        repository.supplierStatementResults = [
            .success(statement(
                opening: "10.00",
                lines: [line(id: "stmt_1", charge: "100.00", credit: "0.00", running: "110.00")],
                closing: "110.00"
            ))
        ]
        let supplier = AdminSupplier.fixture()
        let viewModel = makeViewModel(repository, supplier: supplier)
        viewModel.branchId = " br_1 "
        viewModel.currency = " usd "
        viewModel.from = " 2026-07-01 "
        viewModel.to = " 2026-07-31 "
        viewModel.asOf = " 2026-07-31 "

        await viewModel.refresh()

        XCTAssertEqual(viewModel.selectedSupplierId, "sup_1")
        XCTAssertEqual(viewModel.selectedSupplierName, "Proveedor Uno")
        XCTAssertEqual(viewModel.openingBalance?.amount, Decimal(string: "10.00"))
        XCTAssertEqual(viewModel.closingBalance?.amount, Decimal(string: "110.00"))
        let query = repository.supplierStatementQueries.first
        XCTAssertEqual(query?.supplierId, "sup_1")
        XCTAssertEqual(query?.branchId, "br_1")
        XCTAssertEqual(query?.currency, "USD")
        XCTAssertEqual(query?.from, "2026-07-01")
        XCTAssertEqual(query?.to, "2026-07-31")
        XCTAssertEqual(query?.asOf, "2026-07-31")
        XCTAssertEqual(query?.limit, 100)
        XCTAssertNil(query?.cursor)
    }

    func testPaginationRequiresCanonicalBalanceContinuityAndUsesBackendCursor() async throws {
        let repository = AdminProcurementTestRepository()
        repository.supplierStatementResults = [
            .success(statement(
                opening: "0.00",
                lines: [line(id: "stmt_1", charge: "100.00", credit: "0.00", running: "100.00")],
                closing: "100.00",
                nextCursor: "cursor_2",
                hasMore: true
            )),
            .success(statement(
                opening: "100.00",
                lines: [line(
                    id: "stmt_2",
                    sourceType: .paymentAllocation,
                    charge: "0.00",
                    credit: "30.00",
                    running: "70.00"
                )],
                closing: "70.00"
            ))
        ]
        let viewModel = makeViewModel(repository)
        configureCanonicalStatementContext(viewModel)

        await viewModel.refresh()
        let first = try XCTUnwrap(viewModel.lines.first)
        await viewModel.loadNextPageIfNeeded(currentLine: first)

        XCTAssertEqual(viewModel.lines.map(\.id), ["stmt_1", "stmt_2"])
        XCTAssertEqual(viewModel.openingBalance?.amount, Decimal(string: "0.00"))
        XCTAssertEqual(viewModel.closingBalance?.amount, Decimal(string: "70.00"))
        XCTAssertEqual(repository.supplierStatementQueries.last?.cursor, "cursor_2")
        XCTAssertFalse(viewModel.hasMore)
        XCTAssertNil(viewModel.errorMessage)
    }

    func testDiscontinuousSecondPageStopsWithoutMixingLines() async throws {
        let repository = AdminProcurementTestRepository()
        repository.supplierStatementResults = [
            .success(statement(
                opening: "0.00",
                lines: [line(id: "stmt_1", charge: "100.00", credit: "0.00", running: "100.00")],
                closing: "100.00",
                nextCursor: "cursor_2",
                hasMore: true
            )),
            .success(statement(
                opening: "99.00",
                lines: [line(id: "stmt_2", charge: "1.00", credit: "0.00", running: "100.00")],
                closing: "100.00"
            ))
        ]
        let viewModel = makeViewModel(repository)
        configureCanonicalStatementContext(viewModel)

        await viewModel.refresh()
        let first = try XCTUnwrap(viewModel.lines.first)
        await viewModel.loadNextPageIfNeeded(currentLine: first)

        XCTAssertEqual(viewModel.lines.map(\.id), ["stmt_1"])
        XCTAssertEqual(viewModel.closingBalance?.amount, Decimal(string: "100.00"))
        XCTAssertNotNil(viewModel.errorMessage)
    }

    func testFailedRefreshAfterFilterChangeClearsPreviouslyLoadedStatement() async {
        let repository = AdminProcurementTestRepository()
        repository.supplierStatementResults = [
            .success(statement(
                opening: "0.00",
                lines: [line(id: "stmt_1", charge: "100.00", credit: "0.00", running: "100.00")],
                closing: "100.00"
            )),
            .failure(AppError.transport("fallo controlado"))
        ]
        let viewModel = makeViewModel(repository)
        configureCanonicalStatementContext(viewModel)

        await viewModel.refresh()
        XCTAssertEqual(viewModel.lines.map(\.id), ["stmt_1"])

        viewModel.from = "2026-07-02"
        await viewModel.refresh()

        XCTAssertTrue(viewModel.lines.isEmpty)
        XCTAssertNil(viewModel.openingBalance)
        XCTAssertNil(viewModel.closingBalance)
        XCTAssertNotNil(viewModel.errorMessage)
    }

    func testBranchContextMismatchIsRejectedWithoutPublishingRows() async {
        let repository = AdminProcurementTestRepository()
        repository.supplierStatementResults = [
            .success(AdminSupplierStatement(
                supplierId: "sup_1",
                branchId: "br_wrong",
                currency: "USD",
                from: nil,
                to: nil,
                asOf: "2026-07-31",
                openingBalance: money("0.00"),
                lines: [line(id: "stmt_1", charge: "10.00", credit: "0.00", running: "10.00")],
                closingBalance: money("10.00"),
                nextCursor: nil,
                hasMore: false
            ))
        ]
        let viewModel = makeViewModel(repository)
        viewModel.branchId = "br_1"
        viewModel.asOf = "2026-07-31"

        await viewModel.refresh()

        XCTAssertTrue(viewModel.lines.isEmpty)
        XCTAssertNil(viewModel.closingBalance)
        XCTAssertNotNil(viewModel.errorMessage)
    }

    func testCSVExportUsesCurrentFiltersAndServerFileOnlyWithBothPermissions() async {
        let repository = AdminProcurementTestRepository()
        let viewModel = makeViewModel(
            repository,
            permissions: [
                PermissionCatalog.supplierStatementsView,
                PermissionCatalog.supplierStatementsExport
            ]
        )
        viewModel.from = "2026-07-01"
        viewModel.to = "2026-07-31"
        viewModel.asOf = "2026-07-31"

        await viewModel.exportCSV()

        XCTAssertEqual(repository.supplierStatementDownloadQueries.count, 1)
        XCTAssertEqual(repository.supplierStatementDownloadQueries.first?.cursor, nil)
        XCTAssertEqual(repository.supplierStatementDownloadQueries.first?.limit, 100)
        XCTAssertEqual(viewModel.downloadedFile?.exportType, "supplier_statement")
        XCTAssertEqual(viewModel.downloadedFile?.exportVersion, "27R.J.v1")
        XCTAssertNil(viewModel.errorMessage)

        let deniedRepository = AdminProcurementTestRepository()
        let denied = makeViewModel(
            deniedRepository,
            permissions: [PermissionCatalog.supplierStatementsView]
        )
        await denied.exportCSV()
        XCTAssertTrue(deniedRepository.supplierStatementDownloadQueries.isEmpty)
        XCTAssertNotNil(denied.errorMessage)
    }

    func testOperationalExportUsesValidatedBackendCatalogAndExactReportType() async throws {
        let repository = AdminProcurementTestRepository()
        repository.operationalReportDownloadResult = .success(.fixture(
            exportType: "purchases_by_supplier",
            exportVersion: "27R.L.v1",
            fileName: "nexo_purchases_by_supplier.csv"
        ))
        let viewModel = AdminProcurementExportsViewModel(
            repository: repository,
            permissions: [
                PermissionCatalog.reportsDashboardView,
                PermissionCatalog.reportsExport
            ]
        )

        await viewModel.refreshCatalog()
        let report = try XCTUnwrap(
            viewModel.reports.first(where: { $0.reportType == "purchases_by_supplier" })
        )
        viewModel.currency = " usd "
        viewModel.from = "2026-07-01"
        viewModel.to = "2026-07-31"
        await viewModel.export(report)

        XCTAssertEqual(viewModel.reports.count, 9)
        XCTAssertEqual(repository.operationalReportDownloadQueries.first?.reportType, "purchases_by_supplier")
        XCTAssertEqual(repository.operationalReportDownloadQueries.first?.currency, "USD")
        XCTAssertEqual(viewModel.downloadedFile?.exportVersion, "27R.L.v1")
        XCTAssertNil(viewModel.errorMessage)
    }

    private func configureCanonicalStatementContext(
        _ viewModel: AdminSupplierStatementViewModel
    ) {
        viewModel.branchId = "br_1"
        viewModel.from = "2026-07-01"
        viewModel.to = "2026-07-31"
        viewModel.asOf = "2026-07-31"
    }

    private func makeViewModel(
        _ repository: AdminProcurementTestRepository,
        permissions: Set<String> = [
            PermissionCatalog.supplierStatementsView,
            PermissionCatalog.suppliersView,
            PermissionCatalog.procurementAuditView
        ],
        supplier: AdminSupplier = .fixture()
    ) -> AdminSupplierStatementViewModel {
        AdminSupplierStatementViewModel(
            repository: repository,
            permissions: permissions,
            initialSupplier: supplier
        )
    }

    private func statement(
        opening: String,
        lines: [AdminSupplierStatementLine],
        closing: String,
        nextCursor: String? = nil,
        hasMore: Bool = false
    ) -> AdminSupplierStatement {
        AdminSupplierStatement(
            supplierId: "sup_1",
            branchId: "br_1",
            currency: "USD",
            from: "2026-07-01",
            to: "2026-07-31",
            asOf: "2026-07-31",
            openingBalance: money(opening),
            lines: lines,
            closingBalance: money(closing),
            nextCursor: nextCursor,
            hasMore: hasMore
        )
    }

    private func line(
        id: String,
        sourceType: AdminSupplierStatementSourceType = .supplierDocument,
        charge: String,
        credit: String,
        running: String
    ) -> AdminSupplierStatementLine {
        AdminSupplierStatementLine(
            id: id,
            occurredAt: "2026-07-24T15:00:00Z",
            sourceType: sourceType,
            sourceId: "source_\(id)",
            description: "Movimiento \(id)",
            charge: money(charge),
            credit: money(credit),
            runningBalance: money(running),
            currency: "USD",
            auditResourceType: "supplier_document",
            auditResourceId: "audit_\(id)"
        )
    }

    private func money(_ amount: String) -> AdminProcurementMoney {
        AdminProcurementMoney(amount: Decimal(string: amount)!, currency: "USD")
    }
}

import CryptoKit

extension AdminSupplierStatementViewModelTests {
    private var exportHeading: String { "fecha,origen,descripcion,cargo,abono,saldo,moneda\r\n" }

    private var exportedMovements: [String] { [
        "2026-01-12T00:00:00Z,SUPPLIER_DOCUMENT,Documento de proveedor,11.000001,0,11.000001,USD",
        "2026-01-12T00:00:00Z,SOURCE_PAYMENT,Pago al registrar el documento,0,1,10.000001,USD",
        "2026-01-31T00:00:00Z,PAYMENT_ALLOCATION,Pago aplicado,0,1.3,8.700001,USD",
        "2026-02-01T12:00:00.123456Z,PAYMENT_ALLOCATION_REVERSAL,Reversión de pago,1.3,0,10.000001,USD"
    ] }

    private func statementExport(
        _ lines: [String], custom: [String: String] = [:], status: Int = 200, raw: Data? = nil
    ) -> APIDataResponse {
        let data = raw ?? Data((exportHeading + lines.map { $0 + "\r\n" }.joined()).utf8)
        let headers = [
            "Content-Type": "text/csv; charset=utf-8",
            "Content-Disposition": "attachment; filename=\"supplier-statement.csv\"",
            "X-Nexo-Export-Type": "supplier_statement",
            "X-Nexo-Export-Version": "27R.J.v1",
            "X-Nexo-Export-Row-Count": String(lines.count),
            "X-Nexo-Export-SHA256": SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        ]
        return APIDataResponse(data: data, statusCode: status, headers: headers.merging(custom) { _, new in new })
    }

    private func verifyExport(_ response: APIDataResponse, from: String? = nil, to: String? = nil, asOf: String? = nil) async -> Bool {
        await SupplierStatementCSV.accepts(response, currency: "USD", from: from, to: to, asOf: asOf)
    }

    func testSupplierCSVValidatesAllFourMovementsAndAnIntervalStartingWithACredit() async {
        let lines = exportedMovements
        let full = await verifyExport(statementExport(lines), asOf: "2026-02-01")
        let carried = await verifyExport(statementExport([lines[2]]), from: "2026-01-31", to: "2026-01-31")
        let empty = await verifyExport(statementExport([]))
        XCTAssertTrue(full && carried && empty)
        let unbalanced = await verifyExport(statementExport([lines[2]]))
        let late = await verifyExport(statementExport(lines), asOf: "2026-01-31")
        let early = await verifyExport(statementExport(lines), from: "2026-01-13")
        let after = await verifyExport(statementExport(lines), to: "2026-01-31")
        XCTAssertFalse(unbalanced || late || early || after)
    }

    func testSupplierCSVRejectsFalseHeadersAmbiguousCountsAndTruncatedOrDifferentBytes() async {
        let content = exportedMovements
        for bad in [
            ["Content-Type": "text/html"], ["Content-Type": "application/not-text/csv"],
            ["Content-Type": "text/csv; charset=iso-8859-1"], ["content-type": "text/html"],
            ["X-Nexo-Export-Type": "supplier_payments"], ["X-Nexo-Export-Version": "27R.L.v1"],
            ["X-Nexo-Export-Row-Count": "3"], ["X-Nexo-Export-Row-Count": "+4"],
            ["X-Nexo-Export-Row-Count": "100001"], ["X-Nexo-Export-SHA256": String(repeating: "f", count: 64)]
        ] {
            let result = await verifyExport(statementExport(content, custom: bad))
            XCTAssertFalse(result)
        }
        for bad in [Data(), Data([0xff, 10]), Data(exportHeading.dropLast().utf8),
                    Data("<html>\n".utf8), Data((exportHeading + "\r\n").utf8)] {
            let result = await verifyExport(statementExport([], raw: bad))
            XCTAssertFalse(result)
        }
        let partial = await verifyExport(statementExport(content, status: 206))
        XCTAssertFalse(partial)
    }

    func testSupplierCSVRejectsFormulaTextInvalidDatesAmountsCurrencyAndReorderedRowsEvenWithAValidDigest() async {
        let lines = exportedMovements
        for (before, after) in [
            ("USD", "EUR"), ("2026-01-12", "2026-02-29"), ("00:00:00", "24:00:00"),
            ("Documento de proveedor", "=1+2"), ("Documento de proveedor", "Private note"),
            ("Documento de proveedor", "Texto,adicional"), ("SUPPLIER_DOCUMENT", "PAYMENT_ALLOCATION"),
            ("11.000001", "11.0000001"), ("11.000001", "11e3"), ("11.000001", "+11"),
            ("11.000001", "-11"), ("11.000001", "0011"), (",0,11", ",1,11")
        ] {
            let response = statementExport([lines[0].replacingOccurrences(of: before, with: after)])
            let valid = await verifyExport(response)
            XCTAssertFalse(valid, after)
        }
        var tampered = lines
        tampered[1] = lines[1].replacingOccurrences(of: "10.000001", with: "10")
        let wrongBalance = await verifyExport(statementExport(tampered))
        tampered[1] = lines[1].replacingOccurrences(of: "2026-01-12", with: "2026-02-01")
        let wrongDate = await verifyExport(statementExport(tampered))
        XCTAssertFalse(wrongBalance || wrongDate)
    }

    private final class ExportNetwork: APIDataClient, APIReadContextProviding, @unchecked Sendable {
        var origin = APICommandContext(organizationId: "org_1", userId: "usr_1", sessionId: "ses_1")
        var switchSession = false
        var requests: [APIEndpoint] = []
        let receipt: APIDataResponse
        init(_ data: APIDataResponse) { receipt = data }
        func currentReadContext() throws -> APICommandContext { origin }
        func send<Response: Decodable & Sendable>(_ endpoint: APIEndpoint) async throws -> Response { throw AppError.forbidden }
        func send<Body: Encodable & Sendable, Response: Decodable & Sendable>(_ endpoint: APIEndpoint, body: Body) async throws -> Response {
            throw AppError.forbidden
        }
        func sendData(_ endpoint: APIEndpoint) async throws -> APIDataResponse {
            requests.append(endpoint)
            if switchSession { origin = APICommandContext(organizationId: "org_1", userId: "usr_1", sessionId: "ses_2") }
            return receipt
        }
    }

    func testAdminCSVRequiresTheSameSessionBeforeSavingAndDoesNotSendPagingControls() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = statementExport(exportedMovements)
        let client = ExportNetwork(file)
        let repository = RemoteAdminProcurementRepository(api: RemoteAdminProcurementAPI(apiClient: client), downloadDirectory: folder)
        let query = AdminSupplierStatementQuery(supplierId: "sup_1", branchId: "br_1", currency: "USD",
            from: "2026-01-12", to: "2026-02-01", asOf: "2026-02-01", limit: 1, cursor: "previous")
        let initial = client.origin
        client.switchSession = true
        do {
            _ = try await repository.downloadSupplierStatementCSV(query: query)
            XCTFail("Session changed")
        } catch { XCTAssertTrue(error is APICommandError) }
        let sent = try XCTUnwrap(client.requests.first)
        XCTAssertEqual(sent.path, AdminProcurementRoutes.supplierStatementCSV("sup_1"))
        XCTAssertEqual(sent.readContext, initial)
        XCTAssertEqual(sent.queryItems.map(\.name), ["currency", "branchId", "from", "to", "asOf"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
        client.switchSession = false
        let saved = try await repository.downloadSupplierStatementCSV(query: query)
        XCTAssertEqual(try Data(contentsOf: saved.localURL), file.data)
        XCTAssertEqual(saved.rowCount, 4)
    }

    func testAdminCSVRejectsAFileBeforeCreatingTheDownloadDirectoryAndRejectsAnInvalidPath() async {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let client = ExportNetwork(statementExport(exportedMovements, custom: ["X-Nexo-Export-Row-Count": "2"]))
        let repository = RemoteAdminProcurementRepository(api: RemoteAdminProcurementAPI(apiClient: client), downloadDirectory: folder)
        for id in ["sup_1", "sup_1/other", "sup_1?currency=EUR", "sup_1%2Fother", "sup_1\n"] {
            let query = AdminSupplierStatementQuery(supplierId: id, branchId: nil, currency: "USD", from: nil,
                to: nil, asOf: nil, limit: 100, cursor: nil)
            do {
                _ = try await repository.downloadSupplierStatementCSV(query: query)
                XCTFail("Invalid export")
            } catch { XCTAssertTrue(error is AppError) }
        }
        XCTAssertEqual(client.requests.count, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
    }
}
