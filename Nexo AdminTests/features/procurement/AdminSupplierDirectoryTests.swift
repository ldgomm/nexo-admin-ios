import Foundation
import XCTest
@testable import Nexo_Admin

private final class SupplierDirectoryFixture: AdminSupplierRepository, @unchecked Sendable {
    var session = APICommandContext(organizationId: "org_a", userId: "user", sessionId: "a")
    var page: @Sendable (AdminSupplierListQuery) async throws -> AdminSupplierPage = { _ in
        AdminSupplierPage(suppliers: [.fixture(id: "sup_a")], nextCursor: nil, hasMore: false)
    }
    var lookup: @Sendable (String) async throws -> AdminSupplier = { .fixture(id: $0, version: 3) }
    func supplierReadContext() throws -> APICommandContext? { session }
    func listSuppliers(query: AdminSupplierListQuery) async throws -> AdminSupplierPage { try await page(query) }
    func getSupplier(id: String) async throws -> AdminSupplier { try await lookup(id) }
    func createSupplier(_ input: AdminSupplierWriteInput) async throws -> AdminSupplierMutationResult { throw AppError.forbidden }
    func updateSupplier(id: String, input: AdminSupplierWriteInput) async throws -> AdminSupplierMutationResult { throw AppError.forbidden }
    func changeSupplierStatus(id: String, input: AdminSupplierStatusInput) async throws -> AdminSupplierMutationResult { throw AppError.forbidden }
}

@MainActor
final class AdminSupplierDirectoryTests: XCTestCase {
    private func view(_ repository: SupplierDirectoryFixture) -> AdminSupplierViewModel {
        AdminSupplierViewModel(repository: repository, permissions: ["suppliers.view"])
    }

    func testSupplierDirectoryIgnoresOldPageAfterSearchChanges() async {
        let repo = SupplierDirectoryFixture()
        let started = expectation(description: "Página pendiente")
        let (gate, release) = AsyncStream<Void>.makeStream()
        repo.page = { request in
            if request.cursor != nil {
                started.fulfill()
                for await _ in gate { break }
                return .init(suppliers: [.fixture(id: "sup_viejo")], nextCursor: nil, hasMore: false)
            }
            if request.query != nil { return .init(suppliers: [.fixture(id: "sup_nuevo")], nextCursor: nil, hasMore: false) }
            return .init(suppliers: [.fixture(id: "sup_inicial")], nextCursor: "primera", hasMore: true)
        }
        let vm = view(repo)
        await vm.refresh()
        let pending = Task { await vm.loadNextPage() }
        await fulfillment(of: [started], timeout: 3)
        vm.query = "nuevo"
        await vm.refresh()
        release.yield(()); release.finish()
        await pending.value
        XCTAssertEqual(vm.suppliers.map(\.id), ["sup_nuevo"])
        XCTAssertFalse(vm.hasMore)
        XCTAssertFalse(vm.isLoadingMore)
    }

    func testSupplierDirectoryRejectsRepeatedCursorWithoutAddingRows() async {
        let repo = SupplierDirectoryFixture()
        repo.page = { q in .init(suppliers: [.fixture(id: q.cursor == nil ? "sup_a" : "sup_b")], nextCursor: "igual", hasMore: true) }
        let vm = view(repo)
        await vm.refresh()
        await vm.loadNextPage()
        XCTAssertEqual(vm.suppliers.map(\.id), ["sup_a"])
        XCTAssertFalse(vm.hasMore)
        XCTAssertNotNil(vm.errorMessage)
    }

    func testSupplierDetailLoadsCurrentVersionAndHandlesDeletedRow() async {
        let repo = SupplierDirectoryFixture()
        let vm = view(repo)
        await vm.refresh()
        await vm.loadDetail(id: "sup_a")
        XCTAssertEqual(vm.detail?.version, 3)
        XCTAssertEqual(vm.supplier(id: "sup_a")?.version, 3)
        repo.lookup = { _ in throw AppError.notFound }
        await vm.loadDetail(id: "sup_a")
        XCTAssertNil(vm.supplier(id: "sup_a"))
        XCTAssertNil(vm.detail)
        XCTAssertNotNil(vm.detailError)
    }

    func testSupplierDirectoryDropsListAndDetailWhenSessionChanges() async {
        let repo = SupplierDirectoryFixture()
        let vm = view(repo)
        await vm.refresh()
        await vm.loadDetail(id: "sup_a")
        repo.session = .init(organizationId: "org_b", userId: "user", sessionId: "b")
        await vm.loadDetail(id: "sup_a")
        XCTAssertTrue(vm.suppliers.isEmpty)
        XCTAssertNil(vm.detail)
        XCTAssertNotNil(vm.detailError)
    }

    func testSupplierDirectoryRefusesMismatchedDetailAndSensitiveOnlyPermission() async {
        let repo = SupplierDirectoryFixture()
        repo.lookup = { _ in .fixture(id: "sup_otro") }
        let vm = view(repo)
        await vm.loadDetail(id: "sup_a")
        XCTAssertNil(vm.detail)
        XCTAssertNotNil(vm.detailError)
        XCTAssertFalse(AdminSupplierAccess.canViewSensitive(["suppliers.sensitive_view"]))
        XCTAssertTrue(AdminSupplierAccess.canView(["business.full_access"]))
        XCTAssertTrue(AdminSupplierAccess.canViewSensitive(["business.full_access"]))
    }
}
