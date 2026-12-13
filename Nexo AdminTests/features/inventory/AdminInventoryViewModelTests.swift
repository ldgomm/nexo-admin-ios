//
//  AdminInventoryViewModelTests.swift
//  Nexo AdminTests
//
//  Created by José Ruiz on 29/7/26.
//

import Foundation
import XCTest
@testable import Nexo_Admin

@MainActor
class AdminInventoryViewModelTests: XCTestCase {
    func testQuantityPresentationRemovesBackendScaleWithoutLosingPrecision() {
        XCTAssertEqual(AdminInventoryNumberFormatter.format("3.000000"), "3")
        XCTAssertEqual(AdminInventoryNumberFormatter.format("3.500000"), "3,5")
        XCTAssertEqual(AdminInventoryNumberFormatter.format("0.000001"), "0,000001")
    }

    func testOverviewContractDecodesCatalogMetadataAndStockPolicy() throws {
        let data = Data(
            """
            {
              "stock": [{
                "id": "bal_1",
                "branchId": "br_main",
                "itemId": "item_1",
                "catalogItemId": "item_1",
                "quantityOnHand": "12.000000",
                "quantityReserved": "2.000000",
                "quantityAvailable": "10.000000",
                "stockUnit": "unit",
                "stockMin": "3.000000",
                "status": "available",
                "tracksInventory": true,
                "allowNegativeStock": false,
                "blockSaleWhenInsufficientStock": true,
                "name": "Cuy entero",
                "sku": "ADM-001",
                "hasStockProfile": true
              }]
            }
            """.utf8
        )

        let response = try JSONDecoder().decode(AdminInventoryStockResponseDTO.self, from: data)

        XCTAssertEqual(response.stock.first?.name, "Cuy entero")
        XCTAssertEqual(response.stock.first?.lowStockThreshold, "3.000000")
        XCTAssertEqual(response.stock.first?.allowNegativeStock, false)
        XCTAssertEqual(response.stock.first?.blockSaleWhenInsufficientStock, true)
    }

    func testLoadBuildsBranchScopedReadiness() async {
        let repository = AdminInventoryTestRepository(items: [
            inventoryItem(id: "item_1", name: "Cuy entero", quantity: "8", tracksInventory: true, hasStockProfile: true, status: "available"),
            inventoryItem(id: "item_2", name: "Medio cuy", quantity: "0", tracksInventory: false, hasStockProfile: false, status: "untracked"),
        ])
        let viewModel = makeViewModel(repository: repository)

        await viewModel.refresh()

        XCTAssertEqual(repository.listRequests.count, 1)
        XCTAssertEqual(repository.listRequests[0], "br_main")
        XCTAssertEqual(repository.activityRequests, ["retail_store"])
        XCTAssertEqual(viewModel.items.map(\.displayName), ["Cuy entero", "Medio cuy"])
        XCTAssertEqual(viewModel.readiness.total, 2)
        XCTAssertEqual(viewModel.readiness.tracked, 1)
        XCTAssertEqual(viewModel.readiness.unconfigured, 1)
        XCTAssertEqual(viewModel.readiness.statusTitle, "1 producto sin configurar")
        XCTAssertFalse(viewModel.readiness.isReady)
    }

    func testActiveRetailActivityRemainsAvailableWhenActivityPolicyDoesNotTrackInventory() async {
        let repository = AdminInventoryTestRepository(items: [])
        let viewModel = makeViewModel(repository: repository)

        await viewModel.refresh()

        XCTAssertEqual(viewModel.activities.map(\.id), ["retail_store"])
        XCTAssertEqual(viewModel.selectedActivityId, "retail_store")
        XCTAssertEqual(repository.activityRequests, ["retail_store"])
    }

    func testSearchAndStockFilterUseProductMetadataAndBackendBalance() async {
        let repository = AdminInventoryTestRepository(items: [
            inventoryItem(id: "item_1", name: "Cuy entero", sku: "ADM-001", quantity: "8", tracksInventory: true, hasStockProfile: true, status: "available"),
            inventoryItem(id: "item_2", name: "Medio cuy", sku: "ADM-002", quantity: "0", tracksInventory: true, hasStockProfile: true, status: "out_of_stock"),
        ])
        let viewModel = makeViewModel(repository: repository)
        await viewModel.refresh()

        viewModel.query = "medio"
        XCTAssertEqual(viewModel.visibleItems.map(\.catalogItemId), ["item_2"])
        XCTAssertTrue(viewModel.hasActiveFilters)
        XCTAssertEqual(viewModel.visibleResultTitle, "Productos · 1 de 2")
        XCTAssertEqual(
            viewModel.inventoryScopeMessage,
            "La salud resume los 2 productos de la actividad y sucursal; la consulta actual muestra 1."
        )
        XCTAssertEqual(viewModel.readiness.total, 2)

        viewModel.query = ""
        viewModel.selectedFilter = .outOfStock
        XCTAssertEqual(viewModel.visibleItems.map(\.catalogItemId), ["item_2"])

        viewModel.clearFilters()
        XCTAssertFalse(viewModel.hasActiveFilters)
        XCTAssertEqual(viewModel.visibleItems.count, 2)
        XCTAssertEqual(viewModel.visibleResultTitle, "Productos · 2")
    }

    func testPolicyRequiresAuditReasonBeforeCallingBackend() async {
        let repository = AdminInventoryTestRepository(items: [])
        let viewModel = makeViewModel(repository: repository)

        let saved = await viewModel.savePolicy(
            catalogItemId: "item_1",
            input: policyInput(reason: "   ")
        )

        XCTAssertFalse(saved)
        XCTAssertTrue(repository.policyRequests.isEmpty)
        XCTAssertEqual(viewModel.errorMessage, "Indica el motivo del cambio de política.")
    }

    func testPolicyPersistsStrictSaleGuardAndRefreshesInventory() async {
        let repository = AdminInventoryTestRepository(items: [
            inventoryItem(id: "item_1", name: "Cuy entero", quantity: "0", tracksInventory: false, hasStockProfile: false, status: "untracked"),
        ])
        let viewModel = makeViewModel(repository: repository)
        await viewModel.refresh()

        let saved = await viewModel.savePolicy(
            catalogItemId: "item_1",
            input: policyInput(reason: "Activar control para smoke")
        )

        XCTAssertTrue(saved)
        XCTAssertEqual(repository.policyRequests.count, 1)
        XCTAssertEqual(repository.policyRequests.first?.catalogItemId, "item_1")
        XCTAssertEqual(repository.policyRequests.first?.input.allowNegativeStock, false)
        XCTAssertEqual(repository.policyRequests.first?.input.blockSaleWhenInsufficientStock, true)
        XCTAssertEqual(repository.listRequests.count, 2)
    }

    func testAdjustmentUsesSelectedBranchAndPublishesAuditedMovement() async {
        let original = inventoryItem(
            id: "item_1",
            name: "Cuy entero",
            quantity: "0",
            tracksInventory: true,
            hasStockProfile: true,
            status: "out_of_stock"
        )
        let updated = inventoryItem(
            id: "item_1",
            name: "Cuy entero",
            quantity: "12",
            tracksInventory: true,
            hasStockProfile: true,
            status: "available"
        )
        let movement = inventoryMovement(catalogItemId: "item_1", before: "0", after: "12")
        let repository = AdminInventoryTestRepository(
            items: [original],
            adjustmentResult: AdminInventoryAdjustmentResult(
                balance: updated,
                movement: movement,
                idempotencyReplayed: false
            )
        )
        let viewModel = makeViewModel(repository: repository)
        await viewModel.refresh()

        let adjusted = await viewModel.adjust(
            AdminInventoryAdjustmentInput(
                branchId: viewModel.selectedBranchId,
                catalogItemId: "item_1",
                kind: .set,
                quantity: "12",
                reason: "Conteo físico inicial",
                notes: nil,
                unitCode: "unit",
                allowNegativeStock: false,
                warehouseId: nil,
                reasonCode: "ADMIN_MANUAL_ADJUSTMENT",
                unitCost: "6.50",
                requestId: "request_1",
                balanceId: original.id
            )
        )

        XCTAssertTrue(adjusted)
        XCTAssertEqual(repository.adjustmentRequests.first?.branchId, "br_main")
        XCTAssertEqual(repository.adjustmentRequests.first?.kind, .set)
        XCTAssertEqual(repository.adjustmentRequests.first?.requestId, "request_1")
        XCTAssertEqual(viewModel.movements(balanceId: original.id).first?.balanceTransitionTitle, "0 unidades → 12 unidades")
        XCTAssertEqual(viewModel.successMessage, "Stock actualizado y movimiento auditado.")
    }

    func testMissingPermissionStopsBackendCalls() async {
        let repository = AdminInventoryTestRepository(items: [])
        let viewModel = AdminInventoryViewModel(
            repository: repository,
            branches: [branch],
            activities: [activity],
            permissions: []
        )

        await viewModel.refresh()

        XCTAssertTrue(repository.listRequests.isEmpty)
        XCTAssertEqual(viewModel.errorMessage, "Tu usuario no tiene permiso para consultar inventario.")
    }

    func testMissingInventoryActivityStopsUnscopedCatalogQuery() async {
        let repository = AdminInventoryTestRepository(items: [])
        let viewModel = AdminInventoryViewModel(
            repository: repository,
            branches: [branch],
            activities: [],
            permissions: [PermissionCatalog.inventoryView]
        )

        await viewModel.refresh()

        XCTAssertTrue(repository.listRequests.isEmpty)
        XCTAssertTrue(repository.activityRequests.isEmpty)
        XCTAssertEqual(
            viewModel.errorMessage,
            "Activa al menos una actividad antes de administrar inventario."
        )
    }

    func testBranchChangeClearsPublishedStockMovementsAndExportImmediately() async {
        let item = scopeItem("compartido")
        let movement = inventoryMovement(catalogItemId: item.catalogItemId, before: "1", after: "2")
        let file = scopeFile("matriz.csv")
        let repository = InventoryScopeRepository(list: { _, _ in [item] }, movements: { _, _ in [movement] }, export: { _, _ in file })
        let model = scopeModel(repository)
        await model.refresh()
        await model.loadMovements(for: item)
        await model.exportConsolidatedKardex()
        XCTAssertEqual(model.items, [item])
        XCTAssertEqual(model.movements(balanceId: item.id), [movement])
        XCTAssertEqual(model.downloadedKardexFile, file)
        model.selectedBranchId = "br_other"
        XCTAssertTrue(model.items.isEmpty)
        XCTAssertTrue(model.movementsByBalance.isEmpty)
        XCTAssertNil(model.downloadedKardexFile)
        XCTAssertNil(model.successMessage)
        XCTAssertEqual(model.readiness.total, 0)
    }

    func testReturningToSameActivityDiscardsEarlierResponseAndPreservesLoading() async {
        let first = InventoryTestPause(), second = InventoryTestPause()
        let stale = scopeItem("anterior"), current = scopeItem("actual")
        let order = InventoryReadOrder()
        let model = scopeModel(InventoryScopeRepository(list: { _, _ in
            if await order.next() == 1 { await first.park(); return [stale] }
            await second.park(); return [current]
        }))
        let old = Task { await model.refresh() }
        await first.started()
        model.selectedActivityId = "restaurant"
        model.selectedActivityId = "retail_store"
        let fresh = Task { await model.refresh() }
        await second.started()
        await first.release(); await old.value
        XCTAssertTrue(model.items.isEmpty)
        XCTAssertTrue(model.isLoading)
        await second.release(); await fresh.value
        XCTAssertEqual(model.items, [current])
        XCTAssertFalse(model.isLoading)
    }

    func testOlderRefreshErrorDoesNotOverwriteNewerSuccessInSameBranch() async {
        let delay = InventoryTestPause(), order = InventoryReadOrder(), current = scopeItem("actual")
        let model = scopeModel(InventoryScopeRepository(list: { _, _ in
            if await order.next() == 1 { await delay.park(); throw AppError.server("Respuesta anterior") }
            return [current]
        }))
        let old = Task { await model.refresh() }; await delay.started()
        await model.refresh(); await delay.release(); await old.value
        XCTAssertNil(model.errorMessage)
        XCTAssertEqual(model.items, [current])
    }

    func testLateMovementsDoNotReappearForSameProductInAnotherBranch() async {
        let delay = InventoryTestPause(), item = scopeItem("compartido")
        let oldMovement = inventoryMovement(catalogItemId: item.catalogItemId, before: "1", after: "5")
        let model = scopeModel(InventoryScopeRepository(list: { _, _ in [item] }, movements: { branch, _ in
            if branch == "br_main" { await delay.park(); return [oldMovement] }; return []
        }))
        await model.refresh()
        let old = Task { await model.loadMovements(for: item) }; await delay.started()
        model.selectedBranchId = "br_other"; await model.refresh(); await model.loadMovements(for: item)
        await delay.release(); await old.value
        XCTAssertTrue(model.movements(balanceId: item.id).isEmpty)
    }

