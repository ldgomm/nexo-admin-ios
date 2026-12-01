import Foundation

struct AdminPurchaseOrderClient: Sendable {
    let apiClient: any APIClient

    func list(_ request: AdminPurchaseOrderListRequestDTO) async throws -> AdminPurchaseOrderListResponseDTO {
        var items = [URLQueryItem(name: "limit", value: String(request.limit))]
        for (name, raw) in [("branchId", request.branchId), ("supplierId", request.supplierId), ("status", request.status),
                            ("expectedFrom", request.expectedFrom), ("expectedTo", request.expectedTo),
                            ("query", request.query), ("cursor", request.cursor)] {
            if let value = raw?.trimmedOrNil { items.append(URLQueryItem(name: name, value: value)) }
        }
        let page: AdminPurchaseOrderListResponseDTO = try await apiClient.adminProcurementRead(path: AdminProcurementRoutes.purchaseOrders, items: items)
        guard page.purchaseOrders.count <= request.limit, Set(page.purchaseOrders.map(\.id)).count == page.purchaseOrders.count,
              page.hasMore == (page.nextCursor != nil),
              !page.hasMore || (page.purchaseOrders.count == request.limit && page.nextCursor?.trimmedOrNil != nil && page.nextCursor != request.cursor)
        else { throw AppError.decoding("La paginación de órdenes es inconsistente.") }
        return page
    }

    func detail(id: String) async throws -> AdminPurchaseOrderEnvelopeDTO {
        guard id.range(of: #"^po_[A-Za-z0-9][A-Za-z0-9._-]{0,124}\z"#, options: .regularExpression) != nil
        else { throw AppError.validation("Identificador de orden inválido.") }
        let response: AdminPurchaseOrderEnvelopeDTO = try await apiClient.adminProcurementRead(path: AdminProcurementRoutes.purchaseOrder(id), items: [])
        guard response.data.id == id else { throw AppError.decoding("La respuesta corresponde a otra orden.") }
        return response
    }
}

extension APIClient {
    func adminProcurementRead<Response: Decodable & Sendable>(path: String, items: [URLQueryItem]) async throws -> Response {
        try Task.checkCancellation()
        let provider = self as? APIReadContextProviding
        var endpoint = APIEndpoint(path: path, method: .get, queryItems: items, requiresOrganization: true)
        endpoint.readContext = try provider?.currentReadContext()
        let result: Response = try await send(endpoint)
        try Task.checkCancellation()
        guard try provider?.currentReadContext() == endpoint.readContext else { throw APICommandError.contextChanged }
        return result
    }
}
