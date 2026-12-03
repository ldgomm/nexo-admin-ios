//
//  AdminInventoryAPI.swift
//  Nexo Admin
//
//  Created by José Ruiz on 29/7/26.
//

import Foundation

protocol AdminInventoryAPI: Sendable {
    var warehouseRegistration: AdminWarehouseRegistrationClient? { get }
    func listTrackedUnits(scope: AdminInventoryUnitScope, branchId: String, warehouseId: String) async throws -> [AdminInventoryTrackedUnit]
    func listLots(balanceId: String, branchId: String, warehouseId: String) async throws -> [AdminInventoryLot]
    func listWarehouses(branchId: String) async throws -> [AdminInventoryWarehouse]
    func listInventory(branchId: String?, activityId: String, query: String?) async throws -> AdminInventoryStockResponseDTO
    func listMovements(branchId: String, catalogItemId: String, warehouseId: String?) async throws -> AdminInventoryMovementsResponseDTO
    func updatePolicy(catalogItemId: String, request: AdminInventoryPolicyRequestDTO) async throws -> AdminInventoryPolicyResponseDTO
    func adjustmentContext() throws -> AdminInventoryAdjustmentContext
    func adjust(_ request: AdminInventoryAdjustmentRequestDTO, session: APICommandContext) async throws -> AdminInventoryAdjustmentResponseDTO
    func downloadConsolidatedKardex(
        branchId: String, activityId: String, from: String, to: String,
        warehouseId: String?, movementType: String?
    ) async throws -> APIDataResponse
}
extension AdminInventoryAPI {
    var warehouseRegistration: AdminWarehouseRegistrationClient? { nil }
    func downloadConsolidatedKardex(
        branchId: String, activityId: String, from: String, to: String,
        warehouseId: String?, movementType: String?
    ) async throws -> APIDataResponse {
        throw AppError.transport("El cliente de inventario no soporta descarga de archivos.")
    }
}

struct RemoteAdminInventoryAPI: AdminInventoryAPI {
    var warehouseRegistration: AdminWarehouseRegistrationClient? { .init(apiClient:apiClient) }
    let apiClient: APIClient

    func listLots(balanceId: String, branchId: String, warehouseId: String) async throws -> [AdminInventoryLot] {
        let rows = try await readBalancePages(AdminInventoryLotPage.self, scope: .init(balanceId: balanceId),
                                              branch: branchId, warehouse: warehouseId, resource: "lots")
        return rows.sorted(by: AdminInventoryLot.byExpiry)
    }

    func listTrackedUnits(scope: AdminInventoryUnitScope, branchId: String, warehouseId: String) async throws -> [AdminInventoryTrackedUnit] {
        try await readBalancePages(AdminInventoryUnitPage.self, scope: scope, branch: branchId, warehouse: warehouseId, resource: "tracked-units")
    }

    private func readBalancePages<Page: AdminInventoryBalancePage>(
        _ type: Page.Type, scope: AdminInventoryUnitScope, branch: String, warehouse: String, resource: String
    ) async throws -> [Page.Row] {
        guard let balance = UUID(uuidString: scope.balanceId)?.uuidString.lowercased(), !warehouse.isEmpty, !branch.isEmpty else {
            throw AppError.validation("Selecciona un saldo con sucursal y bodega.")
        }
        var path = "/api/v1/business/inventory/balances/\(balance)"
        var lot: String?
        if let input = scope.lotBalanceId {
            guard let id = UUID(uuidString: input)?.uuidString.lowercased() else { throw AppError.validation("Selecciona un lote válido.") }
            lot = id
            path += "/lots/\(id)"
        }
        let provider = apiClient as? APIReadContextProviding
        let context = try provider?.currentReadContext()
        var endpoint = APIEndpoint(path: path + "/" + resource, method: .get, requiresOrganization: true)
        endpoint.readContext = context
        var rows: [Page.Row] = []
        var cursor: String?
        repeat {
            try Task.checkCancellation()
            endpoint.queryItems = [URLQueryItem(name: "branchId", value: branch), URLQueryItem(name: "warehouseId", value: warehouse),
                                   URLQueryItem(name: "limit", value: "100")]
            if let cursor { endpoint.queryItems.append(URLQueryItem(name: "after", value: cursor)) }
            let page: Page = try await apiClient.send(endpoint)
            try Task.checkCancellation()
            if let provider, try provider.currentReadContext() != context { throw APICommandError.contextChanged }
            guard page.balanceId == balance, page.branchId == branch, page.warehouseId == warehouse, page.lotBalanceId == lot,
                  page.rows.count <= 100 else { throw Page.invalid }
            for row in page.rows {
                guard row.id > (rows.last?.id ?? "") else { throw Page.invalid }
                rows.append(row)
            }
            if let next = page.nextCursor {
                guard page.rows.count == 100, next == page.rows.last?.id else { throw Page.invalid }
            }
            cursor = page.nextCursor
        } while cursor != nil
        return rows
    }