    func testPreviousKardexCannotReplaceNewExportOrClearItsBusyState() async {
        let before = InventoryTestPause(), after = InventoryTestPause()
        let stale = scopeFile("primero.csv"), current = scopeFile("segundo.csv")
        let model = scopeModel(InventoryScopeRepository(export: { _, activity in
            if activity == "retail_store" { await before.park(); return stale }
            await after.park(); return current
        }))
        let old = Task { await model.exportConsolidatedKardex() }; await before.started()
        model.selectedActivityId = "restaurant"
        // This assertion also keeps a broken implementation from waiting on an export it never starts.
        let ready = !model.isExportingKardex
        XCTAssertTrue(ready)
        guard ready else { await before.release(); await old.value; return }
        let fresh = Task { await model.exportConsolidatedKardex() }; await after.started()
        await before.release(); await old.value
        XCTAssertTrue(model.isExportingKardex)
        XCTAssertNil(model.downloadedKardexFile)
        XCTAssertNil(model.successMessage)
        await after.release(); await fresh.value
        XCTAssertEqual(model.downloadedKardexFile, current)
        XCTAssertFalse(model.isExportingKardex)
    }

    func testCompletedAdjustmentDoesNotPublishIntoNewBranch() async {
        let delay = InventoryTestPause(), changed = scopeItem("producto-ajustado")
        let movement = inventoryMovement(catalogItemId: changed.catalogItemId, before: "1", after: "2")
        let model = scopeModel(InventoryScopeRepository(list: { _, _ in [changed] }, adjustment: { _ in
            await delay.park()
            return AdminInventoryAdjustmentResult(balance: changed, movement: movement, idempotencyReplayed: false)
        }))
        await model.refresh()
        let original = scopeAdjustment(branch: "br_main", product: changed.catalogItemId)
        let saving = Task { await model.adjust(original) }; await delay.started()
        model.selectedBranchId = "br_other"
        await delay.release(); let accepted = await saving.value
        XCTAssertTrue(accepted)
        XCTAssertTrue(model.items.isEmpty)
        XCTAssertTrue(model.movementsByBalance.isEmpty)
        XCTAssertNil(model.successMessage)
        XCTAssertFalse(model.isSaving)
    }

    func testOldPolicyErrorIsDiscardedAfterActivityChange() async {
        let delay = InventoryTestPause()
        let model = scopeModel(InventoryScopeRepository(policy: { _, _ in
            await delay.park(); throw AppError.server("Error de la actividad anterior")
        }))
        let input = policyInput(reason: "Verificar cambio de actividad")
        let old = Task { await model.savePolicy(catalogItemId: "producto", input: input) }; await delay.started()
        model.selectedActivityId = "restaurant"; await delay.release(); let accepted = await old.value
        XCTAssertFalse(accepted)
        XCTAssertNil(model.errorMessage)
        XCTAssertFalse(model.isSaving)
    }

    func testAdjustmentForPreviousBranchStopsBeforeRepository() async {
        let repository = AdminInventoryTestRepository(items: [])
        let model = scopeModel(repository)
        model.selectedBranchId = "br_other"
        let adjusted = await model.adjust(scopeAdjustment(branch: "br_main", product: "producto"))
        XCTAssertFalse(adjusted)
        XCTAssertTrue(repository.adjustmentRequests.isEmpty)
    }

    private func scopeItem(_ identifier: String) -> AdminInventoryItem {
        inventoryItem(id: identifier, name: identifier, quantity: "1", tracksInventory: true, hasStockProfile: true, status: "available")
    }

    private func scopeFile(_ name: String) -> AdminInventoryDownloadedFile {
        AdminInventoryDownloadedFile(localURL: FileManager.default.temporaryDirectory.appendingPathComponent(name), fileName: name, contentType: "text/csv", sizeBytes: 5)
    }

    private func scopeAdjustment(branch: String, product: String) -> AdminInventoryAdjustmentInput {
        AdminInventoryAdjustmentInput(branchId: branch, catalogItemId: product, kind: .set, quantity: "2", reason: "Conteo", notes: nil, unitCode: "unit", allowNegativeStock: false, warehouseId: nil, reasonCode: nil, unitCost: nil, requestId: "scope-test", balanceId: product)
    }

    private func scopeModel(_ repository: any AdminInventoryRepository) -> AdminInventoryViewModel {
        let secondBranch = AdminBusinessBranch(id: "br_other", organizationId: "org_1", code: "OTRA", name: "Otra sucursal", type: "branch", status: .active, location: nil, businessHoursId: nil, createdAt: nil, updatedAt: nil)
        let secondActivity = AdminBusinessActivity(id: "restaurant", organizationId: "org_1", code: "REST", name: "Restaurante", description: nil, activityType: "restaurant", workflowMode: "restaurant", status: .active, requiresScheduling: false, tracksInventory: true, allowsReceivables: true, sortOrder: 1, createdAt: nil, updatedAt: nil)
        return AdminInventoryViewModel(repository: repository, branches: [branch, secondBranch], activities: [activity, secondActivity], permissions: [PermissionCatalog.inventoryView, PermissionCatalog.inventoryAdjust])
    }

    private func makeViewModel(repository: AdminInventoryTestRepository) -> AdminInventoryViewModel {
        AdminInventoryViewModel(
            repository: repository,
            branches: [branch],
            activities: [activity],
            permissions: [PermissionCatalog.inventoryView, PermissionCatalog.inventoryAdjust]
        )
    }

    private var activity: AdminBusinessActivity {
        AdminBusinessActivity(
            id: "retail_store",
            organizationId: "org_1",
            code: "RETAIL",
            name: "Venta rápida",
            description: nil,
            activityType: "retail_store",
            workflowMode: "quick_sale",
            status: .active,
            requiresScheduling: false,
            tracksInventory: false,
            allowsReceivables: true,
            sortOrder: 0,
            createdAt: nil,
            updatedAt: nil
        )
    }

    private var branch: AdminBusinessBranch {
        AdminBusinessBranch(
            id: "br_main",
            organizationId: "org_1",
            code: "MATRIZ",
            name: "Matriz",
            type: "main",
            status: .active,
            location: nil,
            businessHoursId: nil,
            createdAt: nil,
            updatedAt: nil
        )
    }

    private func policyInput(reason: String) -> AdminInventoryPolicyInput {
        AdminInventoryPolicyInput(
            tracksInventory: true,
            stockUnit: "unit",
            lowStockThreshold: "2",
            allowNegativeStock: false,
            blockSaleWhenInsufficientStock: true,
            reason: reason,
            defaultWarehouseId: nil,
            valuationMode: "REFERENCE",
            referenceCost: "6.50"
        )
    }
}

private protocol InventoryFixtureRepository: AdminInventoryRepository {}
private extension InventoryFixtureRepository {
    func listTrackedUnits(scope: AdminInventoryUnitScope, branchId: String, warehouseId: String) async throws -> [AdminInventoryTrackedUnit] { [] }
    func listLots(balanceId: String, branchId: String, warehouseId: String) async throws -> [AdminInventoryLot] { [] }
    func listWarehouses(branchId: String) async throws -> [AdminInventoryWarehouse] { [] }
    func pendingAdjustment(for balance: String) async throws -> AdminPendingInventoryAdjustment? { nil }
    func retry(_ record: AdminPendingInventoryAdjustment) async throws -> AdminInventoryAdjustmentResult { throw URLError(.unsupportedURL) }
    func acknowledge(_ record: AdminPendingInventoryAdjustment) async throws { throw URLError(.unsupportedURL) }
}

private class AdminInventoryTestRepository: InventoryFixtureRepository, @unchecked Sendable {
    var units: @Sendable (AdminInventoryUnitScope, String, String) async throws -> [AdminInventoryTrackedUnit] = { _,_,_ in [] }
    func listTrackedUnits(scope: AdminInventoryUnitScope, branchId: String, warehouseId: String) async throws -> [AdminInventoryTrackedUnit] {
        try await units(scope, branchId, warehouseId)
    }
    var lots: @Sendable (String, String, String) async throws -> [AdminInventoryLot] = { _, _, _ in [] }
    func listLots(balanceId: String, branchId: String, warehouseId: String) async throws -> [AdminInventoryLot] {
        try await lots(balanceId, branchId, warehouseId)
    }
    var warehouses: @Sendable (String) async throws -> [AdminInventoryWarehouse] = { _ in [] }
    func listWarehouses(branchId: String) async throws -> [AdminInventoryWarehouse] {
        try await warehouses(branchId)
    }
    var items: [AdminInventoryItem]
    var movements: [AdminInventoryMovement]
    var adjustmentResult: AdminInventoryAdjustmentResult?
    private(set) var listRequests: [String?] = []
    private(set) var activityRequests: [String] = []
    private(set) var policyRequests: [(catalogItemId: String, input: AdminInventoryPolicyInput)] = []
    private(set) var adjustmentRequests: [AdminInventoryAdjustmentInput] = []

    init(
        items: [AdminInventoryItem],
        movements: [AdminInventoryMovement] = [],
        adjustmentResult: AdminInventoryAdjustmentResult? = nil
    ) {
        self.items = items
        self.movements = movements
        self.adjustmentResult = adjustmentResult
    }

    func listInventory(branchId: String?, activityId: String, query: String?) async throws -> [AdminInventoryItem] {
        listRequests.append(branchId)
        activityRequests.append(activityId)
        return items
    }

    func listMovements(branchId: String, catalogItemId: String, warehouseId: String?) async throws -> [AdminInventoryMovement] {
        movements
    }

    func updatePolicy(catalogItemId: String, input: AdminInventoryPolicyInput) async throws {
        policyRequests.append((catalogItemId, input))
    }

    func adjust(_ input: AdminInventoryAdjustmentInput) async throws -> AdminInventoryAdjustmentResult {
        adjustmentRequests.append(input)
        guard let adjustmentResult else {
            throw AppError.server("Missing adjustment fixture")
        }
        items = [adjustmentResult.balance]
        movements = [adjustmentResult.movement]
        return adjustmentResult
    }
}

private func inventoryItem(
    id: String,
    name: String,
    sku: String? = nil,
    quantity: String,
    tracksInventory: Bool,
    hasStockProfile: Bool,
    status: String,
    balanceId: String? = nil,
    warehouse: String? = nil
) -> AdminInventoryItem {
    AdminInventoryItem(
        id: balanceId ?? id,
        catalogItemId: id,
        branchId: hasStockProfile ? "br_main" : nil,
        warehouseId: warehouse,
        name: name,
        sku: sku,
        barcode: nil,
        catalogStatus: "active",
        quantityOnHand: quantity,
        quantityReserved: "0",
        quantityAvailable: quantity,
        quantityDamaged: "0",
        quantityInTransit: "0",
        stockUnit: "unit",
        lowStockThreshold: "2",
        status: status,
        tracksInventory: tracksInventory,
        hasStockProfile: hasStockProfile,
        allowNegativeStock: false,
        blockSaleWhenInsufficientStock: true,
        averageCost: "6.50",
        lastCost: "6.50",
        referenceValue: tracksInventory ? "52" : nil,
        lastMovementAt: nil,
        updatedAt: "2026-07-13T13:00:00Z"
    )
}

private func inventoryMovement(catalogItemId: String, before: String, after: String, warehouse: String? = nil, id: String = "mov_1") -> AdminInventoryMovement {
    AdminInventoryMovement(
        id: id,
        branchId: "br_main",
        catalogItemId: catalogItemId,
        warehouseId: warehouse,
        type: "manual_adjustment",
        direction: "in",
        quantity: after,
        quantityDelta: after,
        quantityBefore: before,
        quantityAfter: after,
        unitCode: "unit",
        reason: "Conteo físico inicial",
        reasonCode: "ADMIN_MANUAL_ADJUSTMENT",
        sourceType: "admin_manual_adjustment",
        sourceId: "request_1",
        occurredAt: "2026-07-13T13:00:00Z",
        createdBy: "usr_admin"
    )
}

private actor InventoryTestPause {
    private var waiting: CheckedContinuation<Void, Never>?
    private var observer: CheckedContinuation<Void, Never>?

    func park() async {
        await withCheckedContinuation { continuation in
            waiting = continuation
            observer?.resume()
            observer = nil
        }
    }

    func started() async {
        if waiting != nil { return }
        await withCheckedContinuation { observer = $0 }
    }

    func release() {
        waiting?.resume()
        waiting = nil
    }
}

private actor InventoryReadOrder {
    private var count = 0
    func next() -> Int { count += 1; return count }
}

