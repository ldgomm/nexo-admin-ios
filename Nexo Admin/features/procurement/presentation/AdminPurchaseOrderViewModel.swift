//
//  AdminPurchaseOrderViewModel.swift
//  Nexo Admin
//
//  Created by José Ruiz on 29/7/26.
//
//  27R.N.3 — Permission-gated, read-only purchase order oversight state.
//

import Combine
import Foundation

@MainActor
class AdminPurchaseOrderViewModel: ObservableObject {
    @Published var query = ""
    @Published var branchId = ""
    @Published var supplierId = ""
    @Published var expectedFrom = ""
    @Published var expectedTo = ""
    @Published var statusFilter: AdminPurchaseOrderStatusFilter = .all

    @Published private(set) var purchaseOrders: [AdminPurchaseOrder] = []
    @Published private(set) var isLoading = false
    @Published private(set) var isLoadingMore = false
    @Published private(set) var isLoadingDetail = false
    @Published private(set) var hasMore = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var detailErrorMessage: String?

    private let repository: any AdminProcurementRepository
    private let permissions: Set<String>
    private var nextCursor: String?
    private var activeQuery: AdminPurchaseOrderListQuery?
    private var refreshGeneration = 0
    private var detailGeneration = 0
    private var listContext: APICommandContext?

    private func contextMatches(_ origin: APICommandContext?) -> Bool {
        do { return try repository.supplierReadContext() == origin } catch { return false }
    }

    private func clearOrders() {
        purchaseOrders = []
        nextCursor = nil
        hasMore = false
        activeQuery = nil
    }

    init(repository: any AdminProcurementRepository, permissions: Set<String>) {
        self.repository = repository
        self.permissions = permissions
    }

    var canView: Bool { AdminPurchaseOrderAccess.canView(permissions) }
    var canViewCosts: Bool { AdminPurchaseOrderAccess.canViewCosts(permissions) }
    var canViewReceipts: Bool { AdminPurchaseReceiptAccess.canView(permissions) }
    var hasActiveFilters: Bool {
        query.trimmedOrNil != nil
            || branchId.trimmedOrNil != nil
            || supplierId.trimmedOrNil != nil
            || expectedFrom.trimmedOrNil != nil
            || expectedTo.trimmedOrNil != nil
            || statusFilter != .all
    }

    func order(id: String) -> AdminPurchaseOrder? {
        guard contextMatches(listContext) else { return nil }
        return purchaseOrders.first(where: { $0.id == id })
    }

    var deliveryReviewContext: APICommandContext? { try? repository.supplierReadContext() }

    func deliveryReview(for selected: AdminPurchaseOrder) async throws -> AdminOrderDeliveryReview {
        guard canView, canViewReceipts else { throw AppError.forbidden }
        let origin = try repository.supplierReadContext()
        guard contextMatches(listContext), let known = order(id: selected.id),
              known.branchId == selected.branchId, known.supplierId == selected.supplierId else {
            throw APICommandError.contextChanged
        }
        return try await AdminOrderDeliveryReview.load(id: selected.id, branch: selected.branchId, supplier: selected.supplierId,
            checkContext: {
                guard try self.repository.supplierReadContext() == origin else { throw APICommandError.contextChanged }
            }, order: { try await self.repository.getPurchaseOrder(id: $0) },
            receipts: { try await self.repository.listPurchaseReceipts(query: $0) })
    }

    func makeReceiptViewModel(for purchaseOrderId: String) -> AdminPurchaseReceiptViewModel {
        AdminPurchaseReceiptViewModel(
            repository: repository,
            permissions: permissions,
            purchaseOrderId: purchaseOrderId,
            branchId: order(id: purchaseOrderId)?.branchId
        )
    }

    func loadIfNeeded() async {
        guard purchaseOrders.isEmpty || !contextMatches(listContext) else { return }
        await refresh()
    }

    func refresh() async {
        guard canView else {
            purchaseOrders = []
            hasMore = false
            errorMessage = "Tu usuario no tiene permiso para supervisar órdenes de compra."
            return
        }
        guard let request = validatedQuery(cursor: nil) else { return }

        if !contextMatches(listContext) { clearOrders() }
        detailGeneration += 1
        isLoadingDetail = false
        refreshGeneration += 1
        isLoadingMore = false
        let generation = refreshGeneration
        isLoading = true
        errorMessage = nil
        defer {
            if generation == refreshGeneration { isLoading = false }
        }

        do {
            let origin = try repository.supplierReadContext()
            let page = try await repository.listPurchaseOrders(query: request)
            guard generation == refreshGeneration else { return }
            guard contextMatches(origin) else { throw APICommandError.contextChanged }
            listContext = origin
            purchaseOrders = unique(page.purchaseOrders)
            nextCursor = page.nextCursor
            hasMore = page.hasMore && page.nextCursor?.trimmedOrNil != nil
            activeQuery = request
        } catch {
            guard generation == refreshGeneration else { return }
            clearOrders()
            if error as? AppError == .forbidden && request.branchId == nil {
                errorMessage = "Indica la sucursal autorizada en los filtros de órdenes."
            } else { errorMessage = error.userFriendlyMessage }
        }
    }

