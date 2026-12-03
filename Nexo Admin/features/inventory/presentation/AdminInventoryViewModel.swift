//
//  AdminInventoryViewModel.swift
//  Nexo Admin
//
//  Created by José Ruiz on 29/7/26.
//

import Combine
import Foundation

enum AdminInventoryUnitState {
    case loading, ready([AdminInventoryTrackedUnit]), failed(String)
}

enum AdminInventoryLotState {
    case loading, ready([AdminInventoryLot]), failed(String)
}

enum AdminWarehouseDirectoryState {
    case loading
    case ready([AdminInventoryWarehouse])
    case failed(String)
}

@MainActor
class AdminInventoryViewModel: ObservableObject {
    @Published var selectedBranchId: String {
        didSet { if selectedBranchId != oldValue { resetInventoryContext() } }
    }
    @Published var selectedActivityId: String {
        didSet { if selectedActivityId != oldValue { resetInventoryContext() } }
    }
    private(set) var contextID = UUID()
    @Published private(set) var lotStates: [String: AdminInventoryLotState] = [:]
    @Published private(set) var unitStates: [AdminInventoryUnitScope: AdminInventoryUnitState] = [:]
    private var unitRequests: [AdminInventoryUnitScope: UUID] = [:]
    private var lotRequests: [String: UUID] = [:]
    private var warehouseRequest: UUID?
    @Published private(set) var warehouseDirectory: AdminWarehouseDirectoryState = .loading
    @Published private(set) var selectedWarehouse: AdminInventoryWarehouse?
    private var currentRefresh: UUID?
    private var movementRequests: [String: UUID] = [:]
    @Published var query = ""
    @Published var selectedFilter: AdminInventoryFilter = .all
    @Published private(set) var items: [AdminInventoryItem] = []
    @Published private(set) var movementsByBalance: [String: [AdminInventoryMovement]] = [:]
    private var pendingReads: [String: UUID] = [:]
    @Published private(set) var pendingAdjustments: [String: AdminPendingInventoryAdjustment] = [:]
    @Published private(set) var isLoading = false
    @Published private(set) var isSaving = false
    @Published private(set) var isExportingKardex = false
    @Published private(set) var downloadedKardexFile: AdminInventoryDownloadedFile?
    @Published var errorMessage: String?
    @Published var successMessage: String?

    let branches: [AdminBusinessBranch]
    let activities: [AdminBusinessActivity]
    let permissions: Set<String>
    private let repository: any AdminInventoryRepository

    init(
        repository: any AdminInventoryRepository,
        branches: [AdminBusinessBranch],
        activities: [AdminBusinessActivity],
        permissions: Set<String>
    ) {
        let activeActivities = activities
            .filter { $0.status == .active }
            .sorted {
                let lhsIsRetail = $0.activityType == "retail_store" || $0.workflowMode == "quick_sale"
                let rhsIsRetail = $1.activityType == "retail_store" || $1.workflowMode == "quick_sale"
                if lhsIsRetail != rhsIsRetail { return lhsIsRetail }
                if $0.sortOrder != $1.sortOrder { return $0.sortOrder < $1.sortOrder }
                return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
        self.repository = repository
        self.branches = branches
        self.activities = activeActivities
        self.permissions = permissions
        selectedBranchId = branches.first(where: { $0.isMain && $0.status == .active })?.id
            ?? branches.first(where: { $0.status == .active })?.id
            ?? branches.first?.id
            ?? ""
        selectedActivityId = activeActivities.first?.id ?? ""
    }

    var warehouseRegistration: AdminWarehouseRegistrationClient? {
        permissions.contains("business.full_access") ? repository.warehouseRegistration : nil
    }

    var assignedWarehouseLocation: WarehousePhysicalReader? {
        permissions.contains("business.full_access") ? nil : personalWarehouseReader
    }

    var personalWarehouseReader: WarehousePhysicalReader? {
        guard canView, let transport = repository.warehouseRegistration else { return nil }
        return WarehousePhysicalReader(apiClient: transport.apiClient, access: .assignment)
    }

    var canView: Bool {
        canAny([PermissionCatalog.inventoryView,"business.inventory.view","business.full_access"])
    }

    var canAdjust: Bool {
        canAny([PermissionCatalog.inventoryAdjust])
    }

    var canExportKardex: Bool { canView }

    var visibleItems: [AdminInventoryItem] {
        let normalizedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines).folding(
            options: [.diacriticInsensitive, .caseInsensitive],
            locale: Locale(identifier: "es_EC")
        )

        return items.filter { item in
            if let selectedWarehouse, item.warehouseId != selectedWarehouse.id { return false }
            let matchesQuery: Bool
            if normalizedQuery.isEmpty {
                matchesQuery = true
            } else {
                let haystack = [item.displayName, item.sku, item.barcode, item.catalogItemId]
                    .compactMap { $0 }
                    .joined(separator: " ")
                    .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "es_EC"))
                matchesQuery = haystack.contains(normalizedQuery)
            }