private struct InventoryScopeRepository: InventoryFixtureRepository {
    var list: @Sendable (String?, String) async throws -> [AdminInventoryItem] = { _, _ in [] }
    var movements: @Sendable (String, String) async throws -> [AdminInventoryMovement] = { _, _ in [] }
    var export: @Sendable (String, String) async throws -> AdminInventoryDownloadedFile = { _, _ in throw AppError.transport("Unexpected export") }
    var adjustment: @Sendable (AdminInventoryAdjustmentInput) async throws -> AdminInventoryAdjustmentResult = { _ in throw AppError.transport("Unexpected adjustment") }
    var policy: @Sendable (String, AdminInventoryPolicyInput) async throws -> Void = { _, _ in }

    var readPending: @Sendable (String) async throws -> AdminPendingInventoryAdjustment? = { _ in nil }

    func pendingAdjustment(for balance: String) async throws -> AdminPendingInventoryAdjustment? { try await readPending(balance) }
    func retry(_ record: AdminPendingInventoryAdjustment) async throws -> AdminInventoryAdjustmentResult { try await adjustment(record.input) }

    func listInventory(branchId: String?, activityId: String, query: String?) async throws -> [AdminInventoryItem] {
        try await list(branchId, activityId)
    }
    func listMovements(branchId: String, catalogItemId: String, warehouseId: String?) async throws -> [AdminInventoryMovement] {
        try await movements(branchId, catalogItemId)
    }
    func downloadConsolidatedKardex(branchId: String, activityId: String, from: String, to: String, warehouseId: String?, movementType: String?) async throws -> AdminInventoryDownloadedFile {
        try await export(branchId, activityId)
    }
    func updatePolicy(catalogItemId: String, input: AdminInventoryPolicyInput) async throws {
        try await policy(catalogItemId, input)
    }
    func adjust(_ input: AdminInventoryAdjustmentInput) async throws -> AdminInventoryAdjustmentResult {
        try await adjustment(input)
    }
}

extension AdminInventoryViewModelTests {
    func testInventoryLoads205BalancesWithTheSameFiltersOnAllThreePages() async throws {
        let fixture = InventoryPageFixture { request in
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertNil(request.httpBody)
            XCTAssertEqual(request.url?.path, "/api/v1/business/inventory/stock")
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Organization-Id"), "org-matriz")
            XCTAssertTrue(request.value(forHTTPHeaderField: "Authorization")?.hasPrefix("Bearer ") == true)
            let pairs = URLComponents(url: try XCTUnwrap(request.url), resolvingAgainstBaseURL: false)?.queryItems ?? []
            let values = Dictionary(grouping: pairs, by: \.name)
            XCTAssertTrue(values.values.allSatisfy { $0.count == 1 })
            XCTAssertEqual(values["limit"]?.first?.value, "100")
            XCTAssertEqual(values["q"]?.first?.value, "café & pan")
            XCTAssertEqual(values["branchId"]?.first?.value, "matriz")
            XCTAssertEqual(values["activityId"]?.first?.value, "restaurante")
            switch values["cursor"]?.first?.value {
            case nil: return (200, try inventoryPage(1...100, more: true))
            case inventoryBalanceID(100): return (200, try inventoryPage(101...200, more: true))
            case inventoryBalanceID(200): return (200, try inventoryPage(201...205, more: false))
            default: throw URLError(.badURL)
            }
        }
        defer { fixture.close() }
        let result = try await fixture.load(query: "  café & pan ")
        XCTAssertEqual(result.stock.map(\.id), (1...205).map(inventoryBalanceID))
        let first = try XCTUnwrap(result.stock.first)
        let second = try XCTUnwrap(result.stock.dropFirst().first)
        XCTAssertEqual(first.catalogItemId, second.catalogItemId)
        XCTAssertNotEqual(first.warehouseId, second.warehouseId)
        XCTAssertEqual(fixture.requests, 3)
    }

