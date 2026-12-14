//
//  AdminPurchaseReceiptViewModel.swift
//  Nexo Admin
//
//  Created by José Ruiz on 29/7/26.
//
//  27R.N.4 — Permission-gated, read-only receipt and inventory-effect state.
//

import Combine
import Foundation

@MainActor
class AdminPurchaseReceiptViewModel: ObservableObject {
    @Published var branchId = ""
    @Published var supplierId = ""
    @Published var purchaseOrderId = ""
    @Published var receivedFrom = ""
    @Published var receivedTo = ""
    @Published var statusFilter: AdminPurchaseReceiptStatusFilter = .all

    @Published private var storedReceipts: [AdminPurchaseReceipt] = []
    private(set) var receipts: [AdminPurchaseReceipt] {
        get { contextMatches(readContext) ? storedReceipts : [] }
        set { storedReceipts = newValue }
    }
    @Published private(set) var isLoading = false
    @Published private(set) var isLoadingMore = false
    @Published private(set) var isLoadingDetail = false
    @Published private(set) var hasMore = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var detailErrorMessage: String?

    private let repository: any AdminProcurementRepository
    private let permissions: Set<String>
    private var nextCursor: String?
    private var activeQuery: AdminPurchaseReceiptListQuery?
    private var refreshGeneration = 0
    private var detailGeneration = 0
    private var effectsByReceiptId: [String: AdminPurchaseReceiptInventoryEffects] = [:]
    private var effectErrorsByReceiptId: [String: String] = [:]
    private var ordersByReceiptId: [String: AdminPurchaseOrder] = [:]
    private var orderErrorsByReceiptId: [String: String] = [:]

    private var readContext: APICommandContext?

    private func contextMatches(_ origin: APICommandContext?) -> Bool {
        do { return try repository.supplierReadContext() == origin } catch { return false }
    }

    private func clearRelated() {
        effectsByReceiptId.removeAll()
        effectErrorsByReceiptId.removeAll()
        ordersByReceiptId.removeAll()
        orderErrorsByReceiptId.removeAll()
    }

    private func clearPage() {
        storedReceipts = []
        hasMore = false
        nextCursor = nil
        activeQuery = nil
        clearRelated()
    }

    init(
        repository: any AdminProcurementRepository,
        permissions: Set<String>,
        purchaseOrderId: String? = nil,
        branchId: String? = nil
    ) {
        self.repository = repository
        self.permissions = permissions
        self.purchaseOrderId = purchaseOrderId ?? ""
        self.branchId = branchId ?? ""
    }

    var canView: Bool { AdminPurchaseReceiptAccess.canView(permissions) }
    var canViewInventoryEffects: Bool {
        AdminPurchaseReceiptAccess.canViewInventoryEffects(permissions)
    }
    var canViewCosts: Bool { AdminPurchaseReceiptAccess.canViewCosts(permissions) }
    var canViewAudit: Bool { AdminPurchaseReceiptAccess.canViewAudit(permissions) }
    var canViewLinkedPurchaseOrder: Bool { AdminPurchaseOrderAccess.canView(permissions) }

    var hasActiveFilters: Bool {
        branchId.trimmedOrNil != nil
            || supplierId.trimmedOrNil != nil
            || purchaseOrderId.trimmedOrNil != nil
            || receivedFrom.trimmedOrNil != nil
            || receivedTo.trimmedOrNil != nil
            || statusFilter != .all
    }

    func receipt(id: String) -> AdminPurchaseReceipt? {
        receipts.first(where: { $0.id == id })
    }

    func inventoryEffects(receiptId: String) -> AdminPurchaseReceiptInventoryEffects? {
        contextMatches(readContext) ? effectsByReceiptId[receiptId] : nil
    }

    func effectError(receiptId: String) -> String? {
        contextMatches(readContext) ? effectErrorsByReceiptId[receiptId] : nil
    }

    func linkedPurchaseOrder(receiptId: String) -> AdminPurchaseOrder? {
        contextMatches(readContext) ? ordersByReceiptId[receiptId] : nil
    }

    func linkedPurchaseOrderError(receiptId: String) -> String? {
        contextMatches(readContext) ? orderErrorsByReceiptId[receiptId] : nil
    }

    func makePurchaseOrderViewModel() -> AdminPurchaseOrderViewModel {
        AdminPurchaseOrderViewModel(repository: repository, permissions: permissions)
    }

    func loadIfNeeded() async {
        guard receipts.isEmpty else { return }
        await refresh()
    }

