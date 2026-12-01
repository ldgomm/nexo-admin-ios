import Foundation

struct AdminReceiptTraceClient: Sendable {
    let apiClient: any APIClient

    func list(_ query: AdminPurchaseReceiptListRequestDTO) async throws -> AdminPurchaseReceiptListResponseDTO {
        var items = [URLQueryItem(name: "limit", value: String(query.limit))]
        for (key, raw) in [("branchId",query.branchId),("supplierId",query.supplierId),("purchaseOrderId",query.purchaseOrderId),
                           ("status",query.status),("receivedFrom",query.receivedFrom),("receivedTo",query.receivedTo),("cursor",query.cursor)] {
            if let value = raw?.trimmedOrNil { items.append(URLQueryItem(name:key,value:value)) }
        }
        let page: AdminPurchaseReceiptListResponseDTO = try await apiClient.adminProcurementRead(path: AdminProcurementRoutes.purchaseReceipts, items: items)
        guard page.purchaseReceipts.count <= query.limit, Set(page.purchaseReceipts.map(\.id)).count == page.purchaseReceipts.count,
              page.hasMore == (page.nextCursor != nil), !page.hasMore || (page.purchaseReceipts.count == query.limit &&
                page.nextCursor?.trimmedOrNil != nil && page.nextCursor != query.cursor),
              page.purchaseReceipts.allSatisfy({ row in
                (query.branchId == nil || row.branchId == query.branchId) &&
                (query.supplierId == nil || row.supplierId == query.supplierId) &&
                (query.purchaseOrderId == nil || row.purchaseOrderId == query.purchaseOrderId) &&
                (query.status == nil || row.status == query.status)
              }) else { throw AppError.decoding("The receipt page does not match the requested filters.") }
        return page
    }

    func detail(_ id: String) async throws -> AdminPurchaseReceiptEnvelopeDTO {
        try validate(id)
        let result: AdminPurchaseReceiptEnvelopeDTO = try await apiClient.adminProcurementRead(path: AdminProcurementRoutes.purchaseReceipt(id), items: [])
        guard result.data.id == id else { throw AppError.decoding("The server returned a different receipt.") }
        return result
    }

    func effects(_ id: String) async throws -> AdminPurchaseReceiptInventoryEffectsEnvelopeDTO {
        try validate(id)
        let result: AdminPurchaseReceiptInventoryEffectsEnvelopeDTO = try await apiClient.adminProcurementRead(path: AdminProcurementRoutes.purchaseReceiptInventoryEffects(id), items: [])
        guard result.data.receiptId == id else { throw AppError.decoding("The stock movements belong to a different receipt.") }
        return result
    }

    private func validate(_ id: String) throws {
        guard id.range(of: #"^prcpt_[A-Za-z0-9][A-Za-z0-9._-]{0,120}\z"#, options: .regularExpression) != nil
        else { throw AppError.validation("Invalid receipt identifier.") }
    }
}