    func listWarehouses(branchId: String) async throws -> [AdminInventoryWarehouse] {
        guard !branchId.isEmpty else { throw AppError.validation("Selecciona una sucursal.") }
        let provider = apiClient as? APIReadContextProviding
        let context = try provider?.currentReadContext()
        var endpoint = APIEndpoint(path: "/api/v1/business/inventory/warehouses", method: .get, requiresOrganization: true)
        endpoint.readContext = context
        var result: [AdminInventoryWarehouse] = []
        var identifiers = Set<String>()
        var after: String?
        repeat {
            try Task.checkCancellation()
            endpoint.queryItems = [URLQueryItem(name: "branchId", value: branchId), URLQueryItem(name: "limit", value: "100")]
            if let after { endpoint.queryItems.append(URLQueryItem(name: "after", value: after)) }
            let page: AdminWarehousePage = try await apiClient.send(endpoint)
            try Task.checkCancellation()
            if let provider, try provider.currentReadContext() != context { throw APICommandError.contextChanged }
            guard page.warehouses.count <= 100 else { throw AdminWarehousePage.invalid }
            for row in page.warehouses {
                guard row.branchId == branchId, !row.id.isEmpty, identifiers.insert(row.id).inserted,
                      !row.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      row.code.range(of: #"\A[A-Z0-9_.-]{1,64}\z"#, options: .regularExpression) != nil,
                      row.code > (result.last?.code ?? "") else { throw AdminWarehousePage.invalid }
                result.append(row)
            }
            if let next = page.nextCursor {
                guard page.warehouses.count == 100, next == page.warehouses.last?.code else { throw AdminWarehousePage.invalid }
            }
            after = page.nextCursor
        } while after != nil
        return result
    }

    func listInventory(branchId: String?, activityId: String, query: String?) async throws -> AdminInventoryStockResponseDTO {
        var filters = [URLQueryItem(name: "limit", value: "100")]
        append(&filters, name: "branchId", value: branchId)
        append(&filters, name: "activityId", value: activityId)
        append(&filters, name: "q", value: query)
        let provider = apiClient as? APIReadContextProviding
        let context = try provider?.currentReadContext()
        var endpoint = APIEndpoint(path: "/api/v1/business/inventory/stock", method: .get, requiresOrganization: true)
        endpoint.readContext = context
        var stock: [AdminInventoryStockItemDTO] = []
        var balances = Set<String>()
        var cursor: String?

        repeat {
            try Task.checkCancellation()
            endpoint.queryItems = filters
            append(&endpoint.queryItems, name: "cursor", value: cursor)
            let page: AdminInventoryStockPage = try await apiClient.send(endpoint)
            try Task.checkCancellation()
            if let provider, try provider.currentReadContext() != context {
                throw APICommandError.contextChanged
            }
            for row in page.stock {
                guard balances.insert(row.id).inserted else {
                    throw AppError.decoding("La consulta de existencias repitió un saldo. Vuelve a cargar el inventario.")
                }
                stock.append(row)
            }
            cursor = try page.continuation(after: cursor)
        } while cursor != nil
        return AdminInventoryStockResponseDTO(stock: stock)
    }

    func listMovements(branchId: String, catalogItemId: String, warehouseId: String?) async throws -> AdminInventoryMovementsResponseDTO {
        var queryItems = [
            URLQueryItem(name: "branchId", value: branchId),
            URLQueryItem(name: "limit", value: "100"),
        ]
        append(&queryItems, name: "warehouseId", value: warehouseId)
        return try await apiClient.send(
            APIEndpoint(
                path: "/api/v1/business/inventory/stock/\(pathComponent(catalogItemId))/movements",
                method: .get,
                queryItems: queryItems,
                requiresOrganization: true
            )
        )
    }

    func updatePolicy(catalogItemId: String, request: AdminInventoryPolicyRequestDTO) async throws -> AdminInventoryPolicyResponseDTO {
        try await apiClient.send(
            APIEndpoint(
                path: "/api/v1/business/products/\(pathComponent(catalogItemId))/inventory-settings",
                method: .patch,
                requiresOrganization: true
            ),
            body: request
        )
    }

    func adjustmentContext() throws -> AdminInventoryAdjustmentContext {
        guard let client = apiClient as? any APIInventoryContextProviding else { throw APICommandError.contextChanged }
        guard var location = URLComponents(url: client.inventoryServerURL, resolvingAgainstBaseURL: false),
              let scheme = location.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = location.host?.lowercased(), !host.isEmpty else { throw AppError.invalidURL }
        location.scheme = scheme
        location.host = host
        location.user = nil
        location.password = nil
        location.query = nil
        location.fragment = nil
        guard let server = location.string else { throw AppError.invalidURL }
        return try AdminInventoryAdjustmentContext(server: server, session: client.currentReadContext())
    }

    func adjust(_ request: AdminInventoryAdjustmentRequestDTO, session: APICommandContext) async throws -> AdminInventoryAdjustmentResponseDTO {
        guard let id = request.balanceId, let balance = UUID(uuidString: id) else {
            throw AppError.validation("Selecciona un saldo vigente antes de ajustar existencias.")
        }
        var endpoint = APIEndpoint(
            path: "/api/v1/business/inventory/balances/\(balance.uuidString.lowercased())/adjustments",
            method: .post, requiresOrganization: true, idempotencyKey: request.requestId
        )
        endpoint.inventoryAdjustmentContext = session
        return try await apiClient.send(endpoint, body: request)
    }

    func downloadConsolidatedKardex(
        branchId: String, activityId: String, from: String, to: String,
        warehouseId: String?, movementType: String?
    ) async throws -> APIDataResponse {
        guard let dataClient = apiClient as? any APIDataClient else {
            throw AppError.transport("El cliente HTTP no soporta descarga de archivos.")
        }
        var queryItems = [
            URLQueryItem(name: "branchId", value: branchId),
            URLQueryItem(name: "activityId", value: activityId),
            URLQueryItem(name: "from", value: from),
            URLQueryItem(name: "to", value: to),
            URLQueryItem(name: "timezone", value: "America/Guayaquil"),
        ]
        append(&queryItems, name: "warehouseId", value: warehouseId)
        append(&queryItems, name: "movementType", value: movementType)
        return try await dataClient.sendData(APIEndpoint(
            path: "/api/v1/business/exports/inventory/kardex.csv",
            method: .get, queryItems: queryItems, requiresOrganization: true
        ))
    }

    private func append(_ items: inout [URLQueryItem], name: String, value: String?) {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return }
        items.append(URLQueryItem(name: name, value: value))
    }