    func refresh() async {
        guard canView else {
            receipts = []
            hasMore = false
            errorMessage = "Tu usuario no tiene permiso para revisar recepciones."
            return
        }
        guard let request = validatedQuery(cursor: nil) else { return }

        if !contextMatches(readContext) { clearPage() }
        detailGeneration += 1
        isLoadingDetail = false
        isLoadingMore = false
        refreshGeneration += 1
        let generation = refreshGeneration
        isLoading = true
        errorMessage = nil
        defer {
            if generation == refreshGeneration { isLoading = false }
        }

        do {
            let origin = try repository.supplierReadContext()
            let page = try await repository.listPurchaseReceipts(query: request)
            guard generation == refreshGeneration else { return }
            guard contextMatches(origin) else { throw APICommandError.contextChanged }
            clearRelated()
            readContext = origin
            receipts = unique(page.receipts)
            nextCursor = page.nextCursor
            hasMore = page.hasMore && page.nextCursor?.trimmedOrNil != nil
            activeQuery = request
        } catch {
            guard generation == refreshGeneration else { return }
            clearPage()
            if error as? AppError == .forbidden && request.branchId == nil {
                errorMessage = "Enter a branch you have permission to view."
            } else { errorMessage = error.userFriendlyMessage }
        }
    }

    func loadMoreIfNeeded(current receipt: AdminPurchaseReceipt) async {
        guard receipt.id == receipts.last?.id else { return }
        await loadNextPage()
    }

    func loadNextPage() async {
        guard canView, hasMore, !isLoading, !isLoadingMore,
              let cursor = nextCursor?.trimmedOrNil,
              let activeQuery else { return }

        guard contextMatches(readContext) else { clearPage(); return }
        let generation = refreshGeneration
        isLoadingMore = true
        errorMessage = nil
        defer { if generation == refreshGeneration { isLoadingMore = false } }

        do {
            let page = try await repository.listPurchaseReceipts(
                query: AdminPurchaseReceiptListQuery(
                    branchId: activeQuery.branchId,
                    supplierId: activeQuery.supplierId,
                    purchaseOrderId: activeQuery.purchaseOrderId,
                    status: activeQuery.status,
                    receivedFrom: activeQuery.receivedFrom,
                    receivedTo: activeQuery.receivedTo,
                    limit: activeQuery.limit,
                    cursor: cursor
                )
            )
            guard generation == refreshGeneration else { return }
            guard contextMatches(readContext) else { clearPage(); return }
            receipts = unique(receipts + page.receipts)
            nextCursor = page.nextCursor
            hasMore = page.hasMore && page.nextCursor?.trimmedOrNil != nil
        } catch {
            guard generation == refreshGeneration else { return }
            if !contextMatches(readContext) || error as? AppError == .forbidden || error as? AppError == .unauthorized { clearPage() }
            errorMessage = error.userFriendlyMessage
        }
    }

    func refreshDetail(id: String) async {
        guard canView else {
            detailErrorMessage = "Tu usuario no tiene permiso para consultar esta recepción."
            return
        }
        if !contextMatches(readContext) { clearPage() }

        detailGeneration += 1
        let generation = detailGeneration
        isLoadingDetail = true
        detailErrorMessage = nil
        clearRelated()
        defer {
            if generation == detailGeneration { isLoadingDetail = false }
        }

        do {
            let origin = try repository.supplierReadContext()
            let receipt = try await repository.getPurchaseReceipt(id: id)
            guard generation == detailGeneration else { return }
            guard contextMatches(origin), receipt.id == id else { throw APICommandError.contextChanged }
            guard (branchId.trimmedOrNil == nil || branchId.trimmedOrNil == receipt.branchId),
                  (purchaseOrderId.trimmedOrNil == nil || purchaseOrderId.trimmedOrNil == receipt.purchaseOrderId)
            else { throw AppError.decoding("The receipt does not match the selected branch and order.") }
            guard receipt.version > 0 else { throw AppError.decoding("Versión de compras no válida.") }
            if let known = self.receipt(id: id) {
                guard receipt.branchId == known.branchId, receipt.supplierId == known.supplierId,
                      receipt.version >= known.version else {
                    throw AppError.decoding("El detalle no corresponde a la versión consultada. Actualiza la lista.")
                }
            }
            readContext = origin
            upsert(receipt)
            await loadInventoryEffects(for: receipt, generation: generation)
            await loadLinkedOrder(for: receipt, generation: generation)
        } catch {
            guard generation == detailGeneration else { return }
            if !contextMatches(readContext) || error as? AppError == .forbidden || error as? AppError == .unauthorized { clearPage() }
            receipts.removeAll { $0.id == id }
            detailErrorMessage = error.userFriendlyMessage
        }
    }