            let matchesFilter: Bool
            switch selectedFilter {
            case .all: matchesFilter = true
            case .tracked: matchesFilter = item.tracksInventory && item.hasStockProfile
            case .lowStock: matchesFilter = item.isLowStock
            case .outOfStock: matchesFilter = item.tracksInventory && item.isOutOfStock
            case .unconfigured: matchesFilter = item.needsConfiguration
            }
            return matchesQuery && matchesFilter
        }
    }

    var readiness: AdminInventoryReadiness { AdminInventoryReadiness(items: items) }

    var hasActiveFilters: Bool {
        !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || selectedFilter != .all || selectedWarehouse != nil
    }

    var visibleResultTitle: String {
        hasActiveFilters
            ? "Productos · \(visibleItems.count) de \(items.count)"
            : "Productos · \(items.count)"
    }

    var inventoryScopeMessage: String {
        if hasActiveFilters {
            return "La salud resume los \(items.count) productos de la actividad y sucursal; la consulta actual muestra \(visibleItems.count)."
        }
        return "La salud resume todos los productos de la actividad y sucursal seleccionadas."
    }

    func item(balanceId: String) -> AdminInventoryItem? {
        items.first(where: { $0.id == balanceId })
    }

    func movements(balanceId: String) -> [AdminInventoryMovement] {
        movementsByBalance[balanceId] ?? []
    }

    private func resetInventoryContext() {
        contextID = UUID()
        unitRequests.removeAll()
        unitStates.removeAll()
        lotRequests.removeAll()
        lotStates.removeAll()
        warehouseRequest = nil
        warehouseDirectory = .loading
        selectedWarehouse = nil
        currentRefresh = nil
        movementRequests.removeAll()
        items = []
        movementsByBalance = [:]
        pendingAdjustments = [:]
        pendingReads = [:]
        downloadedKardexFile = nil
        isLoading = false
        isExportingKardex = false
        clearMessages()
    }


    func clearTrackedUnits(_ scope: AdminInventoryUnitScope) {
        unitRequests.removeValue(forKey: scope)
        unitStates.removeValue(forKey: scope)
    }

    func loadTrackedUnits(_ scope: AdminInventoryUnitScope) async {
        guard canView, let item = item(balanceId: scope.balanceId), item.hasStockProfile,
              item.branchId == selectedBranchId, let warehouse = item.warehouseId, !warehouse.isEmpty else {
            clearTrackedUnits(scope)
            return
        }
        let request = UUID()
        unitRequests[scope] = request
        unitStates[scope] = .loading
        defer { if unitRequests[scope] == request { unitRequests.removeValue(forKey: scope) } }
        func current() -> Bool {
            !Task.isCancelled && unitRequests[scope] == request && self.item(balanceId: scope.balanceId)?.warehouseId == warehouse
        }
        do {
            let rows = try await repository.listTrackedUnits(scope: scope, branchId: selectedBranchId, warehouseId: warehouse)
            guard current() else { return }
            unitStates[scope] = .ready(rows)
        } catch {
            guard current() else { return }
            unitStates[scope] = .failed(error.userFriendlyMessage)
        }
    }

    func loadLots(for balanceId: String) async {
        guard canView, let item = item(balanceId: balanceId), item.hasStockProfile,
              item.branchId == selectedBranchId, let warehouse = item.warehouseId, !warehouse.isEmpty else { return }
        let request = UUID()
        lotRequests[balanceId] = request
        lotStates[balanceId] = .loading
        func stillSelected() -> Bool {
            !Task.isCancelled && lotRequests[balanceId] == request && self.item(balanceId: balanceId)?.warehouseId == warehouse
        }
        do {
            let rows = try await repository.listLots(balanceId: balanceId, branchId: selectedBranchId, warehouseId: warehouse)
            guard stillSelected() else { return }
            lotStates[balanceId] = .ready(rows)
        } catch {
            guard stillSelected() else { return }
            lotStates[balanceId] = .failed(error.userFriendlyMessage)
        }
    }

    func loadWarehouses() async {
        guard canView, !selectedBranchId.isEmpty else { return }
        let request = UUID()
        warehouseRequest = request
        warehouseDirectory = .loading
        do {
            let options = try await repository.listWarehouses(branchId: selectedBranchId)
            guard warehouseRequest == request, !Task.isCancelled else { return }
            warehouseDirectory = .ready(options)
            if let selectedWarehouse { self.selectedWarehouse = options.first { $0.id == selectedWarehouse.id } }
        } catch {
            guard warehouseRequest == request, !Task.isCancelled else { return }
            selectedWarehouse = nil
            warehouseDirectory = .failed(error.userFriendlyMessage)
        }
    }

    func selectWarehouse(_ warehouse: AdminInventoryWarehouse?) {
        if let warehouse {
            guard case let .ready(options) = warehouseDirectory, warehouse.branchId == selectedBranchId,
                  let current = options.first(where: { $0.id == warehouse.id }) else { return }
            selectedWarehouse = current
        } else {
            selectedWarehouse = nil
        }
    }

    func loadIfNeeded() async {
        guard items.isEmpty else { return }
        await refresh()
    }

    func refresh() async {
        guard canView else {
            errorMessage = "Tu usuario no tiene permiso para consultar inventario."
            return
        }
        guard !selectedBranchId.isEmpty else {
            errorMessage = "Configura una sucursal antes de administrar inventario."
            return
        }
        guard !selectedActivityId.isEmpty else {
            errorMessage = "Activa al menos una actividad antes de administrar inventario."
            return
        }

        let request = UUID()
        currentRefresh = request
        isLoading = true
        errorMessage = nil
        defer {
            if currentRefresh == request {
                currentRefresh = nil
                isLoading = false
            }
        }
        do {
            let result = try await repository.listInventory(
                branchId: selectedBranchId,
                activityId: selectedActivityId,
                query: nil
            )
            guard currentRefresh == request, !Task.isCancelled else { return }
            let liveIDs = Set(result.map(\.id))
            unitStates = unitStates.filter { liveIDs.contains($0.key.balanceId) }
            unitRequests = unitRequests.filter { liveIDs.contains($0.key.balanceId) }
            lotStates = lotStates.filter { liveIDs.contains($0.key) }
            lotRequests = lotRequests.filter { liveIDs.contains($0.key) }
            movementsByBalance = movementsByBalance.filter { liveIDs.contains($0.key) }
            movementRequests = movementRequests.filter { liveIDs.contains($0.key) }
            items = result.sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
        } catch {
            guard currentRefresh == request, !Task.isCancelled else { return }
            errorMessage = error.userFriendlyMessage
        }
    }

    func loadMovements(for item: AdminInventoryItem) async {
        guard canView, self.item(balanceId: item.id) == item else { return }
        let request = UUID()
        movementRequests[item.id] = request
        defer {
            if movementRequests[item.id] == request {
                movementRequests[item.id] = nil
            }
        }
        do {
            let result = try await repository.listMovements(
                branchId: selectedBranchId,
                catalogItemId: item.catalogItemId,
                warehouseId: item.warehouseId
            )
            guard movementRequests[item.id] == request, !Task.isCancelled else { return }
            movementsByBalance[item.id] = result.filter {
                $0.catalogItemId == item.catalogItemId && $0.branchId == selectedBranchId && $0.warehouseId == item.warehouseId
            }
        } catch {
            guard movementRequests[item.id] == request, !Task.isCancelled else { return }
            errorMessage = error.userFriendlyMessage
        }
    }

    func exportConsolidatedKardex() async {
        guard canExportKardex else {
            errorMessage = "Tu usuario no tiene permiso para exportar inventario."
            return
        }
        guard !selectedBranchId.isEmpty, !selectedActivityId.isEmpty else {
            errorMessage = "Selecciona sucursal y actividad antes de exportar."
            return
        }
        guard !isExportingKardex else { return }
        let context = contextID
        isExportingKardex = true
        errorMessage = nil
        successMessage = nil
        downloadedKardexFile = nil
        defer { if contextID == context { isExportingKardex = false } }
        let period = Self.defaultKardexPeriod()
        do {
            let file = try await repository.downloadConsolidatedKardex(
                branchId: selectedBranchId, activityId: selectedActivityId,
                from: period.from, to: period.to, warehouseId: nil, movementType: nil
            )
            guard contextID == context else { return }
            downloadedKardexFile = file
            successMessage = "Kardex consolidado listo para compartir."
        } catch {
            guard contextID == context else { return }
            errorMessage = error.userFriendlyMessage
        }
    }

    @discardableResult
    func savePolicy(catalogItemId: String, input: AdminInventoryPolicyInput) async -> Bool {
        guard canAdjust else {
            errorMessage = "Tu usuario no tiene permiso para cambiar la política de inventario."
            return false
        }
        guard !input.reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            errorMessage = "Indica el motivo del cambio de política."
            return false
        }
        guard !input.stockUnit.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            errorMessage = "Indica la unidad de stock."
            return false
        }
        guard validNonNegativeNumber(input.lowStockThreshold) else {
            errorMessage = "El stock mínimo debe ser un número mayor o igual a cero."
            return false
        }
        if let referenceCost = input.referenceCost, !referenceCost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           !validNonNegativeNumber(referenceCost) {
            errorMessage = "El costo referencial debe ser un número mayor o igual a cero."
            return false
        }

        guard !isSaving else { return false }
        let context = contextID
        isSaving = true
        errorMessage = nil
        successMessage = nil
        defer { isSaving = false }
        do {
            try await repository.updatePolicy(catalogItemId: catalogItemId, input: input)
            guard contextID == context else { return true }
            successMessage = input.tracksInventory
                ? "Política guardada. Ya puedes fijar el stock inicial."
                : "Control de inventario desactivado."
            await refresh()
            return true
        } catch {
            if contextID == context { errorMessage = error.userFriendlyMessage }
            return false
        }
    }

    func loadPendingAdjustment(for balance: String) async {
        let request = UUID()
        pendingReads[balance] = request
        defer { if pendingReads[balance] == request { pendingReads[balance] = nil } }
        do {
            let record = try await repository.pendingAdjustment(for: balance)
            if pendingReads[balance] == request { pendingAdjustments[balance] = record }
        } catch {
            if pendingReads[balance] == request { errorMessage = error.userFriendlyMessage }
        }
    }

    func acknowledge(_ record: AdminPendingInventoryAdjustment) async {
        guard !isSaving, let balance = record.input.balanceId, pendingAdjustments[balance] == record else { return }
        let context = contextID
        isSaving = true
        defer { isSaving = false }
        do {
            try await repository.acknowledge(record)
            if contextID == context {
                pendingReads[balance] = nil
                pendingAdjustments[balance] = nil
                clearMessages()
            }
        } catch {
            if contextID == context { errorMessage = error.userFriendlyMessage }
        }
    }

    @discardableResult
    func adjust(_ input: AdminInventoryAdjustmentInput) async -> Bool {
        await submit(input, retry: nil)
    }

    @discardableResult
    func retry(_ record: AdminPendingInventoryAdjustment) async -> Bool {
        await submit(record.input, retry: record)
    }

    private func submit(_ input: AdminInventoryAdjustmentInput, retry: AdminPendingInventoryAdjustment?) async -> Bool {
        guard canAdjust else {
            errorMessage = "Tu usuario no tiene permiso para ajustar inventario."
            return false
        }
        guard input.branchId == selectedBranchId, !selectedBranchId.isEmpty else {
            errorMessage = "Selecciona el producto en la sucursal actual antes de ajustar existencias."
            return false
        }
        guard let balanceId = input.balanceId, let selected = item(balanceId: balanceId),
              selected.catalogItemId == input.catalogItemId, selected.branchId == selectedBranchId,
              selected.warehouseId == input.warehouseId else {
            errorMessage = "Actualiza el inventario y selecciona el saldo de la bodega antes de ajustar."
            return false
        }
        guard validPositiveNumber(input.quantity) else {
            errorMessage = "La cantidad debe ser un número mayor que cero."
            return false
        }
        guard !input.reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            errorMessage = "Indica el motivo del ajuste."
            return false
        }

        guard !isSaving else { return false }
        let context = contextID
        isSaving = true
        errorMessage = nil
        successMessage = nil
        defer { isSaving = false }
        do {
            let result: AdminInventoryAdjustmentResult
            if let retry { result = try await repository.retry(retry) }
            else { result = try await repository.adjust(input) }
            guard contextID == context else { return true }
            guard result.matches(input) else {
                errorMessage = "El servidor devolvió otro saldo. Actualiza el inventario antes de volver a operar."
                return false
            }
            pendingReads[balanceId] = nil
            pendingAdjustments[balanceId] = nil
            replace(result.balance)
            movementRequests[balanceId] = nil
            movementsByBalance[balanceId] = [result.movement] + movements(balanceId: balanceId).filter { $0.id != result.movement.id }
            successMessage = result.idempotencyReplayed
                ? "El ajuste ya había sido aplicado; se recuperó el mismo resultado."
                : "Stock actualizado y movimiento auditado."
            await refresh()
            if contextID == context, let refreshed = item(balanceId: balanceId) {
                await loadMovements(for: refreshed)
            }
            return true
        } catch {
            if contextID == context {
                errorMessage = error.userFriendlyMessage
                await loadPendingAdjustment(for: balanceId)
            }
            return false
        }
    }

    func clearMessages() {
        errorMessage = nil
        successMessage = nil
    }

    func clearFilters() {
        selectedWarehouse = nil
        query = ""
        selectedFilter = .all
    }

    private func replace(_ item: AdminInventoryItem) {
        if let index = items.firstIndex(where: { $0.id == item.id }) {
            items[index] = item
        } else {
            items.append(item)
        }
    }

    private func validPositiveNumber(_ raw: String) -> Bool {
        decimal(raw).map { $0 > .zero } == true
    }

    private func validNonNegativeNumber(_ raw: String) -> Bool {
        decimal(raw).map { $0 >= .zero } == true
    }

    private func decimal(_ raw: String) -> Decimal? {
        Decimal(
            string: raw.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: "."),
            locale: Locale(identifier: "en_US_POSIX")
        )
    }

    private func canAny(_ required: Set<String>) -> Bool {
        permissions.contains(PermissionCatalog.all) || !permissions.isDisjoint(with: required)
    }

    private static func defaultKardexPeriod() -> (from: String, to: String) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Guayaquil") ?? .current
        let end = Date()
        let start = calendar.date(byAdding: .day, value: -29, to: end) ?? end
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return (formatter.string(from: start), formatter.string(from: end))
    }
}