    private func pathComponent(_ raw: String) -> String {
        raw.addingPercentEncoding(withAllowedCharacters: .urlPathComponentAllowed) ?? raw
    }
}

struct AdminInventoryStockResponseDTO: Decodable, Sendable {
    let stock: [AdminInventoryStockItemDTO]
}

private struct AdminInventoryStockPage: Decodable, Sendable {
    let stock: [AdminInventoryStockItemDTO]
    let hasMore: Bool?
    let nextCursor: String?

    func continuation(after previous: String?) throws -> String? {
        switch (hasMore, nextCursor) {
        case (false, nil):
            return nil
        case (nil, nil) where previous == nil && stock.count < 100:
            // A short legacy response is complete. At the page limit its completeness is unknown.
            return nil
        case let (true, cursor?) where !cursor.isEmpty && cursor == stock.last?.id &&
            cursor == cursor.trimmingCharacters(in: .whitespacesAndNewlines):
            return cursor
        default:
            throw AppError.decoding("El servidor devolvió una página de existencias sin una continuación válida.")
        }
    }
}

struct AdminInventoryStockItemDTO: Decodable, Sendable {
    let id: String
    let branchId: String?
    let itemId: String
    let catalogItemId: String
    let quantityOnHand: String
    let quantityReserved: String
    let quantityAvailable: String
    let stockUnit: String
    let stockMin: String
    let lowStockThreshold: String
    let status: String
    let tracksInventory: Bool
    let allowNegativeStock: Bool
    let blockSaleWhenInsufficientStock: Bool
    let lastMovementAt: String?
    let updatedAt: String?
    let warehouseId: String?
    let quantityDamaged: String
    let quantityInTransit: String
    let averageCost: String?
    let lastCost: String?
    let referenceValue: String?
    let name: String?
    let sku: String?
    let barcode: String?
    let catalogStatus: String?
    let hasStockProfile: Bool

