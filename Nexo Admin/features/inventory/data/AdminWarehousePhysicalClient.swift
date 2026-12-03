import Foundation

struct WarehousePhysicalAddress: Codable, Equatable, Sendable {
    let aisle, bin: String
    static let empty = WarehousePhysicalAddress(aisle: "", bin: "")
    var valid: Bool {
        [aisle,bin].allSatisfy { value in
            value == value.trimmingCharacters(in: .whitespacesAndNewlines) && value.unicodeScalars.count <= 64 &&
                !value.unicodeScalars.contains { $0.value < 32 || (127...159).contains($0.value) }
        }
    }
    var canPropose: Bool { valid && self != .empty }
}

struct WarehousePhysicalSnapshot: Codable, Equatable, Sendable {
    enum State: String, Codable, Sendable { case absent = "ABSENT", active = "ACTIVE", unavailable = "UNAVAILABLE" }
    let branchId, warehouseId, warehouseCode, warehouseName: String
    let state: State
    let address: WarehousePhysicalAddress
    var selection: WarehouseDefaultSelection { .init(branchId: branchId, warehouseId: warehouseId) }

    func matches(_ choice: WarehouseDefaultSelection) -> Bool {
        choice.valid && selection == choice && WarehouseRegistrationDraft.validCode(warehouseCode) &&
            !warehouseName.isEmpty && warehouseName.unicodeScalars.count <= 256 && address.valid &&
            (state == .active || address == .empty)
    }
}

struct WarehousePhysicalReview: Codable, Equatable, Sendable {
    let current: WarehousePhysicalSnapshot
    let proposed: WarehousePhysicalAddress
    let reviewToken: String?
    private enum CodingKeys: String, CodingKey { case current, proposed, reviewToken }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        current = try c.decode(WarehousePhysicalSnapshot.self, forKey: .current)
        proposed = try c.decode(WarehousePhysicalAddress.self, forKey: .proposed)
        reviewToken = try c.decode(String?.self, forKey: .reviewToken)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(current, forKey: .current)
        try c.encode(proposed, forKey: .proposed)
        try c.encode(reviewToken, forKey: .reviewToken)
    }

    func matches(_ choice: WarehouseDefaultSelection, address: WarehousePhysicalAddress) -> Bool {
        guard current.matches(choice), proposed == address, proposed.canPropose else { return false }
        if current.state == .unavailable || current.address == proposed { return reviewToken == nil }
        guard let token = reviewToken else { return false }
        return token.utf8.count == 64 && token.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
}

struct WarehousePhysicalReceipt: Decodable, Sendable {
    let branchId, warehouseId, reviewToken: String
    let requestId: UUID
    let previous, applied: WarehousePhysicalAddress
}

struct WarehousePhysicalReader: Sendable {
    enum Access: Sendable { case administration, assignment }
    static let assignedPath = "/api/v1/business/inventory/warehouses/physical-location"
    let apiClient: APIClient
    let access: Access

    var path: String { access == .assignment ? Self.assignedPath : AdminWarehousePhysicalClient.readPath }
    func context() throws -> APICommandContext { try AdminWarehouseCommandTransport(apiClient: apiClient).context() }

    func read(_ choice: WarehouseDefaultSelection, origin: APICommandContext) async throws -> WarehousePhysicalSnapshot {
        guard choice.valid else { throw APICommandError.invalidRequest }
        guard try context() == origin else { throw APICommandError.contextChanged }
        var endpoint = APIEndpoint(path: path, method: .get, queryItems: [
            .init(name:"branchId",value:choice.branchId), .init(name:"warehouseId",value:choice.warehouseId)
        ], requiresOrganization: true)
        endpoint.readContext = origin
        let value: WarehousePhysicalSnapshot = try await apiClient.send(endpoint)
        guard try context() == origin else { throw APICommandError.contextChanged }
        guard value.matches(choice) else { throw AppError.decoding("No se pudo verificar la ubicación de la bodega.") }
        return value
    }
}

struct AdminWarehousePhysicalClient: Sendable {
    static let readPath = "/api/v1/admin/inventory/warehouses/physical-location"
    static let updatePath = readPath + "/update"
    static let previewPath = updatePath + "/preview"
    let apiClient: APIClient
    private var transport: AdminWarehouseCommandTransport { .init(apiClient: apiClient) }
    func context() throws -> APICommandContext { try transport.context() }

    func read(_ choice: WarehouseDefaultSelection, origin: APICommandContext) async throws -> WarehousePhysicalSnapshot {
        try await WarehousePhysicalReader(apiClient: apiClient, access: .administration).read(choice, origin: origin)
    }

    private func fields(_ choice: WarehouseDefaultSelection, _ address: WarehousePhysicalAddress) -> [String:String] {
        ["branchId":choice.branchId,"warehouseId":choice.warehouseId,"aisle":address.aisle,"bin":address.bin]
    }

    func preview(_ choice: WarehouseDefaultSelection, address: WarehousePhysicalAddress, origin: APICommandContext) async throws -> WarehousePhysicalReview {
        guard choice.valid, address.canPropose else { throw APICommandError.invalidRequest }
        let review: WarehousePhysicalReview = try await transport.send(Self.previewPath,body:fields(choice,address),origin:origin)
        guard review.matches(choice,address:address) else { throw AppError.decoding("La revisión no coincide con la ubicación propuesta.") }
        return review
    }

    func confirm(_ review: WarehousePhysicalReview, key: UUID, origin: APICommandContext) async throws -> WarehousePhysicalReceipt {
        let choice = review.current.selection
        guard review.matches(choice,address:review.proposed), let token = review.reviewToken else { throw APICommandError.invalidRequest }
        var body = fields(choice,review.proposed)
        body["reviewToken"] = token
        body["confirmation"] = "SET_PHYSICAL_LOCATION"
        let receipt: WarehousePhysicalReceipt = try await transport.send(Self.updatePath,body:body,key:key,origin:origin)
        guard receipt.branchId == choice.branchId, receipt.warehouseId == choice.warehouseId,
              receipt.previous == review.current.address, receipt.applied == review.proposed,
              receipt.reviewToken == token, receipt.requestId == key else {
            throw AppError.decoding("No se pudo verificar el recibo de la ubicación.")
        }
        return receipt
    }
}
