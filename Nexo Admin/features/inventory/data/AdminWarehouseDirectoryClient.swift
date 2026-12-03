import Foundation

struct AdminInventoryWarehouse: Decodable, Identifiable, Equatable, Sendable {
    let id: String
    let branchId: String
    let code: String
    let name: String
    let isDefault: Bool
}

struct AdminWarehousePage: Decodable, Sendable {
    let branchId: String?
    let warehouses: [AdminInventoryWarehouse]
    let nextCursor: String?
    static var invalid: AppError { .decoding("No se pudo verificar la lista de bodegas. Vuelve a cargarla.") }

    private enum CodingKeys: String, CodingKey { case branchId, warehouses, nextCursor }
    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        branchId = try fields.decodeIfPresent(String.self, forKey: .branchId)
        warehouses = try fields.decode([AdminInventoryWarehouse].self, forKey: .warehouses)
        nextCursor = try fields.decode(String?.self, forKey: .nextCursor)
    }
}

struct AdminWarehouseDirectoryClient: Sendable {
    static let assignedPath = "/api/v1/business/inventory/warehouses/assigned"
    let apiClient: APIClient

    static func validQuery(_ items: [URLQueryItem]) -> Bool {
        let names = items.map(\.name)
        guard names == ["branchId","limit"] || names == ["branchId","limit","after"],
              let branch = items[0].value, WarehouseDefaultSelection.validReference(branch),
              let value = items[1].value, let size = Int(value), (1...200).contains(size), String(size) == value else { return false }
        return items.count == 2 || items[2].value.map(WarehouseRegistrationDraft.validCode) == true
    }

    private func page(branchId: String, after: String?, limit: Int, assigned: Bool, context: APICommandContext?) async throws -> AdminWarehousePage {
        try Task.checkCancellation()
        let provider = apiClient as? APIReadContextProviding
        if assigned {
            guard WarehouseDefaultSelection.validReference(branchId), (1...200).contains(limit),
                  after.map(WarehouseRegistrationDraft.validCode) ?? true else { throw APICommandError.invalidRequest }
            guard let context, let provider, try provider.currentReadContext() == context else { throw APICommandError.contextChanged }
        }
        let path = assigned ? Self.assignedPath : "/api/v1/business/inventory/warehouses"
        var endpoint = APIEndpoint(path: path, method: .get, requiresOrganization: true)
        endpoint.readContext = context
        endpoint.queryItems = [.init(name: "branchId", value: branchId), .init(name: "limit", value: String(limit))]
        if let after { endpoint.queryItems.append(.init(name: "after", value: after)) }
        let page: AdminWarehousePage = try await apiClient.send(endpoint)
        try Task.checkCancellation()
        if let provider, try provider.currentReadContext() != context { throw APICommandError.contextChanged }
        guard (!assigned || page.branchId == branchId), page.warehouses.count <= limit else { throw AdminWarehousePage.invalid }
        var previous = after ?? ""
        var identifiers = Set<String>()
        for row in page.warehouses {
            guard row.branchId == branchId, !row.id.isEmpty, identifiers.insert(row.id).inserted,
                  !assigned || WarehouseDefaultSelection.validReference(row.id),
                  !row.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  WarehouseRegistrationDraft.validCode(row.code), row.code > previous else { throw AdminWarehousePage.invalid }
            previous = row.code
        }
        if let next = page.nextCursor {
            guard page.warehouses.count == limit, next == page.warehouses.last?.code else { throw AdminWarehousePage.invalid }
        }
        return page
    }

    func assignedPage(branchId: String, after: String?, limit: Int, origin: APICommandContext) async throws -> AdminWarehousePage {
        try await page(branchId: branchId, after: after, limit: limit, assigned: true, context: origin)
    }

    func all(branchId: String, assignedTo origin: APICommandContext? = nil) async throws -> [AdminInventoryWarehouse] {
        guard !branchId.isEmpty else { throw AppError.validation("Selecciona una sucursal.") }
        let context = try origin ?? (apiClient as? APIReadContextProviding)?.currentReadContext()
        var rows: [AdminInventoryWarehouse] = []
        var identifiers = Set<String>()
        var after: String?
        repeat {
            let result = try await page(branchId: branchId, after: after, limit: 100, assigned: origin != nil, context: context)
            for row in result.warehouses {
                guard identifiers.insert(row.id).inserted else { throw AdminWarehousePage.invalid }
                rows.append(row)
            }
            after = result.nextCursor
        } while after != nil
        return rows
    }
}