    func loadMoreIfNeeded(current order: AdminPurchaseOrder) async {
        guard order.id == purchaseOrders.last?.id else { return }
        await loadNextPage()
    }

    func loadNextPage() async {
        guard canView, hasMore, !isLoading, !isLoadingMore,
              let cursor = nextCursor?.trimmedOrNil,
              let activeQuery else { return }

        guard contextMatches(listContext) else { clearOrders(); return }
        let generation = refreshGeneration
        isLoadingMore = true
        errorMessage = nil
        defer { if generation == refreshGeneration { isLoadingMore = false } }

        do {
            let page = try await repository.listPurchaseOrders(
                query: AdminPurchaseOrderListQuery(
                    branchId: activeQuery.branchId,
                    supplierId: activeQuery.supplierId,
                    status: activeQuery.status,
                    expectedFrom: activeQuery.expectedFrom,
                    expectedTo: activeQuery.expectedTo,
                    query: activeQuery.query,
                    limit: activeQuery.limit,
                    cursor: cursor
                )
            )
            guard generation == refreshGeneration else { return }
            guard contextMatches(listContext) else { clearOrders(); return }
            purchaseOrders = unique(purchaseOrders + page.purchaseOrders)
            nextCursor = page.nextCursor
            hasMore = page.hasMore && page.nextCursor?.trimmedOrNil != nil
        } catch {
            guard generation == refreshGeneration else { return }
            if !contextMatches(listContext) || error as? AppError == .forbidden || error as? AppError == .unauthorized { clearOrders() }
            errorMessage = error.userFriendlyMessage
        }
    }

    func refreshDetail(id: String) async {
        guard canView else {
            detailErrorMessage = "Tu usuario no tiene permiso para consultar esta orden."
            return
        }
        if !contextMatches(listContext) { clearOrders() }
        detailGeneration += 1
        let generation = detailGeneration
        isLoadingDetail = true
        detailErrorMessage = nil
        defer { if generation == detailGeneration { isLoadingDetail = false } }
        do {
            let origin = try repository.supplierReadContext()
            let row = try await repository.getPurchaseOrder(id: id)
            guard generation == detailGeneration else { return }
            guard row.id == id, contextMatches(origin) else { throw APICommandError.contextChanged }
            guard row.version > 0 else { throw AppError.decoding("Versión de compras no válida.") }
            if let known = order(id: id) {
                guard row.branchId == known.branchId, row.supplierId == known.supplierId,
                      row.version >= known.version else {
                    throw AppError.decoding("El detalle no corresponde a la versión consultada. Actualiza la lista.")
                }
            }
            listContext = origin
            upsert(row)
        } catch {
            guard generation == detailGeneration else { return }
            if !contextMatches(listContext) { clearOrders() }
            purchaseOrders.removeAll { $0.id == id }
            detailErrorMessage = error.userFriendlyMessage
        }
    }

    func clearFilters() async {
        query = ""
        branchId = ""
        supplierId = ""
        expectedFrom = ""
        expectedTo = ""
        statusFilter = .all
        await refresh()
    }

    func clearMessages() {
        errorMessage = nil
        detailErrorMessage = nil
    }

    private func validatedQuery(cursor: String?) -> AdminPurchaseOrderListQuery? {
        let from = expectedFrom.trimmedOrNil
        let to = expectedTo.trimmedOrNil
        if let from, !Self.isValidDate(from) {
            errorMessage = "La fecha inicial debe usar AAAA-MM-DD."
            return nil
        }
        if let to, !Self.isValidDate(to) {
            errorMessage = "La fecha final debe usar AAAA-MM-DD."
            return nil
        }
        if let from, let to, from > to {
            errorMessage = "La fecha inicial no puede ser posterior a la fecha final."
            return nil
        }
        return AdminPurchaseOrderListQuery(
            branchId: branchId.trimmedOrNil,
            supplierId: supplierId.trimmedOrNil,
            status: statusFilter,
            expectedFrom: from,
            expectedTo: to,
            query: query.trimmedOrNil,
            limit: 50,
            cursor: cursor
        )
    }

    private func upsert(_ order: AdminPurchaseOrder) {
        if let index = purchaseOrders.firstIndex(where: { $0.id == order.id }) {
            purchaseOrders[index] = order
        } else {
            purchaseOrders.insert(order, at: 0)
        }
        if statusFilter.apiValue != nil, statusFilter.apiValue != order.status.rawValue {
            purchaseOrders.removeAll(where: { $0.id == order.id })
        }
    }

    private func unique(_ values: [AdminPurchaseOrder]) -> [AdminPurchaseOrder] {
        var seen = Set<String>()
        return values.filter { seen.insert($0.id).inserted }
    }

    private static func isValidDate(_ raw: String) -> Bool {
        guard raw.range(of: #"^[0-9]{4}-[0-9]{2}-[0-9]{2}$"#, options: .regularExpression) != nil else {
            return false
        }
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.isLenient = false
        guard let date = formatter.date(from: raw) else { return false }
        return formatter.string(from: date) == raw
    }
}
