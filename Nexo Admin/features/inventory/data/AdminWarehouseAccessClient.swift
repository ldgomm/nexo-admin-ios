import Foundation

enum WarehouseOperation: String, Codable, CaseIterable, Sendable {
    case receive = "RECEIVE", putAway = "PUT_AWAY", pick = "PICK", pack = "PACK"
    case dispatch = "DISPATCH", deliver = "DELIVER", returns = "RETURN", transportCost = "TRANSPORT_COST"

    var title: String {
        switch self {
        case .receive: return "Recibir mercancía"
        case .putAway: return "Ubicar mercancía"
        case .pick: return "Preparar pedidos"
        case .pack: return "Empacar"
        case .dispatch: return "Despachar"
        case .deliver: return "Entregar"
        case .returns: return "Gestionar devoluciones"
        case .transportCost: return "Registrar costos de transporte"
        }
    }
}

struct WarehouseOperationCoverage: Decodable, Identifiable, Sendable {
    let operation: WarehouseOperation
    let operators, warehouseOperators, locationOperators, locations: Int64
    var id: WarehouseOperation { operation }

    var valid: Bool {
        // An operator can have grants at both levels. The union cannot exceed the sum of the two groups.
        operators >= 0 && warehouseOperators >= 0 && locationOperators >= 0 && locations >= 0 &&
            warehouseOperators <= operators && locationOperators <= operators &&
            operators - warehouseOperators <= locationOperators && (locationOperators == 0) == (locations == 0)
    }
}

struct WarehouseAccessReport: Decodable, Sendable {
    let branchId, warehouseId, warehouseCode, warehouseName, asOf: String
    let operations: [WarehouseOperationCoverage]

    var evaluatedAt: Date? {
        guard asOf.range(of: #"^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]{1,6})?Z$"#,
                         options: .regularExpression) != nil else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = asOf.contains(".") ? [.withInternetDateTime, .withFractionalSeconds] : [.withInternetDateTime]
        return formatter.date(from: asOf)
    }

    func matches(_ selection: WarehouseDefaultSelection) -> Bool {
        selection.valid && branchId == selection.branchId && warehouseId == selection.warehouseId &&
            WarehouseRegistrationDraft.validCode(warehouseCode) && !warehouseName.isEmpty && warehouseName.unicodeScalars.count <= 256 &&
            evaluatedAt != nil && operations.map(\.operation) == WarehouseOperation.allCases && operations.allSatisfy(\.valid)
    }
}

struct AdminWarehouseAccessClient: Sendable {
    static let path = "/api/v1/admin/inventory/warehouses/operational-access"
    let apiClient: APIClient

    func context() throws -> APICommandContext { try AdminWarehouseCommandTransport(apiClient: apiClient).context() }

    static func accepts(_ endpoint: APIEndpoint, hasBody: Bool, matching expectedPath: String = AdminWarehouseAccessClient.path) -> Bool {
        let items = endpoint.queryItems
        let validItems = expectedPath == AdminWarehouseDirectoryClient.assignedPath ?
            AdminWarehouseDirectoryClient.validQuery(items) :
            items.map(\.name) == ["branchId","warehouseId"] && items.allSatisfy { $0.value.map(WarehouseDefaultSelection.validReference) == true }
        return endpoint.path == expectedPath && endpoint.method == .get && !hasBody && endpoint.requiresAuth && endpoint.requiresOrganization &&
            endpoint.readContext != nil && endpoint.headers.isEmpty && endpoint.idempotencyKey == nil && endpoint.branchId == nil &&
            endpoint.catalogRevision == nil && endpoint.bodylessCommandContext == nil && endpoint.warehouseCommandContext == nil &&
            endpoint.inventoryAdjustmentContext == nil && endpoint.customerMatchContext == nil && endpoint.customerImportContext == nil &&
            endpoint.supplierRegistrationContext == nil && endpoint.supplierChangeContext == nil &&
            validItems
    }

    func coverage(for selection: WarehouseDefaultSelection, origin: APICommandContext) async throws -> WarehouseAccessReport {
        guard selection.valid else { throw APICommandError.invalidRequest }
        guard try context() == origin else { throw APICommandError.contextChanged }
        let items = [URLQueryItem(name: "branchId", value: selection.branchId), URLQueryItem(name: "warehouseId", value: selection.warehouseId)]
        var endpoint = APIEndpoint(path: Self.path, method: .get, queryItems: items, requiresOrganization: true)
        endpoint.readContext = origin
        let report: WarehouseAccessReport = try await apiClient.send(endpoint)
        guard try context() == origin else { throw APICommandError.contextChanged }
        guard report.matches(selection) else { throw AppError.decoding("La cobertura recibida no corresponde a la bodega o contiene cifras incompatibles.") }
        return report
    }
}