    private enum CodingKeys: String, CodingKey {
        case id, branchId, itemId, catalogItemId, quantityOnHand, quantityReserved, quantityAvailable
        case stockUnit, stockMin, lowStockThreshold, status, tracksInventory, allowNegativeStock
        case blockSaleWhenInsufficientStock, lastMovementAt, updatedAt, warehouseId, quantityDamaged
        case quantityInTransit, averageCost, lastCost, referenceValue, name, sku, barcode, catalogStatus
        case hasStockProfile
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        branchId = try container.decodeIfPresent(String.self, forKey: .branchId)
        itemId = try container.decode(String.self, forKey: .itemId)
        catalogItemId = try container.decodeIfPresent(String.self, forKey: .catalogItemId) ?? itemId
        quantityOnHand = try container.decodeIfPresent(String.self, forKey: .quantityOnHand) ?? "0"
        quantityReserved = try container.decodeIfPresent(String.self, forKey: .quantityReserved) ?? "0"
        quantityAvailable = try container.decodeIfPresent(String.self, forKey: .quantityAvailable) ?? "0"
        stockUnit = try container.decodeIfPresent(String.self, forKey: .stockUnit) ?? "unit"
        stockMin = try container.decodeIfPresent(String.self, forKey: .stockMin) ?? "0"
        lowStockThreshold = try container.decodeIfPresent(String.self, forKey: .lowStockThreshold) ?? stockMin
        status = try container.decodeIfPresent(String.self, forKey: .status) ?? "untracked"
        tracksInventory = try container.decodeIfPresent(Bool.self, forKey: .tracksInventory) ?? false
        allowNegativeStock = try container.decodeIfPresent(Bool.self, forKey: .allowNegativeStock) ?? true
        blockSaleWhenInsufficientStock = try container.decodeIfPresent(Bool.self, forKey: .blockSaleWhenInsufficientStock) ?? false
        lastMovementAt = try container.decodeIfPresent(String.self, forKey: .lastMovementAt)
        updatedAt = try container.decodeIfPresent(String.self, forKey: .updatedAt)
        warehouseId = try container.decodeIfPresent(String.self, forKey: .warehouseId)
        quantityDamaged = try container.decodeIfPresent(String.self, forKey: .quantityDamaged) ?? "0"
        quantityInTransit = try container.decodeIfPresent(String.self, forKey: .quantityInTransit) ?? "0"
        averageCost = try container.decodeIfPresent(String.self, forKey: .averageCost)
        lastCost = try container.decodeIfPresent(String.self, forKey: .lastCost)
        referenceValue = try container.decodeIfPresent(String.self, forKey: .referenceValue)
        name = try container.decodeIfPresent(String.self, forKey: .name)
        sku = try container.decodeIfPresent(String.self, forKey: .sku)
        barcode = try container.decodeIfPresent(String.self, forKey: .barcode)
        catalogStatus = try container.decodeIfPresent(String.self, forKey: .catalogStatus)
        hasStockProfile = try container.decodeIfPresent(Bool.self, forKey: .hasStockProfile) ?? true
    }
}

struct AdminInventoryMovementsResponseDTO: Decodable, Sendable {
    let movements: [AdminInventoryMovementDTO]
}

struct AdminInventoryMovementDTO: Decodable, Sendable {
    let id: String
    let branchId: String
    let itemId: String
    let catalogItemId: String
    let movementType: String
    let type: String
    let direction: String
    let quantity: String
    let quantityDelta: String
    let quantityBefore: String?
    let quantityAfter: String?
    let unitCode: String
    let sourceType: String?
    let sourceId: String?
    let reason: String?
    let occurredAt: String
    let warehouseId: String?
    let reasonCode: String?
    let createdBy: String?