    func testInventoryExactPageAndLegacyResponseFinishWithoutAnotherRequest() async throws {
        let legacyRow: [String: String] = ["id": inventoryBalanceID(1), "itemId": "item"]
        let responses: [(Data, Int)] = [
            (try inventoryPage(1...100, more: false), 100),
            (try JSONSerialization.data(withJSONObject: ["stock": [legacyRow]]), 1),
            (Data(#"{"stock":[],"hasMore":false,"nextCursor":null}"#.utf8), 0)
        ]
        for (response, count) in responses {
            let fixture = InventoryPageFixture { _ in (200, response) }
            defer { fixture.close() }
            let result = try await fixture.load()
            XCTAssertEqual(result.stock.count, count)
            XCTAssertEqual(fixture.requests, 1)
        }
    }

    func testInventoryRejectsMalformedContinuationMetadata() async throws {
        let id = inventoryBalanceID(1)
        let base: [String: Any] = ["stock": [["id": id, "itemId": "item"]]]
        for extra: [String: Any] in [
            ["hasMore": true], ["hasMore": true, "nextCursor": " "],
            ["hasMore": true, "nextCursor": inventoryBalanceID(2)],
            ["hasMore": false, "nextCursor": id], ["nextCursor": id],
            ["hasMore": true, "nextCursor": id, "stock": []],
            ["stock": (1...100).map { ["id": inventoryBalanceID($0), "itemId": "item"] }]
        ] {
            let data = try JSONSerialization.data(withJSONObject: base.merging(extra) { _, b in b })
            let fixture = InventoryPageFixture { _ in (200, data) }
            defer { fixture.close() }
            do { _ = try await fixture.load(); XCTFail("Se esperaba un error de paginación") }
            catch AppError.decoding { }
            XCTAssertEqual(fixture.requests, 1)
        }
    }

    func testInventoryRejectsRepeatedBalancesAndMissingMetadataOnLaterPage() async throws {
        for tail in [
            try inventoryPage(100...101, more: false),
            try inventoryPage(1...100, more: true),
            Data(#"{"stock":[]}"#.utf8)
        ] {
            let fixture = InventoryPageFixture { request in
                (200, inventoryHasCursor(request) ? tail : try inventoryPage(1...100, more: true))
            }
            defer { fixture.close() }
            do { _ = try await fixture.load(); XCTFail("Se esperaba un error de continuación") }
            catch AppError.decoding { }
            XCTAssertEqual(fixture.requests, 2)
        }
    }

    func testInventorySecondPageHTTPFailureDoesNotPublishPartialStock() async throws {
        let fixture = InventoryPageFixture { request in
            inventoryHasCursor(request) ? (503, Data(#"{"message":"temporal"}"#.utf8)) :
                (200, try inventoryPage(1...100, more: true))
        }
        defer { fixture.close() }
        do { _ = try await fixture.load(); XCTFail("La primera página no es una lista completa") }
        catch AppError.server { }
        XCTAssertEqual(fixture.requests, 2)
    }

    func testInventorySessionChangeDuringSecondPagePreservesReplacementLogin() async throws {
        let store = InMemoryAuthTokenStore(tokens: inventorySession("primera"))
        let replacement = inventorySession("segunda")
        let fixture = InventoryPageFixture(tokens: store) { request in
            if inventoryHasCursor(request) {
                try store.saveTokens(replacement)
                return (401, Data())
            }
            return (200, try inventoryPage(1...100, more: true))
        }
        defer { fixture.close() }
        do { _ = try await fixture.load(); XCTFail("Se esperaba cambio de sesión") }
        catch { XCTAssertEqual(error as? APICommandError, .contextChanged) }
        XCTAssertEqual(try store.readTokens()?.sessionId, replacement.sessionId)
        XCTAssertEqual(fixture.organizations.selectedOrganizationId, "org-matriz")
        XCTAssertEqual(fixture.requests, 2)
    }

    func testInventoryScopeChangeDuringFirstResponseStopsBeforeNextPage() async throws {
        let org = InMemoryOrganizationSelectionStore(selectedOrganizationId: "org-matriz")
        let fixture = InventoryPageFixture(organizations: org) { _ in
            org.selectOrganization(id: "otra-org")
            return (200, try inventoryPage(1...100, more: true))
        }
        defer { fixture.close() }
        do { _ = try await fixture.load(); XCTFail("Se esperaba cambio de organización") }
        catch { XCTAssertEqual(error as? APICommandError, .contextChanged) }
        XCTAssertEqual(org.selectedOrganizationId, "otra-org")
        XCTAssertEqual(fixture.requests, 1)
    }

    func testInventoryCancelledLoadMakesNoPageRequest() async throws {
        let fixture = InventoryPageFixture { _ in
            XCTFail("Una carga cancelada no debe solicitar páginas")
            return (200, Data())
        }
        defer { fixture.close() }
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await fixture.load()
        }
        do { _ = try await task.value; XCTFail("Se esperaba cancelación") }
        catch is CancellationError { }
        XCTAssertEqual(fixture.requests, 0)
    }
}

private func inventoryBalanceID(_ number: Int) -> String {
    String(format: "00000000-0000-0000-0000-%012d", number)
}

private func inventoryPage(_ numbers: ClosedRange<Int>, more: Bool) throws -> Data {
    let rows = numbers.map {
        ["id": inventoryBalanceID($0), "itemId": "item-\(($0 + 1) / 2)",
         "warehouseId": "warehouse-\($0 % 2)", "name": "Producto \($0)"]
    }
    let cursor: Any = more ? inventoryBalanceID(numbers.upperBound) as Any : NSNull()
    return try JSONSerialization.data(withJSONObject: ["stock": rows, "hasMore": more, "nextCursor": cursor])
}

private func inventoryHasCursor(_ request: URLRequest) -> Bool {
    guard let url = request.url else { return false }
    return URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.contains { $0.name == "cursor" } == true
}

private func inventorySession(_ session: String) -> SessionTokens {
    let expiry = ISO8601DateFormatter().string(from: Date().addingTimeInterval(3600))
    return SessionTokens(accessToken: UUID().uuidString, accessTokenExpiresAt: expiry,
                         refreshToken: UUID().uuidString, refreshTokenExpiresAt: expiry,
                         sessionId: session, userId: "inventario", mustChangePassword: false)
}

private final class InventoryPageFixture: @unchecked Sendable {
    let organizations: InMemoryOrganizationSelectionStore
    private let host = UUID().uuidString.lowercased() + ".invalid"
    private let session: URLSession
    private let api: RemoteAdminInventoryAPI
    private let lock = NSLock()
    private var count = 0
    var requests: Int { lock.lock(); defer { lock.unlock() }; return count }

    init(maxRequests: Int = 4, tokens: InMemoryAuthTokenStore = InMemoryAuthTokenStore(tokens: inventorySession("primera")),
         organizations: InMemoryOrganizationSelectionStore = InMemoryOrganizationSelectionStore(selectedOrganizationId: "org-matriz"),
         handler: @escaping InventoryPageURLProtocol.Handler) {
        self.organizations = organizations
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [InventoryPageURLProtocol.self]
        session = URLSession(configuration: config)
        let environment = AppEnvironment(baseURL: URL(string: "https://" + host)!, appName: "Nexo Admin",
                                         apiVersion: "v1", buildConfiguration: .debug)
        api = RemoteAdminInventoryAPI(apiClient: DefaultAPIClient(environment: environment, session: session,
                tokenStore: tokens, organizationSelectionStore: organizations, tokenRefreshCoordinator: TokenRefreshCoordinator()))
        InventoryPageURLProtocol.register(host) { [weak self] request in
            guard let self else { throw URLError(.cancelled) }
            self.lock.lock()
            self.count += 1
            let calls = self.count
            self.lock.unlock()
            guard calls <= maxRequests else { throw URLError(.badServerResponse) }
            return try handler(request)
        }
    }

    func repository(at directory: URL) -> RemoteAdminInventoryRepository {
        RemoteAdminInventoryRepository(api: api, adjustmentJournal: AdminInventoryAdjustmentJournal(directory: directory))
    }

    func load(query: String? = nil) async throws -> AdminInventoryStockResponseDTO {
        try await api.listInventory(branchId: "matriz", activityId: "restaurante", query: query)
    }

    func adjust(_ input: AdminInventoryAdjustmentInput) async throws -> AdminInventoryAdjustmentResult {
        try await RemoteAdminInventoryRepository(api: api).adjust(input)
    }

    func close() {
        InventoryPageURLProtocol.register(host, handler: nil)
        session.invalidateAndCancel()
    }
}

private final class InventoryPageURLProtocol: URLProtocol, @unchecked Sendable {
    typealias Handler = (URLRequest) throws -> (Int, Data)
    private static let lock = NSLock()
    private static var handlers = [String: Handler]()
    static func register(_ host: String, handler: Handler?) {
        lock.lock()
        defer { lock.unlock() }
        handlers[host] = handler
    }
    private static func handler(for host: String?) -> Handler? {
        lock.lock()
        defer { lock.unlock() }
        return host.flatMap { handlers[$0] }
    }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            guard let url = request.url, let handler = Self.handler(for: url.host) else { throw URLError(.badURL) }
            let (status, data) = try handler(request)
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1",
                                           headerFields: ["Content-Type": "application/json", "Cache-Control": "no-store"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() { }
}

extension AdminInventoryViewModelTests {
    private func balance(_ number: Int, warehouse: String, quantity: String = "4") -> AdminInventoryItem {
        inventoryItem(id: "cafe", name: "Café", quantity: quantity, tracksInventory: true, hasStockProfile: true,
                      status: "available", balanceId: inventoryBalanceID(number), warehouse: warehouse)
    }

    private func command(_ item: AdminInventoryItem) -> AdminInventoryAdjustmentInput {
        AdminInventoryAdjustmentInput(branchId: "br_main", catalogItemId: item.catalogItemId,
                kind: .increase, quantity: "2", reason: "Conteo", notes: nil, unitCode: item.stockUnit,
                allowNegativeStock: false, warehouseId: item.warehouseId, reasonCode: nil, unitCost: nil,
                requestId: UUID().uuidString.lowercased(), balanceId: item.id)
    }

    func testDetailUsesSelectedBalanceWhenOneProductHasTwoWarehouses() async throws {
        let a = balance(1, warehouse: "principal"), b = balance(2, warehouse: "cocina", quantity: "12")
        let repo = AdminInventoryTestRepository(items: [a,b])
        let model = makeViewModel(repository: repo)
        await model.refresh()
        XCTAssertEqual(model.item(balanceId: b.id), b)
        XCTAssertEqual(model.item(balanceId: a.id), a)
        XCTAssertNil(model.item(balanceId: a.catalogItemId))
    }

    func testInterleavedWarehouseHistoriesStayWithTheirOwnBalances() async {
        let a = balance(1, warehouse: "principal"), b = balance(2, warehouse: "cocina")
        let first = inventoryMovement(catalogItemId: a.catalogItemId, before: "1", after: "2", warehouse: a.warehouseId, id: "m1")
        let second = inventoryMovement(catalogItemId: b.catalogItemId, before: "7", after: "9", warehouse: b.warehouseId, id: "m2")
        let old = InventoryTestPause()
        let repo = WarehouseHistoryRepository(items: [a,b]) { warehouse in
            if warehouse == a.warehouseId { await old.park() }
            return [first,second]
        }
        let model = scopeModel(repo)
        await model.refresh()
        let task = Task { await model.loadMovements(for: a) }
        await old.started()
        await model.loadMovements(for: b)
        XCTAssertEqual(model.movements(balanceId: b.id), [second])
        await old.release()
        await task.value
        XCTAssertEqual(model.movements(balanceId: a.id), [first])
        XCTAssertEqual(model.movements(balanceId: b.id), [second])
    }

    func testMismatchedWarehouseOrMissingBalanceStopsBeforePosting() async {
        let a = balance(1, warehouse: "principal"), b = balance(2, warehouse: "cocina")
        let repo = AdminInventoryTestRepository(items: [a,b])
        let model = makeViewModel(repository: repo)
        await model.refresh()
        var wrong = command(b)
        wrong.warehouseId = a.warehouseId
        let postedWrong = await model.adjust(wrong)
        var missing = command(b)
        missing.balanceId = nil
        let postedMissing = await model.adjust(missing)
        XCTAssertFalse(postedWrong)
        XCTAssertFalse(postedMissing)
        XCTAssertTrue(repo.adjustmentRequests.isEmpty)
    }

    func testAdjustmentReceiptForAnotherWarehouseIsDiscarded() async {
        let a = balance(1, warehouse: "principal"), b = balance(2, warehouse: "cocina")
        let movement = inventoryMovement(catalogItemId: a.catalogItemId, before: "4", after: "6", warehouse: a.warehouseId)
        let repo = AdminInventoryTestRepository(items: [a,b], adjustmentResult:
                AdminInventoryAdjustmentResult(balance: a, movement: movement, idempotencyReplayed: false))
        let model = makeViewModel(repository: repo)
        await model.refresh()
        let ok = await model.adjust(command(b))
        XCTAssertFalse(ok)
        XCTAssertEqual(repo.adjustmentRequests.first?.balanceId, b.id)
        XCTAssertEqual(model.item(balanceId: b.id), b)
        XCTAssertTrue(model.movements(balanceId: b.id).isEmpty)
        XCTAssertNil(model.successMessage)
    }

    func testRemoteAdjustmentPostsToBalanceURLWithSelectedWarehouseAndOriginalKey() async throws {
        let b = balance(2, warehouse: "cocina")
        let input = command(b)
        let fixture = InventoryPageFixture { request in
            XCTAssertEqual(request.url?.path, "/api/v1/business/inventory/balances/\(b.id)/adjustments")
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Idempotency-Key"), input.requestId)
            let dto: [String: Any] = [
                "balance": ["id": b.id, "itemId": b.catalogItemId, "warehouseId": "cocina", "branchId": "br_main"],
                "movement": ["id": "m2", "inventoryItemId": b.catalogItemId, "catalogItemId": b.catalogItemId,
                             "quantity": ["quantity": "2.25", "unitCode": "kg"], "warehouseId": "cocina", "branchId": "br_main",
                             "occurredAt": "2026-11-30T12:00:00Z"], "idempotencyReplayed": false
            ]
            return (200, try JSONSerialization.data(withJSONObject: dto))
        }
        defer { fixture.close() }
        let response = try await fixture.adjust(input)
        XCTAssertEqual(response.balance.id, b.id)
        XCTAssertEqual(response.movement.warehouseId, b.warehouseId)
        XCTAssertEqual(response.movement.quantity, "2.25")
        XCTAssertEqual(response.movement.unitCode, "kg")
        XCTAssertEqual(fixture.requests, 1)
    }
}

private struct WarehouseHistoryRepository: InventoryFixtureRepository {
    let items: [AdminInventoryItem]
    let rows: @Sendable (String?) async -> [AdminInventoryMovement]
    func listInventory(branchId: String?, activityId: String, query: String?) async throws -> [AdminInventoryItem] { items }
    func listMovements(branchId: String, catalogItemId: String, warehouseId: String?) async throws -> [AdminInventoryMovement] { await rows(warehouseId) }
    func updatePolicy(catalogItemId: String, input: AdminInventoryPolicyInput) async throws { throw URLError(.unsupportedURL) }
    func adjust(_ input: AdminInventoryAdjustmentInput) async throws -> AdminInventoryAdjustmentResult { throw URLError(.unsupportedURL) }
}

extension AdminInventoryViewModelTests {
    private func isolatedJournal() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("inventory-retry-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    private func retryReceipt(_ input: AdminInventoryAdjustmentInput, replay: Bool = true, warehouse: String? = nil) throws -> Data {
        let w = warehouse ?? input.warehouseId ?? ""
        let balance: [String: String] = ["id": input.balanceId!, "branchId": input.branchId, "itemId": input.catalogItemId, "warehouseId": w]
        let movement: [String: String] = ["id": "m-actual", "branchId": input.branchId, "catalogItemId": input.catalogItemId,
            "warehouseId": w, "occurredAt": "2026-11-30T14:00:00Z", "quantity": input.quantity]
        return try JSONSerialization.data(withJSONObject: ["balance": balance, "movement": movement, "idempotencyReplayed": replay])
    }

    func testLostAdjustmentResponseSurvivesReopeningAndReusesTheSameCommand() async throws {
        let folder = try isolatedJournal(), b = balance(2, warehouse: "cocina")
        let input = command(b), receipt = try retryReceipt(input)
        let lock = NSLock()
        var keys: [String] = []
        let fixture = InventoryPageFixture { request in
            lock.lock(); defer { lock.unlock() }
            let key = try XCTUnwrap(request.value(forHTTPHeaderField: "Idempotency-Key"))
            keys.append(key)
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
            if keys.count == 1 { throw URLError(.networkConnectionLost) }
            return (200, receipt)
        }
        defer { fixture.close() }
        let first = fixture.repository(at: folder)
        do { _ = try await first.adjust(input); XCTFail("La respuesta debía perderse") } catch {}
        let reopened = fixture.repository(at: folder)
        let stored = try await reopened.pendingAdjustment(for: b.id)
        let pending = try XCTUnwrap(stored)
        XCTAssertEqual(pending.input, input)
        var edited = input; edited.requestId = UUID().uuidString; edited.quantity = "15"
        do { _ = try await reopened.adjust(edited); XCTFail("Debe conservar el ajuste pendiente") } catch {}
        do { _ = try await reopened.adjust(input); XCTFail("El reintento debe ser explícito") } catch {}
        XCTAssertEqual(fixture.requests, 1)
        let result = try await reopened.retry(pending)
        XCTAssertTrue(result.idempotencyReplayed)
        XCTAssertEqual(result.balance.id, b.id)
        XCTAssertEqual(keys, [input.requestId, input.requestId])
        let cleared = try await first.pendingAdjustment(for: b.id)
        XCTAssertNil(cleared)
    }

    func testUncertainAdjustmentIsIsolatedByAccountServerAndBalance() async throws {
        let folder = try isolatedJournal(), b = balance(2, warehouse: "cocina")
        let input = command(b), tokens = InMemoryAuthTokenStore(tokens: inventorySession("original"))
        let fixture = InventoryPageFixture(tokens: tokens) { _ in throw URLError(.timedOut) }
        defer { fixture.close() }
        let repo = fixture.repository(at: folder)
        do { _ = try await repo.adjust(input); XCTFail("Debe quedar pendiente") } catch {}
        let old = try await repo.pendingAdjustment(for: b.id)
        let pending = try XCTUnwrap(old)
        let anotherBalance = try await repo.pendingAdjustment(for: UUID().uuidString)
        XCTAssertNil(anotherBalance)
        fixture.organizations.selectOrganization(id: "otra")
        let foreign = try await repo.pendingAdjustment(for: b.id)
        XCTAssertNil(foreign)
        do { _ = try await repo.retry(pending); XCTFail("Cuenta distinta") } catch {}
        do { try await repo.acknowledge(pending); XCTFail("Cuenta distinta") } catch {}
        fixture.organizations.selectOrganization(id: "org-matriz")
        let anotherServer = InventoryPageFixture { _ in XCTFail("Servidor distinto"); throw URLError(.cancelled) }
        defer { anotherServer.close() }
        let other = anotherServer.repository(at: folder)
        let foreignServer = try await other.pendingAdjustment(for: b.id)
        XCTAssertNil(foreignServer)
        do { _ = try await other.retry(pending); XCTFail("Servidor distinto") } catch {}
        try tokens.saveTokens(inventorySession("renovada"))
        let restored = try await repo.pendingAdjustment(for: b.id)
        XCTAssertEqual(restored, pending)
        XCTAssertEqual(fixture.requests, 1)
    }

    func testLateUnauthorizedAdjustmentResponsePreservesNewLoginAndPendingKey() async throws {
        let folder = try isolatedJournal(), b = balance(2, warehouse: "cocina")
        let tokens = InMemoryAuthTokenStore(tokens: inventorySession("antes"))
        let fixture = InventoryPageFixture(tokens: tokens) { _ in
            try tokens.saveTokens(inventorySession("despues"))
            return (401, Data(#"{"error":"AUTHORIZATION_REQUIRED"}"#.utf8))
        }
        defer { fixture.close() }
        let repo = fixture.repository(at: folder)
        do { _ = try await repo.adjust(command(b)); XCTFail("Se aceptó una respuesta de otra sesión") }
        catch { XCTAssertEqual(error as? APICommandError, .contextChanged) }
        XCTAssertEqual(try tokens.readTokens()?.sessionId, "despues")
        let stored = try await repo.pendingAdjustment(for: b.id)
        XCTAssertNotNil(stored)
        XCTAssertEqual(fixture.requests, 1)
    }

    func testDefinitiveRefusalAllowsCorrectionAndWrongReceiptKeepsPending() async throws {
        let folder = try isolatedJournal(), b = balance(2, warehouse: "cocina")
        let input = command(b), wrong = try retryReceipt(input, warehouse: "otra")
        var calls = 0
        let fixture = InventoryPageFixture { _ in
            calls += 1
            if calls == 1 { return (403, Data(#"{"error":"BUSINESS_INVENTORY_ADJUST_ACCESS_DENIED"}"#.utf8)) }
            return (200, wrong)
        }
        defer { fixture.close() }
        let repo = fixture.repository(at: folder)
        do { _ = try await repo.adjust(input); XCTFail() } catch {}
        let refused = try await repo.pendingAdjustment(for: b.id)
        XCTAssertNil(refused)
        var second = input; second.requestId = UUID().uuidString.lowercased()
        do { _ = try await repo.adjust(second); XCTFail("No corresponde a la bodega") } catch {}
        let unresolved = try await repo.pendingAdjustment(for: b.id)
        let pending = try XCTUnwrap(unresolved)
        XCTAssertEqual(pending.input.requestId, second.requestId)
        try await repo.acknowledge(pending)
        let reviewed = try await repo.pendingAdjustment(for: b.id)
        XCTAssertNil(reviewed)
        XCTAssertEqual(fixture.requests, 2)
    }

    func testExpiredUnconfirmedAdjustmentRequiresHistoryReviewWithoutAnotherPost() async throws {
        let folder = try isolatedJournal(), b = balance(2, warehouse: "cocina")
        let input = command(b)
        let fixture = InventoryPageFixture { _ in XCTFail("No debe enviar el ajuste vencido"); throw URLError(.cancelled) }
        defer { fixture.close() }
        let repo = fixture.repository(at: folder), context = try repo.api.adjustmentContext()
        let ticket = try repo.adjustmentJournal.begin(input, in: context, now: Date().addingTimeInterval(-31 * 86400))
        try repo.adjustmentJournal.finish(ticket, resolved: false)
        do { _ = try await repo.retry(ticket.record); XCTFail() } catch {}
        let old = try await repo.pendingAdjustment(for: b.id)
        XCTAssertEqual(old?.input, input)
        try await repo.acknowledge(ticket.record)
        XCTAssertEqual(fixture.requests, 0)
    }

    func testUnreadableJournalAndConcurrentAttemptsDoNotIssueAnExtraPost() async throws {
        let folder = try isolatedJournal(), b = balance(2, warehouse: "cocina")
        let fixture = InventoryPageFixture { _ in XCTFail("No debe publicar"); throw URLError(.cancelled) }
        defer { fixture.close() }
        let repo = fixture.repository(at: folder), context = try repo.api.adjustmentContext(), input = command(b)
        let lease = try repo.adjustmentJournal.begin(input, in: context)
        do { _ = try await repo.retry(lease.record); XCTFail("Otro envío sigue en curso") } catch {}
        do { try await repo.acknowledge(lease.record); XCTFail("No debe borrar una operación en curso") } catch {}
        try repo.adjustmentJournal.finish(lease, resolved: true)
        try Data("incompleto".utf8).write(to: folder.appendingPathComponent("pending.json"))
        do { _ = try await repo.adjust(input); XCTFail("El registro no se puede leer") } catch {}
        XCTAssertEqual(fixture.requests, 0)
    }
}

extension AdminInventoryViewModelTests {
    func testInventoryScreenRestoresThePendingAdjustmentAndConfirmsItOnce() async throws {
        let folder = try isolatedJournal(), b = balance(2, warehouse: "cocina")
        let input = command(b), receipt = try retryReceipt(input)
        let list = try JSONSerialization.data(withJSONObject: ["stock": [
            ["id": b.id, "itemId": b.catalogItemId, "branchId": input.branchId, "warehouseId": "cocina",
             "tracksInventory": true, "stockUnit": input.unitCode] as [String:Any]
        ], "hasMore":false] as [String:Any])
        var writes = 0
        let fixture = InventoryPageFixture(maxRequests: 12) { request in
            if request.httpMethod == "GET" {
                if request.url?.path.hasSuffix("/movements") == true { return (200, Data(#"{"movements":[]}"#.utf8)) }
                return (200,list)
            }
            writes += 1
            XCTAssertEqual(request.value(forHTTPHeaderField: "Idempotency-Key"),input.requestId)
            if writes == 1 { throw URLError(.networkConnectionLost) }
            return (200,receipt)
        }
        defer { fixture.close() }
        let first = scopeModel(fixture.repository(at: folder))
        await first.refresh()
        let ok = await first.adjust(input)
        XCTAssertFalse(ok)
        XCTAssertEqual(first.pendingAdjustments[b.id]?.input,input)
        let reopened = scopeModel(fixture.repository(at: folder))
        await reopened.refresh()
        await reopened.loadPendingAdjustment(for: b.id)
        let pending = try XCTUnwrap(reopened.pendingAdjustments[b.id])
        let done = await reopened.retry(pending)
        XCTAssertTrue(done)
        XCTAssertNil(reopened.pendingAdjustments[b.id])
        XCTAssertNotNil(reopened.successMessage)
        XCTAssertEqual(writes,2)
    }

    func testLatePendingReadCannotRestoreAnAlreadyConfirmedAdjustment() async throws {
        let b = balance(2,warehouse: "cocina"), input = command(b)
        let record = AdminPendingInventoryAdjustment(server: "http://localhost", organization: "org", operatorId: "op", input: input, createdAt: Date())
        let movement = inventoryMovement(catalogItemId: b.catalogItemId, before: "4", after: "6", warehouse: b.warehouseId)
        let wait = InventoryTestPause()
        let repo = InventoryScopeRepository(list: { _,_ in [b] },adjustment: { _ in
            AdminInventoryAdjustmentResult(balance: b,movement: movement,idempotencyReplayed: true)
        },readPending: { _ in await wait.park(); return record })
        let model = scopeModel(repo)
        await model.refresh()
        let old = Task { await model.loadPendingAdjustment(for: b.id) }
        await wait.started()
        let ok = await model.retry(record)
        XCTAssertTrue(ok)
        await wait.release()
        await old.value
        XCTAssertNil(model.pendingAdjustments[b.id])
    }
}

extension AdminInventoryViewModelTests {
    private func warehouse(_ id: String, _ code: String, branch: String = "br_main") -> AdminInventoryWarehouse {
        AdminInventoryWarehouse(id: id, branchId: branch, code: code, name: code, isDefault: id == "principal")
    }

    func testWarehouseSelectionFiltersBalancesAndKeepsTheBranchReadiness() async {
        let a = balance(1, warehouse: "principal"), b = balance(2, warehouse: "cocina")
        let repo = AdminInventoryTestRepository(items: [a,b])
        let kitchen = warehouse("cocina","COC"), empty = warehouse("terraza","TER")
        repo.warehouses = { _ in [kitchen, empty] }
        let model = scopeModel(repo)
        await model.refresh()
        await model.loadWarehouses()
        let branchReadiness = model.readiness
        model.selectWarehouse(kitchen)
        XCTAssertEqual(model.visibleItems.map(\.id), [b.id])
        XCTAssertEqual(model.readiness, branchReadiness)
        model.query = "sin coincidencias"
        XCTAssertTrue(model.visibleItems.isEmpty)
        model.query = ""
        model.selectWarehouse(empty)
        XCTAssertTrue(model.visibleItems.isEmpty)
        XCTAssertTrue(model.hasActiveFilters)
        model.clearFilters()
        XCTAssertEqual(Set(model.visibleItems.map(\.id)), [a.id, b.id])
        XCTAssertFalse(model.hasActiveFilters)
    }

    func testChangingBranchDropsSelectionAndIgnoresLateWarehouseResponse() async {
        let pause = InventoryTestPause()
        let repo = AdminInventoryTestRepository(items: [])
        let old = warehouse("antigua","ANT"), newer = warehouse("nueva","NUE",branch: "br_other")
        repo.warehouses = { _ in [old] }
        let model = scopeModel(repo)
        await model.loadWarehouses(); model.selectWarehouse(old)
        XCTAssertEqual(model.selectedWarehouse, old)
        repo.warehouses = { branch in
            if branch == "br_main" { await pause.park(); return [old] }
            return [newer]
        }
        let loading = Task { await model.loadWarehouses() }; await pause.started()
        model.selectedBranchId = "br_other"
        XCTAssertNil(model.selectedWarehouse)
        await model.loadWarehouses(); await pause.release(); await loading.value
        guard case let .ready(options) = model.warehouseDirectory else { return XCTFail("Faltan bodegas") }
        XCTAssertEqual(options,[newer])
        model.selectWarehouse(old); XCTAssertNil(model.selectedWarehouse)
    }

    func testWarehouseReadFailureCanRetryAndPreservesStock() async {
        let row = balance(1, warehouse: "principal")
        let option = warehouse("principal","MAIN")
        let repo = AdminInventoryTestRepository(items: [row])
        repo.warehouses = { _ in throw URLError(.notConnectedToInternet) }
        let model = scopeModel(repo); await model.refresh(); await model.loadWarehouses()
        guard case .failed = model.warehouseDirectory else { return XCTFail("Faltó el error de consulta") }
        XCTAssertEqual(model.items, [row]); XCTAssertNil(model.errorMessage)
        repo.warehouses = { _ in [option] }
        await model.loadWarehouses(); model.selectWarehouse(option)
        XCTAssertEqual(model.selectedWarehouse, option)
        repo.warehouses = { _ in [] }
        await model.loadWarehouses(); XCTAssertNil(model.selectedWarehouse)
    }

    func testDirectoryUsesAuthenticatedBranchPagesAndPreservesDefaultAndNames() async throws {
        let fixture = InventoryPageFixture(maxRequests: 2) { request in
            XCTAssertEqual(request.httpMethod,"GET")
            XCTAssertNotNil(request.value(forHTTPHeaderField: "Authorization"))
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Organization-Id"),"org-matriz")
            XCTAssertEqual(request.url?.path,"/api/v1/business/inventory/warehouses")
            let params = URLComponents(url: try XCTUnwrap(request.url), resolvingAgainstBaseURL: false)?.queryItems ?? []
            XCTAssertEqual(params.first { $0.name == "branchId" }?.value, "br_main")
            XCTAssertEqual(params.first { $0.name == "limit" }?.value, "100")
            if let after = params.first(where: { $0.name == "after" }) {
                XCTAssertEqual(after.value,"B099")
                return (200, try warehousePageData(100..<101))
            }
            return (200, try warehousePageData(0..<100, next: "B099"))
        }
        defer { fixture.close() }
        let rows = try await fixture.repository(at: FileManager.default.temporaryDirectory).listWarehouses(branchId: "br_main")
        XCTAssertEqual(rows.count,101)
        XCTAssertEqual(rows.first?.name, "Bodega 0")
        XCTAssertEqual(rows.first?.isDefault,true)
        XCTAssertEqual(rows.last?.id,"w100")
        XCTAssertEqual(fixture.requests,2)
    }

    func testDirectoryRejectsMixedBranchesDuplicatesAndInvalidPagination() async throws {
        let good: [String:Any] = ["id":"w","branchId":"br_main","code":"A","name":"Principal","isDefault":true]
        func with(_ key: String, _ value: String) -> [String:Any] { var row = good; row[key] = value; return row }
        let pages: [[String:Any]] = [
            ["warehouses":[with("branchId","otra")],"nextCursor":NSNull()],
            ["warehouses":[good,with("code","B")],"nextCursor":NSNull()],
            ["warehouses":[with("code","a")],"nextCursor":NSNull()],
            ["warehouses":[good],"nextCursor":"A"],
            ["warehouses":[good]]
        ]
        for page in pages {
            let data = try JSONSerialization.data(withJSONObject: page)
            let fixture = InventoryPageFixture(maxRequests: 1) { _ in (200,data) }
            defer { fixture.close() }
            do {
                _ = try await fixture.repository(at: FileManager.default.temporaryDirectory).listWarehouses(branchId: "br_main")
                XCTFail("Se aceptó una página incompleta")
            } catch { XCTAssertEqual(fixture.requests,1) }
        }
    }

    func testDirectorySessionChangeDiscardsTheResponse() async throws {
        let organizations = InMemoryOrganizationSelectionStore(selectedOrganizationId: "org-matriz")
        let fixture = InventoryPageFixture(organizations: organizations) { _ in
            organizations.selectOrganization(id: "org-nueva")
            return (200, try warehousePageData(0..<1))
        }
        defer { fixture.close() }
        do {
            _ = try await fixture.repository(at: FileManager.default.temporaryDirectory).listWarehouses(branchId: "br_main")
            XCTFail("Cambió la organización")
        } catch { XCTAssertEqual(fixture.requests,1) }
    }
}

private func warehousePageData(_ numbers: Range<Int>, next: String? = nil) throws -> Data {
    let rows: [[String:Any]] = numbers.map { n in
        ["id":"w\(n)","branchId":"br_main","code":String(format:"B%03d",n),"name":"Bodega \(n)","isDefault":n == 0]
    }
    return try JSONSerialization.data(withJSONObject:["warehouses":rows,"nextCursor":next as Any? ?? NSNull()])
}

private func inventoryLotRow(_ n: Int, expires: String? = nil) -> [String: Any] {
    ["id": inventoryBalanceID(n), "code": "L-\(n)", "status": n == 1 ? "QUARANTINED" : "AVAILABLE",
     "expiresOn": expires as Any? ?? NSNull(), "onHand": "1.000000000000", "reserved": "0.250000000000",
     "available": "0.750000000000", "unit": "kg"]
}

private func inventoryLotPage(_ rows: [[String: Any]], next: String? = nil, warehouse: String = "cocina") throws -> Data {
    try JSONSerialization.data(withJSONObject: ["balanceId": inventoryBalanceID(2), "branchId": "br_main",
        "warehouseId": warehouse, "lots": rows, "nextCursor": next as Any? ?? NSNull()])
}

extension AdminInventoryViewModelTests {
    func testLotPagesKeepOneBalanceAndOrderCivilDatesBeforeUndatedLots() async throws {
        let fixture = InventoryPageFixture(maxRequests: 2) { request in
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertNotNil(request.value(forHTTPHeaderField: "Authorization"))
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Organization-Id"), "org-matriz")
            let url = try XCTUnwrap(request.url)
            XCTAssertEqual(url.path, "/api/v1/business/inventory/balances/\(inventoryBalanceID(2))/lots")
            let params = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            func parameter(_ key: String) -> String? { params.first { $0.name == key }?.value }
            XCTAssertEqual(parameter("branchId"), "br_main"); XCTAssertEqual(parameter("warehouseId"), "cocina")
            XCTAssertEqual(parameter("limit"), "100")
            if let cursor = parameter("after") {
                XCTAssertEqual(cursor, inventoryBalanceID(100))
                return (200, try inventoryLotPage([inventoryLotRow(101, expires: "2028-02-29")]))
            }
            return (200, try inventoryLotPage((1...100).map { inventoryLotRow($0, expires: $0 == 2 ? "2029-01-02" : nil) }, next: inventoryBalanceID(100)))
        }
        defer { fixture.close() }
        let rows = try await fixture.repository(at: FileManager.default.temporaryDirectory)
            .listLots(balanceId: inventoryBalanceID(2), branchId: "br_main", warehouseId: "cocina")
        XCTAssertEqual(rows.count, 101); XCTAssertEqual(fixture.requests, 2)
        XCTAssertEqual(Array(rows.prefix(3).map(\.code)), ["L-101","L-2","L-1"])
        XCTAssertEqual(rows[0].expiryTitle, "29/02/2028"); XCTAssertEqual(rows[2].expiryTitle, "Sin fecha registrada")
        XCTAssertEqual(rows[2].status.title, "En cuarentena")
        XCTAssertEqual(AdminInventoryNumberFormatter.format(rows[2].available), "0,75")
    }

    func testLotResponseRejectsWrongWarehouseDuplicateIdInvalidDatesAndAmounts() async throws {
        let row = inventoryLotRow(1)
        var noDate = row; noDate.removeValue(forKey: "expiresOn")
        var badAmount = row; badAmount["available"] = "desconocido"
        let pages = try [inventoryLotPage([row],warehouse: "principal"), inventoryLotPage([row,row]),
                         inventoryLotPage([inventoryLotRow(1, expires: "2027-02-29")]), inventoryLotPage([badAmount]),
                         inventoryLotPage([noDate]), inventoryLotPage([row],next: inventoryBalanceID(1))]
        for data in pages {
            let fixture = InventoryPageFixture(maxRequests: 1) { _ in (200,data) }
            defer { fixture.close() }
            do {
                _ = try await fixture.repository(at: FileManager.default.temporaryDirectory)
                    .listLots(balanceId: inventoryBalanceID(2), branchId: "br_main", warehouseId: "cocina")
                XCTFail("Se aceptó un lote o una página inválidos")
            } catch { XCTAssertEqual(fixture.requests, 1) }
        }
    }

    func testLotPagesDropFirstPageIfOrganizationChangesDuringTheSecond() async throws {
        let org = InMemoryOrganizationSelectionStore(selectedOrganizationId: "org-matriz")
        let fixture = InventoryPageFixture(organizations: org) { request in
            if request.url?.query?.contains("after=") == true {
                org.selectOrganization(id: "org-otra")
                return (200, try inventoryLotPage([inventoryLotRow(101)]))
            }
            return (200, try inventoryLotPage((1...100).map { inventoryLotRow($0) },next: inventoryBalanceID(100)))
        }
        defer { fixture.close() }
        do {
            _ = try await fixture.repository(at: FileManager.default.temporaryDirectory)
                .listLots(balanceId: inventoryBalanceID(2), branchId: "br_main", warehouseId: "cocina")
            XCTFail("Se publicó una lectura de la sesión anterior")
        } catch { XCTAssertEqual(fixture.requests, 2) }
    }

    func testLotDetailClearsOldRequestAfterChangingBranchAndReturning() async throws {
        let pause = InventoryTestPause(), balance = balance(2,warehouse: "cocina")
        let repo = AdminInventoryTestRepository(items: [balance])
        let stale = try JSONDecoder().decode(AdminInventoryLot.self, from: JSONSerialization.data(withJSONObject: inventoryLotRow(1)))
        repo.lots = { _,_,_ in await pause.park(); return [stale] }
        let model = scopeModel(repo)
        await model.refresh()
        let first = Task { await model.loadLots(for: balance.id) }
        await pause.started()
        model.selectedBranchId = "br_otra"; model.selectedBranchId = "br_main"
        XCTAssertTrue(model.lotStates.isEmpty)
        await model.refresh(); repo.lots = { _,_,_ in [] }
        await model.loadLots(for: balance.id); await pause.release(); await first.value
        guard case .ready(let rows) = model.lotStates[balance.id] else { return XCTFail("No se leyó la selección vigente") }
        XCTAssertTrue(rows.isEmpty)
    }

    func testLotDetailCanRetryOnTheSameStockBalance() async throws {
        let balance = balance(2,warehouse: "cocina"), repo = AdminInventoryTestRepository(items: [])
        repo.items = [balance]; repo.lots = { _,_,_ in throw URLError(.notConnectedToInternet) }
        let model = scopeModel(repo)
        await model.refresh(); await model.loadLots(for: balance.id)
        guard case .failed = model.lotStates[balance.id] else { return XCTFail("Falta el error recuperable") }
        let good = try JSONDecoder().decode(AdminInventoryLot.self, from: JSONSerialization.data(withJSONObject: inventoryLotRow(1)))
        repo.lots = { id, branch, warehouse in
            XCTAssertEqual(id, balance.id); XCTAssertEqual(branch,"br_main"); XCTAssertEqual(warehouse,"cocina")
            return [good]
        }
        await model.loadLots(for: balance.id)
        guard case .ready(let rows) = model.lotStates[balance.id] else { return XCTFail("No se recuperó la lectura") }
        XCTAssertEqual(rows,[good]); XCTAssertEqual(model.items,[balance])
    }
}

private func trackedUnitData(_ n: Int, lot: String? = nil, type: String = "SERIAL", status: String = "AVAILABLE") -> [String: Any] {
    ["id":inventoryBalanceID(n), "type":type, "status":status, "identifier":"Prueba-\(n)",
     "lotBalanceId":lot as Any? ?? NSNull(), "lotCode":lot == nil ? NSNull() as Any : "Café-A"]
}

private func trackedPageData(rows: [[String: Any]], lot: String? = nil, cursor: String? = nil,
                            balance: String = inventoryBalanceID(2), branch: String = "br_main", warehouse: String = "cocina") throws -> Data {
    try JSONSerialization.data(withJSONObject: ["balanceId":balance,"branchId":branch,"warehouseId":warehouse,
        "lotBalanceId":lot as Any? ?? NSNull(),"nextCursor":cursor as Any? ?? NSNull(),"units":rows])
}

extension AdminInventoryViewModelTests {
    func testTrackedUnitsReadBothRoutesWithExactWarehouseAndLocalLotAndFollowCursor() async throws {
        let lot = inventoryBalanceID(73), balance = inventoryBalanceID(2)
        for filter in [nil,lot] {
            let fixture = InventoryPageFixture(maxRequests: 2) { request in
                XCTAssertEqual(request.httpMethod,"GET")
                XCTAssertEqual(request.value(forHTTPHeaderField: "X-Organization-Id"),"org-matriz")
                XCTAssertNotNil(request.value(forHTTPHeaderField: "Authorization"))
                let url = try XCTUnwrap(request.url)
                let nested = filter.map { "/lots/" + $0 } ?? ""
                XCTAssertEqual(url.path,"/api/v1/business/inventory/balances/\(balance)\(nested)/tracked-units")
                let params = URLComponents(url: url,resolvingAgainstBaseURL: false)?.queryItems ?? []
                func parameter(_ k: String) -> String? { params.first { $0.name == k }?.value }
                XCTAssertEqual(parameter("branchId"),"br_main"); XCTAssertEqual(parameter("warehouseId"),"cocina")
                XCTAssertEqual(parameter("limit"),"100")
                if let cursor = parameter("after") {
                    XCTAssertEqual(cursor,inventoryBalanceID(100))
                    return (200, try trackedPageData(rows:[trackedUnitData(101,lot:filter,type:"CUSTOM",status:"TRANSFERRED")],lot:filter))
                }
                return (200, try trackedPageData(rows:(1...100).map { trackedUnitData($0,lot:filter) },lot:filter,cursor:inventoryBalanceID(100)))
            }
            defer { fixture.close() }
            let rows = try await fixture.repository(at: FileManager.default.temporaryDirectory).listTrackedUnits(
                scope:.init(balanceId: balance,lotBalanceId: filter),branchId:"br_main",warehouseId:"cocina")
            XCTAssertEqual(rows.count,101); XCTAssertEqual(fixture.requests,2)
            XCTAssertEqual(rows.last?.status.title,"Transferida"); XCTAssertEqual(rows.first?.lotBalanceId,filter)
        }
    }

    func testTrackedUnitsRejectMixedContextInvalidIdsAndIncompletePages() async throws {
        let lot = inventoryBalanceID(60), row = trackedUnitData(1,lot:lot)
        var invalidId = row; invalidId["id"] = "not-a-unit"
        var missingLot = row; missingLot.removeValue(forKey:"lotBalanceId")
        var missingCode = row; missingCode["lotCode"] = NSNull()
        var invalidType = row; invalidType["type"] = "UNKNOWN"
        let pages = try [trackedPageData(rows:[row],lot:lot,branch:"otra"),trackedPageData(rows:[row],lot:lot,warehouse:"principal"),
                         trackedPageData(rows:[row],lot:lot,balance:inventoryBalanceID(9)),trackedPageData(rows:[row],lot:nil),
                         trackedPageData(rows:[trackedUnitData(1)],lot:lot),trackedPageData(rows:[row,row],lot:lot),
                         trackedPageData(rows:[row],lot:lot,cursor:inventoryBalanceID(1)),trackedPageData(rows:[invalidId],lot:lot),
                         trackedPageData(rows:[missingLot],lot:lot),trackedPageData(rows:[missingCode],lot:lot),
                         trackedPageData(rows:[invalidType],lot:lot)]
        for data in pages {
            let fixture = InventoryPageFixture(maxRequests:1) { _ in (200,data) }; defer { fixture.close() }
            do {
                _ = try await fixture.repository(at: FileManager.default.temporaryDirectory).listTrackedUnits(
                    scope:.init(balanceId:inventoryBalanceID(2),lotBalanceId:lot),branchId:"br_main",warehouseId:"cocina")
                XCTFail("Se publicó una lectura inconsistente")
            } catch { XCTAssertEqual(fixture.requests,1) }
        }
        let unused = InventoryPageFixture(maxRequests:0) { _ in throw URLError(.badURL) }
        defer { unused.close() }
        do {
            _ = try await unused.repository(at: FileManager.default.temporaryDirectory).listTrackedUnits(
                scope:.init(balanceId:inventoryBalanceID(2),lotBalanceId:"bad/id"),branchId:"br_main",warehouseId:"cocina")
            XCTFail("Se aceptó un identificador de lote inválido")
        } catch { XCTAssertEqual(unused.requests,0) }
    }

    func testTrackedUnitsDropEveryPageIfSessionChangesDuringTheLastRead() async throws {
        let org = InMemoryOrganizationSelectionStore(selectedOrganizationId:"org-matriz")
        let fixture = InventoryPageFixture(maxRequests:2, organizations:org) { request in
            if request.url?.query?.contains("after=") == true {
                org.selectOrganization(id:"org-nueva")
                return (200,try trackedPageData(rows:[trackedUnitData(101)]))
            }
            return (200,try trackedPageData(rows:(1...100).map { trackedUnitData($0) },cursor:inventoryBalanceID(100)))
        }
        defer { fixture.close() }
        do {
            _ = try await fixture.repository(at: FileManager.default.temporaryDirectory).listTrackedUnits(
                scope:.init(balanceId:inventoryBalanceID(2)),branchId:"br_main",warehouseId:"cocina")
            XCTFail("Se mezclaron sesiones")
        } catch { XCTAssertEqual(fixture.requests,2) }
    }

    func testTrackedUnitsSearchIdentifiersAndLotsAndPreserveRecordedStatuses() throws {
        let lot = inventoryBalanceID(42)
        let types = ["SERIAL","IMEI","MAC","CUSTOM"]
        let statuses = ["AVAILABLE","RESERVED","SOLD","TRANSFERRED","DAMAGED","LOST","VOIDED"]
        let titles = ["Disponible","Reservada","Vendida","Transferida","Dañada","Extraviada","Anulada"]
        for (index, status) in statuses.enumerated() {
            let data = try JSONSerialization.data(withJSONObject:trackedUnitData(17,lot:lot,type:types[index % 4],status:status))
            let unit = try JSONDecoder().decode(AdminInventoryTrackedUnit.self,from:data)
            XCTAssertEqual(unit.status.title,titles[index]); XCTAssertEqual(unit.type.rawValue,types[index % 4])
            XCTAssertTrue(unit.matches("prUEBA-17")); XCTAssertTrue(unit.matches(" cafe- ")); XCTAssertTrue(unit.matches(""))
            XCTAssertFalse(unit.matches("otra"))
        }
    }

    func testTrackedUnitsKeepLotAndBalanceResultsSeparateAcrossRetriesAndDeparture() async throws {
        let pause = InventoryTestPause(), row = balance(2,warehouse:"cocina")
        let all = AdminInventoryUnitScope(balanceId:row.id), lot = AdminInventoryUnitScope(balanceId:row.id,lotBalanceId:inventoryBalanceID(4))
        let one = try JSONDecoder().decode(AdminInventoryTrackedUnit.self,
            from:JSONSerialization.data(withJSONObject:trackedUnitData(3,lot:lot.lotBalanceId)))
        let repo = AdminInventoryTestRepository(items:[row]), model = scopeModel(repo)
        await model.refresh()
        repo.units = { selection, branch, warehouse in
            XCTAssertEqual(branch,"br_main"); XCTAssertEqual(warehouse,"cocina")
            if selection == all { await pause.park(); return [one] }
            throw URLError(.notConnectedToInternet)
        }
        let old = Task { await model.loadTrackedUnits(all) }; await pause.started()
        await model.loadTrackedUnits(lot)
        guard case .failed = model.unitStates[lot] else { return XCTFail("Faltó el error del lote") }
        repo.units = { selection,_,_ in XCTAssertEqual(selection,lot); return [] }
        await model.loadTrackedUnits(lot)
        guard case .ready(let empty) = model.unitStates[lot] else { return XCTFail("Faltó la lectura vacía") }
        XCTAssertTrue(empty.isEmpty)
        model.clearTrackedUnits(all)
        await pause.release(); await old.value
        XCTAssertNil(model.unitStates[all]); XCTAssertNotNil(model.unitStates[lot])
    }

    func testTrackedUnitsIgnoreOutstandingReadAfterChangingBranchAndReturning() async throws {
        let pause = InventoryTestPause(), row = balance(2,warehouse:"cocina")
        let repo = AdminInventoryTestRepository(items:[row]), model = scopeModel(repo)
        let scope = AdminInventoryUnitScope(balanceId:row.id)
        let one = try JSONDecoder().decode(AdminInventoryTrackedUnit.self,
            from:JSONSerialization.data(withJSONObject:trackedUnitData(7)))
        repo.units = { _,_,_ in await pause.park(); return [one] }
        await model.refresh()
        let first = Task { await model.loadTrackedUnits(scope) }; await pause.started()
        model.selectedBranchId = "otra"; model.selectedBranchId = "br_main"
        XCTAssertNil(model.unitStates[scope]); await model.refresh()
        repo.units = { _,_,_ in [] }; await model.loadTrackedUnits(scope)
        await pause.release(); await first.value
        guard case .ready(let rows) = model.unitStates[scope] else { return XCTFail("Falta la lista vigente") }
        XCTAssertTrue(rows.isEmpty)
    }
}

extension AdminInventoryViewModelTests {
    private var countDate: String { "2026-12-13T20:00:00.000000Z" }
    private var countPending: PendingPhysicalCount {
        PendingPhysicalCount(sessionId:"10000000-0000-4000-8000-000000000001",requestId:"10000000-0000-4000-8000-000000000002",
            document:"DOC-04",original:"10",counted:"3.25",reason:"Control de la bodega",
            submittedAt:"2026-12-13T19:50:00.000000Z",expiresAt:"2027-01-12T19:50:00.000000Z",
            isRequester:false,canDecide:true,sourceCurrent:true)
    }
    private func countBalance(_ pending: PendingPhysicalCount?=nil,
                              block: PhysicalCountBalance.Block?=nil) -> PhysicalCountBalance {
        PhysicalCountBalance(balanceId:"20000000-0000-4000-8000-000000000001",branchId:"br_1",branchName:"Centro",
            warehouseId:"wh_2",warehouseName:"Cocina",unitCode:"kg",balanceVersion:7,unitVersion:1,scale:3,
            onHand:"10",reserved:"2.25",damaged:"1",blocked:block,occupied:pending != nil,pending:pending)
    }
    private func countItem() -> AdminCatalogControlItem {
        AdminCatalogControlItem(id:"item_1",name:"Café",localName:"Café",sku:"A",
            type:"PRODUCT",status:"ACTIVE",sourceType:"MANUAL",version:4,priceAmount:"10",currency:"USD",
            branchId:"br_1",branchName:"Centro",activityId:"act_1",activityName:"Tienda",unitCode:"kg",
            templateReference:nil,globalCatalogId:nil,visibility:"PRIVATE",validFrom:"2026-01-01",validUntil:nil,
            effectiveNow:true,updatedAt:countDate)
    }

    func testCountQuantitiesPreservePrecisionProtectReservationsAndAcceptZero() throws {
        XCTAssertEqual(CountWire.normalized(" 0,000 ",scale:0),"0")
        XCTAssertEqual(CountWire.normalized("12,0500",scale:2),"12.05")
        XCTAssertEqual(CountWire.delta(from:"0.000000000001",to:"0"),"-0.000000000001")
        XCTAssertEqual(CountWire.delta(from:"-1.25",to:"3"),"4.25")
        XCTAssertEqual(CountWire.delta(from:"99999999999999999999999999.999999999999",to:"99999999999999999999999999.999999999998"),"-0.000000000001")
        for value in ["","01","1e2","0.0000000000001","-0","-2","9.1256","1,2.0","1\n2","1 000"] {
            XCTAssertNil(CountWire.normalized(value,scale:3))
        }
        let b=countBalance()
        XCTAssertTrue(b.accepts("3.25")); XCTAssertFalse(b.accepts("3.249")); XCTAssertFalse(b.accepts("10"))
        XCTAssertFalse(countBalance(block:.trace).accepts("9"))
        XCTAssertFalse(countBalance(block:.unit).accepts("9"))
        XCTAssertNil(b.input(version:4,action:.submit,document:"sin espacios",amount:"9"))
        let input=try XCTUnwrap(b.input(version:4,action:.submit,document:"C-3/10",amount:"9"))
        XCTAssertEqual(input["balanceId"],b.id); XCTAssertEqual(input["warehouseId"],"wh_2")
        XCTAssertEqual(input["branchId"],"br_1"); XCTAssertEqual(input["requestId"],"")
        XCTAssertEqual(input["balanceVersion"],"7")
    }

    func testCountContextRefusesWrongBranchCursorScopeAndDuplicateRows() throws {
        let b=countBalance(countPending)
        let now=try XCTUnwrap(AdminCatalogControlWire.timestamp(countDate))
        let page=PhysicalCountPage(itemId:"item_1",after:"",expectedVersion:4,approvalPolicy:.defined,approvalVersion:1,balances:[b],next:nil)
        let data=try JSONEncoder().encode(page)
        try JSONDecoder().decode(PhysicalCountPage.self,from:data).validate(item:countItem(),cursor:"",at:now)
        XCTAssertThrowsError(try page.validate(item:countItem(),cursor:b.id,at:now))
        XCTAssertThrowsError(try b.validate(branch:"br_2",at:now,policy:.defined))
        XCTAssertThrowsError(try b.validate(branch:"br_1",at:now,policy:.missing))
        XCTAssertThrowsError(try b.validate(branch:"br_1",at:now.addingTimeInterval(32*86400),policy:.defined))
        let duplicate=PhysicalCountPage(itemId:"item_1",after:"",expectedVersion:4,approvalPolicy:.defined,
            approvalVersion:1,balances:[b,b],next:nil)
        XCTAssertThrowsError(try duplicate.validate(item:countItem(),cursor:"",at:now))
        let mismatched=PhysicalCountPage(itemId:"item_1",after:"",expectedVersion:4,approvalPolicy:.ambiguous,
            approvalVersion:1,balances:[],next:nil)
        XCTAssertThrowsError(try mismatched.validate(item:countItem(),cursor:"",at:now))
    }

    func testCountDelegatedDecisionRequiresExactOriginalDocumentDirectionAndFinalMovement() throws {
        let b=countBalance(countPending)
        let now=try XCTUnwrap(AdminCatalogControlWire.timestamp(countDate))
        let effect=PhysicalCount(itemId:"item_1",document:"DOC-04",original:"10",counted:"3.25",variance:"-6.75",
            movement:"COUNT_LOSS",operation:.approve,expectedVersion:4,balance:b,approvalPolicy:.defined,approvalVersion:1)
        try effect.validate(item:countItem(),at:now)
        XCTAssertNil(b.input(version:4,action:.withdraw,document:"DOC-04",amount:"3.25"))
        XCTAssertNil(b.input(version:4,action:.submit,document:"DOC-05",amount:"3.25"))
        XCTAssertNil(b.input(version:4,action:.approve,document:"DOC-04",amount:"4"))
        XCTAssertNil(b.input(version:4,action:.approve,document:"DOC-05",amount:"3.25"))
        XCTAssertEqual(effect.input["requestId"],countPending.requestId)
        let wrong=PhysicalCount(itemId:"item_1",document:"DOC-04",original:"10",counted:"3.25",variance:"6.75",
            movement:"COUNT_GAIN",operation:.approve,expectedVersion:4,balance:b,approvalPolicy:.defined,approvalVersion:1)
        XCTAssertThrowsError(try wrong.validate(item:countItem(),at:now))
        func outcome(_ status: String="APPLIED",_ movement: String?=UUID().uuidString.lowercased(),_ balance: String="3.25") -> PhysicalCount.Outcome {
            PhysicalCount.Outcome(status:status,sessionId:countPending.sessionId,lineId:UUID().uuidString.lowercased(),
                requestId:countPending.requestId,balanceAfter:balance,recordedAt:countDate,
                decisionId:UUID().uuidString.lowercased(),movementId:movement)
        }
        XCTAssertEqual(try effect.validate(outcome:outcome()),now)
        XCTAssertThrowsError(try effect.validate(outcome:outcome("APPLIED",nil)))
        XCTAssertThrowsError(try effect.validate(outcome:outcome("APPLIED",countPending.requestId)))
        XCTAssertThrowsError(try effect.validate(outcome:outcome("APPLIED",UUID().uuidString.lowercased(),"10")))
        XCTAssertThrowsError(try effect.validate(outcome:outcome("REJECTED")))
    }

    func testCountPreviewBindsReviewToCurrentItemActorAndSubmittedBalance() throws {
        let now=try XCTUnwrap(AdminCatalogControlWire.timestamp(countDate))
        let b=countBalance()
        let effect=PhysicalCount(itemId:"item_1",document:"DOC-04",original:"10",counted:"3.25",variance:"-6.75",
            movement:"NONE",operation:.submit,expectedVersion:4,balance:b,approvalPolicy:.defined,approvalVersion:1)
        let target=CatalogPolicyTarget(organization:"org_1",membership:"member_1",session:"session_1",item:countItem())
        let preview=CatalogPolicyReview<PhysicalCount>(schemaVersion:1,organizationId:target.organization,
            actorMembershipId:target.membership,itemId:target.id,policy:.physicalCount,asOf:countDate,readOnly:true,
            canConfirm:true,reviewToken:String(repeating:"a",count:64),impact:effect,impactHash:String(repeating:"b",count:64))
        let reason="Verificación del documento"
        let cmd=try CatalogPolicyCommand(target,review:preview,input:effect.input,reason:reason,now:now)
        XCTAssertEqual(cmd.body["confirmation"],"RECORD_COUNT")
        XCTAssertEqual(cmd.body["operation"],"SUBMIT")
        XCTAssertThrowsError(try CatalogPolicyCommand(target,review:preview,input:effect.input,reason:"Corto",now:now))
        XCTAssertThrowsError(try CatalogPolicyCommand(target,review:preview,input:effect.input,reason:reason,now:now.addingTimeInterval(301)))
        var other=effect.input; other["warehouseId"]="wh_3"
        XCTAssertThrowsError(try preview.validate(target,input:other,now:now))
        let outcome=PhysicalCount.Outcome(status:"SUBMITTED",sessionId:countPending.sessionId,lineId:UUID().uuidString.lowercased(),
            requestId:countPending.requestId,balanceAfter:"10",recordedAt:countDate,decisionId:nil,movementId:nil)
        let receipt=CatalogPolicyReceipt<PhysicalCount>(schemaVersion:1,organizationId:target.organization,actorMembershipId:target.membership,
            itemId:target.id,policy:.physicalCount,auditId:UUID().uuidString.lowercased(),requestKey:cmd.id,impact:effect,
            impactHash:preview.impactHash,reason:reason,result:outcome)
        try cmd.check(receipt,for:target)
        let switched=CatalogPolicyTarget(organization:"org_1",membership:"member_2",session:"session_2",item:countItem())
        XCTAssertThrowsError(try cmd.check(receipt,for:switched))
    }

    func testCountApprovalDenialReleasesFreshAdjustmentButKeepsUncertainPriorAttempt() async throws {
        let folder=try isolatedJournal(),b=balance(2,warehouse:"cocina")
        let fixture=InventoryPageFixture { _ in
            (409,Data(#"{"error":"INVENTORY_ADJUSTMENT_APPROVAL_REQUIRED"}"#.utf8))
        }
        defer { fixture.close() }
        let repo=fixture.repository(at:folder)
        do { _=try await repo.adjust(command(b)); XCTFail() }
        catch { XCTAssertTrue(error.localizedDescription.contains("Conteos con aprobación")) }
        let first=try await repo.pendingAdjustment(for:b.id)
        XCTAssertNil(first)
        let ticket=try repo.adjustmentJournal.begin(command(b),in:repo.api.adjustmentContext())
        try repo.adjustmentJournal.finish(ticket,resolved:false)
        do { _=try await repo.retry(ticket.record); XCTFail() }
        catch { XCTAssertTrue(error.localizedDescription.contains("historial")) }
        let after=try await repo.pendingAdjustment(for:b.id)
        XCTAssertEqual(after?.input,ticket.record.input)
        XCTAssertEqual(fixture.requests,2)
    }
}

extension AdminInventoryViewModelTests {
    private func countCarton(_ factor: String="1.625",scale: Int=3) -> CountPresentation {
        CountPresentation(packagingId:"30000000-0000-4000-8000-000000000001",
            conversionId:"30000000-0000-4000-8000-000000000002",productId:"item_1",code:"CAJA",factor:factor,
            sourceId:"30000000-0000-4000-8000-000000000003",sourceCode:"BOX",
            targetId:"30000000-0000-4000-8000-000000000004",targetCode:"KG",unitCode:"kg",
            version:2,sourceVersion:1,targetVersion:3,unitVersion:1,scale:scale,roundingMode:"UNNECESSARY",
            validFrom:"2026-11-01T00:00:00.000000Z",validUntil:"2027-02-01T00:00:00.000000Z")
    }

    func testCountPackageConversionIsExactWithoutFloatingPointOrSilentRounding() throws {
        let carton=countCarton()
        XCTAssertEqual(CountMeasurement(packageCount:2,presentation:carton).total,"3.25")
        XCTAssertEqual(CountMeasurement(packageCount:999999,presentation:countCarton("0.000000000001",scale:12)).total,"0.000000999999")
        XCTAssertNil(CountMeasurement(packageCount:2,presentation:countCarton("0.125",scale:2)).total)
        XCTAssertNil(CountMeasurement(packageCount:999999,presentation:countCarton("99999999999999999999999999")).total)
        for n in [-1,0,1000000] { XCTAssertNil(CountMeasurement(packageCount:n,presentation:carton).total) }
        let m=CountMeasurement(packageCount:2,presentation:carton)
        let b=countBalance()
        let now=try XCTUnwrap(AdminCatalogControlWire.timestamp(countDate))
        try m.validate(product:"item_1",balance:b,amount:"3.25",at:now,current:true)
        XCTAssertThrowsError(try m.validate(product:"otro",balance:b,amount:"3.25",at:now,current:true))
        XCTAssertThrowsError(try m.validate(product:"item_1",balance:b,amount:"3.24",at:now,current:true))
        let end=try XCTUnwrap(AdminCatalogControlWire.timestamp(carton.validUntil))
        XCTAssertThrowsError(try m.validate(product:"item_1",balance:b,amount:"3.25",at:end,current:true))
        try m.validate(product:"item_1",balance:b,amount:"3.25",at:end,current:false)
    }

    func testCountPackageOptionsBindPendingMeasurementAndNeverResubmitAsLooseUnits() throws {
        let now=try XCTUnwrap(AdminCatalogControlWire.timestamp(countDate))
        let choice=countCarton()
        let measured=CountMeasurement(packageCount:2,presentation:choice)
        var pending=countPending
        pending.measurement=measured
        let b=countBalance(pending)
        var page=PhysicalCountPage(itemId:"item_1",after:"",expectedVersion:4,approvalPolicy:.defined,
            approvalVersion:1,balances:[b],next:nil,presentations:[choice])
        try page.validate(item:countItem(),cursor:"",at:now)
        page.presentations=[choice,choice]
        XCTAssertThrowsError(try page.validate(item:countItem(),cursor:"",at:now))
        page.presentations=[]
        XCTAssertThrowsError(try page.validate(item:countItem(),cursor:"",at:now))
        XCTAssertNil(b.input(version:4,action:.approve,document:pending.document,amount:"3.25"))
        XCTAssertNil(b.input(version:4,action:.approve,document:pending.document,amount:"3.24",measurement:measured))
        let input=try XCTUnwrap(b.input(version:4,action:.approve,document:pending.document,amount:"3.25",measurement:measured))
        XCTAssertEqual(input["packageCount"],"2")
        XCTAssertEqual(input["packagingId"],choice.id)
        XCTAssertEqual(input["conversionId"],choice.conversionId)
        XCTAssertEqual(input["counted"],"3.25")
        let plain=try XCTUnwrap(countBalance().input(version:4,action:.submit,document:pending.document,amount:"3.25"))
        XCTAssertNil(plain["packageCount"]);XCTAssertNil(plain["packagingId"]);XCTAssertNil(plain["conversionId"])
    }

    func testCountPackageApprovalRequiresDedicatedSnapshotAndRejectionForbidsIt() throws {
        let now=try XCTUnwrap(AdminCatalogControlWire.timestamp(countDate))
        let measured=CountMeasurement(packageCount:2,presentation:countCarton())
        var pending=countPending;pending.measurement=measured
        let b=countBalance(pending)
        let effect=PhysicalCount(itemId:"item_1",document:"DOC-04",original:"10",counted:"3.25",variance:"-6.75",
            movement:"COUNT_LOSS",operation:.approve,expectedVersion:4,balance:b,approvalPolicy:.defined,approvalVersion:1,measurement:measured)
        let roundTrip=try JSONDecoder().decode(PhysicalCount.self,from:JSONEncoder().encode(effect))
        try roundTrip.validate(item:countItem(),at:now)
        var accepted=PhysicalCount.Outcome(status:"APPLIED",sessionId:pending.sessionId,lineId:UUID().uuidString.lowercased(),
            requestId:pending.requestId,balanceAfter:"3.25",recordedAt:countDate,
            decisionId:UUID().uuidString.lowercased(),movementId:UUID().uuidString.lowercased())
        XCTAssertThrowsError(try effect.validate(outcome:accepted))
        accepted.conversionSnapshotId=accepted.movementId
        XCTAssertThrowsError(try effect.validate(outcome:accepted))
        accepted.conversionSnapshotId=measured.presentation.conversionId
        XCTAssertThrowsError(try effect.validate(outcome:accepted))
        accepted.conversionSnapshotId=UUID().uuidString.lowercased()
        XCTAssertEqual(try effect.validate(outcome:accepted),now)
        let refusal=PhysicalCount(itemId:"item_1",document:"DOC-04",original:"10",counted:"3.25",variance:"-6.75",
            movement:"NONE",operation:.reject,expectedVersion:4,balance:b,approvalPolicy:.defined,approvalVersion:1,measurement:measured)
        let rejected=PhysicalCount.Outcome(status:"REJECTED",sessionId:pending.sessionId,lineId:accepted.lineId,
            requestId:pending.requestId,balanceAfter:"10",recordedAt:countDate,
            decisionId:accepted.decisionId,movementId:nil,conversionSnapshotId:accepted.conversionSnapshotId)
        XCTAssertThrowsError(try refusal.validate(outcome:rejected))
    }
}

extension AdminInventoryViewModelTests {
    private func setupStockProduct(_ version: Int=4) -> SetupStockProduct {
        SetupStockProduct(itemId:"item_1",expectedVersion:version,name:"Café",itemType:"PRODUCT",sourceType:"MANUAL",
            activityId:"act_1",status:"ACTIVE",unitCode:"kg",unitName:"Kilogramo",unitVersion:1,scale:3)
    }
    private func setupWarehouse(_ id: String="wh_1",_ branch: String="br_1") -> SetupStockWarehouse {
        SetupStockWarehouse(id:id,name:"Bodega",version:1,branchId:branch,branchName:"Centro",branchDefault:false)
    }
    private func setupImpact(threshold: String="1.25",initial: String="0",negative: Bool=false,
            movement: Bool=false,existing: Bool=false) -> InventoryProductSetup {
        .init(itemId:"item_1",product:setupStockProduct(),warehouse:setupWarehouse(),threshold:threshold,valuation:.average,
              tracking:true,allowNegative:negative,blockInsufficient:true,stockStatus:"OUT_OF_STOCK",initialQuantity:initial,
              createsMovement:movement,changesExistingBalance:existing)
    }

    func testInventorySetupDirectoryRequiresDistinctScopedRowsAndAnExplicitlyEmptyBlockedResult() throws {
        let item=countItem()
        func page(_ rows: [SetupStockWarehouse],_ block: InventorySetupPage.Block?=nil,_ next: String?=nil) -> InventorySetupPage {
            .init(itemId:item.id,product:setupStockProduct(),blocked:block,after:"",warehouses:rows,next:next)
        }
        try page([setupWarehouse(),setupWarehouse("wh_2")]).validate(item:item,cursor:"")
        try page([],.configured).validate(item:item,cursor:"")
        for invalid in [page([setupWarehouse(),setupWarehouse()]),page([setupWarehouse("wh_2"),setupWarehouse()]),
                        page([setupWarehouse("wh_3","br_2")]),page([setupWarehouse()],.configured),
                        page([setupWarehouse()],.unit),page([setupWarehouse()],nil,"wh_1")] {
            XCTAssertThrowsError(try invalid.validate(item:item,cursor:""))
        }
        XCTAssertThrowsError(try page([]).validate(item:item,cursor:"wh_0"))
        XCTAssertThrowsError(try setupStockProduct(5).validate(item,ready:true))
    }

    func testInventorySetupCannotSupplyAnOpeningQuantityAllowOverdraftOrModifyExistingBalances() throws {
        let item=countItem(); let valid=setupImpact()
        try valid.validate(item:item,at:Date())
        XCTAssertEqual(valid.input,["expectedVersion":"4","unitVersion":"1","warehouseId":"wh_1","warehouseVersion":"1",
                                    "threshold":"1.25","valuation":"AVERAGE_COST_LIGHT"])
        for value in [setupImpact(threshold:"1.0001"),setupImpact(threshold:"-1"),setupImpact(initial:"1"),
                      setupImpact(negative:true),setupImpact(movement:true),setupImpact(existing:true)] {
            XCTAssertThrowsError(try value.validate(item:item,at:Date()))
        }
        for value in ["0","0.001","12345678901234567890123456.123"] {
            try setupImpact(threshold:value).validate(item:item,at:Date())
        }
    }

    func testInventorySetupReceiptNeedsDistinctIdentifiersNoMovementsAndSaleBlocked() throws {
        let effect=setupImpact()
        let id=UUID().uuidString.lowercased()
        func event(_ available: String="0", _ movement: Bool=false, _ sale: Bool=false,
                   version: Int=1, duplicate: Bool=false) -> InventoryProductSetup.Outcome {
            .init(policyId:id,balanceId:duplicate ? id : UUID().uuidString.lowercased(),revisionId:UUID().uuidString.lowercased(),
                policyVersion:1,balanceVersion:version,appliedAt:countDate,available:available,stockStatus:"OUT_OF_STOCK",
                movementCreated:movement,saleAllowed:sale)
        }
        XCTAssertNoThrow(try effect.validate(outcome:event()))
        for bad in [event("1"),event("0",true),event("0",false,true),event(version:2),event(duplicate:true)] {
            XCTAssertThrowsError(try effect.validate(outcome:bad))
        }
    }
}