    func clearFilters() async {
        branchId = ""
        supplierId = ""
        purchaseOrderId = ""
        receivedFrom = ""
        receivedTo = ""
        statusFilter = .all
        await refresh()
    }

    func clearMessages() {
        errorMessage = nil
        detailErrorMessage = nil
    }

    private func loadInventoryEffects(
        for receipt: AdminPurchaseReceipt,
        generation: Int
    ) async {
        guard canViewInventoryEffects else {
            effectsByReceiptId[receipt.id] = nil
            effectErrorsByReceiptId[receipt.id] =
                "Se requieren purchase_receipts.view e inventory.view para consultar el efecto canónico."
            return
        }
        do {
            let effects = try await repository.getPurchaseReceiptInventoryEffects(id: receipt.id)
            guard generation == detailGeneration else { return }
            guard contextMatches(readContext), effects.corresponds(to: receipt) else {
                throw AppError.decoding("La evidencia de inventario no corresponde a la recepción.")
            }
            if !canViewCosts, effects.costsVisible {
                throw AppError.decoding("El backend expuso costos sin el permiso efectivo requerido.")
            }
            effectsByReceiptId[receipt.id] = effects
        } catch {
            guard generation == detailGeneration else { return }
            effectsByReceiptId[receipt.id] = nil
            effectErrorsByReceiptId[receipt.id] = error.userFriendlyMessage
        }
    }

    private func loadLinkedOrder(
        for receipt: AdminPurchaseReceipt,
        generation: Int
    ) async {
        guard let orderId = receipt.purchaseOrderId?.trimmedOrNil else {
            ordersByReceiptId[receipt.id] = nil
            orderErrorsByReceiptId[receipt.id] = nil
            return
        }
        guard contextMatches(readContext) else { return }
        guard canViewLinkedPurchaseOrder else {
            ordersByReceiptId[receipt.id] = nil
            orderErrorsByReceiptId[receipt.id] =
                "La orden vinculada requiere purchase_orders.view."
            return
        }
        do {
            let order = try await repository.getPurchaseOrder(id: orderId)
            guard generation == detailGeneration else { return }
            guard contextMatches(readContext), order.id == orderId,
                  order.branchId == receipt.branchId,
                  order.supplierId == receipt.supplierId else {
                throw AppError.decoding("La orden vinculada no corresponde a la recepción.")
            }
            ordersByReceiptId[receipt.id] = order
        } catch {
            guard generation == detailGeneration else { return }
            ordersByReceiptId[receipt.id] = nil
            orderErrorsByReceiptId[receipt.id] = error.userFriendlyMessage
        }
    }

    private func validatedQuery(cursor: String?) -> AdminPurchaseReceiptListQuery? {
        let from = receivedFrom.trimmedOrNil
        let to = receivedTo.trimmedOrNil
        let fromDate = from.flatMap(AdminReceiptFilterInstant.init)
        let toDate = to.flatMap(AdminReceiptFilterInstant.init)

        if from != nil, fromDate == nil {
            errorMessage = "La fecha inicial debe ser un instante ISO 8601."
            return nil
        }
        if to != nil, toDate == nil {
            errorMessage = "La fecha final debe ser un instante ISO 8601."
            return nil
        }
        if let fromDate, let toDate, fromDate.sortKey > toDate.sortKey {
            errorMessage = "La fecha inicial no puede ser posterior a la fecha final."
            return nil
        }
        return AdminPurchaseReceiptListQuery(
            branchId: branchId.trimmedOrNil,
            supplierId: supplierId.trimmedOrNil,
            purchaseOrderId: purchaseOrderId.trimmedOrNil,
            status: statusFilter,
            receivedFrom: fromDate?.wire,
            receivedTo: toDate?.wire,
            limit: 50,
            cursor: cursor
        )
    }

    private func upsert(_ receipt: AdminPurchaseReceipt) {
        if let index = receipts.firstIndex(where: { $0.id == receipt.id }) {
            receipts[index] = receipt
        } else {
            receipts.insert(receipt, at: 0)
        }
        if statusFilter.apiValue != nil, statusFilter.apiValue != receipt.status.rawValue {
            receipts.removeAll(where: { $0.id == receipt.id })
        }
    }

    private func unique(_ values: [AdminPurchaseReceipt]) -> [AdminPurchaseReceipt] {
        var seen = Set<String>()
        return values.filter { seen.insert($0.id).inserted }
    }

}