    private enum CodingKeys: String, CodingKey {
        case id, branchId, itemId, inventoryItemId, catalogItemId, movementType, type, direction, quantity, quantityDelta
        case quantityBefore, quantityAfter, unitCode, sourceType, sourceId, reason, occurredAt, warehouseId
        case reasonCode, createdBy
    }

    private enum QuantityKeys: String, CodingKey { case quantity, unitCode }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        branchId = try container.decode(String.self, forKey: .branchId)
        itemId = try container.decodeIfPresent(String.self, forKey: .itemId)
            ?? container.decodeIfPresent(String.self, forKey: .catalogItemId)
            ?? container.decode(String.self, forKey: .inventoryItemId)
        catalogItemId = try container.decodeIfPresent(String.self, forKey: .catalogItemId) ?? itemId
        movementType = try container.decodeIfPresent(String.self, forKey: .movementType) ?? "movement"
        type = try container.decodeIfPresent(String.self, forKey: .type) ?? movementType
        direction = try container.decodeIfPresent(String.self, forKey: .direction) ?? "neutral"
        if let amount = try? container.nestedContainer(keyedBy: QuantityKeys.self, forKey: .quantity) {
            quantity = try amount.decode(String.self, forKey: .quantity)
            unitCode = try amount.decode(String.self, forKey: .unitCode)
        } else {
            quantity = try container.decodeIfPresent(String.self, forKey: .quantity) ?? "0"
            unitCode = try container.decodeIfPresent(String.self, forKey: .unitCode) ?? "unit"
        }
        quantityDelta = try container.decodeIfPresent(String.self, forKey: .quantityDelta) ?? quantity
        quantityBefore = try container.decodeIfPresent(String.self, forKey: .quantityBefore)
        quantityAfter = try container.decodeIfPresent(String.self, forKey: .quantityAfter)
        sourceType = try container.decodeIfPresent(String.self, forKey: .sourceType)
        sourceId = try container.decodeIfPresent(String.self, forKey: .sourceId)
        reason = try container.decodeIfPresent(String.self, forKey: .reason)
        occurredAt = try container.decode(String.self, forKey: .occurredAt)
        warehouseId = try container.decodeIfPresent(String.self, forKey: .warehouseId)
        reasonCode = try container.decodeIfPresent(String.self, forKey: .reasonCode)
        createdBy = try container.decodeIfPresent(String.self, forKey: .createdBy)
    }
}

struct AdminInventoryPolicyRequestDTO: Encodable, Sendable {
    let tracksInventory: Bool
    let stockUnit: String
    let lowStockThreshold: String
    let allowNegativeStock: Bool
    let blockSaleWhenInsufficientStock: Bool
    let reason: String
    let defaultWarehouseId: String?
    let valuationMode: String?
    let referenceCost: String?
}

struct AdminInventoryPolicyResponseDTO: Decodable, Sendable {
    let itemId: String
    let catalogItemId: String
    let branchId: String?
    let tracksInventory: Bool
    let stockUnit: String
    let lowStockThreshold: String
    let allowNegativeStock: Bool
    let blockSaleWhenInsufficientStock: Bool
    let updatedAt: String
    let defaultWarehouseId: String?
    let valuationMode: String?
    let referenceCost: String?

    private enum CodingKeys: String, CodingKey {
        case itemId, catalogItemId, branchId, tracksInventory, stockUnit, stockMin, lowStockThreshold
        case allowNegativeStock, blockSaleWhenInsufficientStock, updatedAt, defaultWarehouseId
        case valuationMode, referenceCost
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        itemId = try container.decode(String.self, forKey: .itemId)
        catalogItemId = try container.decodeIfPresent(String.self, forKey: .catalogItemId) ?? itemId
        branchId = try container.decodeIfPresent(String.self, forKey: .branchId)
        tracksInventory = try container.decode(Bool.self, forKey: .tracksInventory)
        stockUnit = try container.decodeIfPresent(String.self, forKey: .stockUnit) ?? "unit"
        lowStockThreshold = try container.decodeIfPresent(String.self, forKey: .lowStockThreshold)
            ?? (try container.decodeIfPresent(String.self, forKey: .stockMin))
            ?? "0"
        allowNegativeStock = try container.decodeIfPresent(Bool.self, forKey: .allowNegativeStock) ?? true
        blockSaleWhenInsufficientStock = try container.decodeIfPresent(Bool.self, forKey: .blockSaleWhenInsufficientStock) ?? false
        updatedAt = try container.decode(String.self, forKey: .updatedAt)
        defaultWarehouseId = try container.decodeIfPresent(String.self, forKey: .defaultWarehouseId)
        valuationMode = try container.decodeIfPresent(String.self, forKey: .valuationMode)
        referenceCost = try container.decodeIfPresent(String.self, forKey: .referenceCost)
    }
}

struct AdminInventoryAdjustmentRequestDTO: Encodable, Sendable {
    let branchId: String
    let catalogItemId: String
    let adjustmentType: String
    let quantity: String
    let reason: String
    let notes: String?
    let unitCode: String
    let requestId: String
    let allowNegativeStock: Bool
    let warehouseId: String?
    let reasonCode: String?
    let unitCost: String?
    var balanceId: String? = nil
}

struct AdminInventoryAdjustmentResponseDTO: Decodable, Sendable {
    let balance: AdminInventoryStockItemDTO
    let movement: AdminInventoryMovementDTO
    let idempotencyReplayed: Bool
}


private struct AdminWarehousePage: Decodable {
    let warehouses: [AdminInventoryWarehouse]
    let nextCursor: String?
    static var invalid: AppError { .decoding("No se pudo verificar la lista de bodegas. Vuelve a cargarla.") }

    private enum CodingKeys: String, CodingKey { case warehouses, nextCursor }
    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        warehouses = try fields.decode([AdminInventoryWarehouse].self, forKey: .warehouses)
        nextCursor = try fields.decode(String?.self, forKey: .nextCursor)
    }
}

private extension CharacterSet {
    static let urlPathComponentAllowed: CharacterSet = {
        var set = CharacterSet.urlPathAllowed
        set.remove(charactersIn: "/?#")
        return set
    }()
}

private struct AdminInventoryLotPage: Decodable {
    let balanceId: String
    let branchId: String
    let warehouseId: String
    let lots: [AdminInventoryLot]
    let nextCursor: String?
    static var invalid: AppError { .decoding("No se pudo verificar la lista de lotes de esta bodega. Vuelve a cargarla.") }

    enum CodingKeys: String, CodingKey { case balanceId, branchId, warehouseId, lots, nextCursor }
    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        balanceId = try fields.decode(String.self, forKey: .balanceId)
        branchId = try fields.decode(String.self, forKey: .branchId)
        warehouseId = try fields.decode(String.self, forKey: .warehouseId)
        lots = try fields.decode([AdminInventoryLot].self, forKey: .lots)
        nextCursor = try fields.decode(String?.self, forKey: .nextCursor)
    }
}

private protocol AdminInventoryBalancePage: Decodable, Sendable {
    associatedtype Row: Identifiable & Sendable where Row.ID == String
    var balanceId: String { get }
    var branchId: String { get }
    var warehouseId: String { get }
    var lotBalanceId: String? { get }
    var rows: [Row] { get }
    var nextCursor: String? { get }
    static var invalid: AppError { get }
}

extension AdminInventoryLotPage: AdminInventoryBalancePage {
    var rows: [AdminInventoryLot] { lots }
    var lotBalanceId: String? { nil }
}

private struct AdminInventoryUnitPage: AdminInventoryBalancePage {
    let balanceId: String
    let branchId: String
    let warehouseId: String
    let lotBalanceId: String?
    let rows: [AdminInventoryTrackedUnit]
    let nextCursor: String?
    static var invalid: AppError { .decoding("No se pudo verificar la lista de unidades. Vuelve a cargarla.") }

    enum CodingKeys: String, CodingKey { case balanceId, branchId, warehouseId, lotBalanceId, units, nextCursor }
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        balanceId = try values.decode(String.self, forKey: .balanceId)
        branchId = try values.decode(String.self, forKey: .branchId)
        warehouseId = try values.decode(String.self, forKey: .warehouseId)
        lotBalanceId = try values.decode(String?.self, forKey: .lotBalanceId)
        rows = try values.decode([AdminInventoryTrackedUnit].self, forKey: .units)
        nextCursor = try values.decode(String?.self, forKey: .nextCursor)
        if let lotBalanceId, rows.contains(where: { $0.lotBalanceId != lotBalanceId }) { throw Self.invalid }
    }
}
