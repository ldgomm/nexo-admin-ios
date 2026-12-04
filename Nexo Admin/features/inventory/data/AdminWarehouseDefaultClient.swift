import Foundation

enum AdminWarehouseCommandRoute {
    static func isPreview(_ path: String) -> Bool {
        path == AdminWarehouseRegistrationClient.previewPath || path == AdminWarehouseDefaultClient.previewPath ||
            path == AdminWarehousePhysicalClient.previewPath || path == AdminWarehouseHandlingClient.previewPath
    }

    static func contains(_ path: String) -> Bool {
        isPreview(path) || path == AdminWarehouseRegistrationClient.path || path == AdminWarehouseDefaultClient.path ||
            path == AdminWarehousePhysicalClient.updatePath || path == AdminWarehouseHandlingClient.path
    }
}

struct AdminWarehouseCommandTransport: Sendable {
    let apiClient: APIClient

    func context() throws -> APICommandContext {
        guard let provider = apiClient as? APIReadContextProviding else { throw APICommandError.invalidRequest }
        return try provider.currentReadContext()
    }

    func send<Body: Encodable & Sendable, Response: Decodable & Sendable>(
        _ path: String, body: Body, key: UUID? = nil, origin: APICommandContext
    ) async throws -> Response {
        guard try context() == origin else { throw APICommandError.contextChanged }
        var endpoint = APIEndpoint(path:path,method:.post,requiresOrganization:true,idempotencyKey:key?.uuidString.lowercased())
        endpoint.warehouseCommandContext = origin
        let value: Response = try await apiClient.send(endpoint,body:body)
        guard try context() == origin else { throw APICommandError.contextChanged }
        return value
    }
}

struct WarehouseDefaultSelection: Codable, Equatable, Sendable {
    let branchId, warehouseId: String

    static func validReference(_ ref: String) -> Bool {
        !ref.isEmpty && ref.utf16.count <= 128 &&
            !ref.unicodeScalars.contains { CharacterSet.whitespacesAndNewlines.union(.controlCharacters).contains($0) }
    }

    var valid: Bool { Self.validReference(branchId) && Self.validReference(warehouseId) }
}

struct WarehouseDefaultChoice: Codable, Equatable, Sendable {
    let id, code, name: String
    let version: Int64

    var valid: Bool {
        WarehouseDefaultSelection.validReference(id) && WarehouseRegistrationDraft.validCode(code) &&
            !name.isEmpty && name.unicodeScalars.count <= 256 && version > 0
    }
}

struct WarehouseDefaultReview: Codable, Equatable, Sendable {
    let branchId, branchName: String
    let current: WarehouseDefaultChoice?
    let proposed: WarehouseDefaultChoice
    let reviewToken: String?

    private enum CodingKeys: String, CodingKey { case branchId, branchName, current, proposed, reviewToken }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy:CodingKeys.self)
        branchId = try c.decode(String.self,forKey:.branchId)
        branchName = try c.decode(String.self,forKey:.branchName)
        current = try c.decode(WarehouseDefaultChoice?.self,forKey:.current)
        proposed = try c.decode(WarehouseDefaultChoice.self,forKey:.proposed)
        reviewToken = try c.decode(String?.self,forKey:.reviewToken)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(branchId, forKey: .branchId)
        try c.encode(branchName, forKey: .branchName)
        try c.encode(current, forKey: .current)
        try c.encode(proposed, forKey: .proposed)
        try c.encode(reviewToken, forKey: .reviewToken)
    }

    var selection: WarehouseDefaultSelection { .init(branchId: branchId, warehouseId: proposed.id) }

    func matches(_ selection: WarehouseDefaultSelection) -> Bool {
        guard selection.valid, branchId == selection.branchId, !branchName.isEmpty, proposed.valid,
              proposed.id == selection.warehouseId, current?.valid != false else { return false }
        if current?.id == proposed.id { return proposed == current && reviewToken == nil }
        guard proposed.version < Int64.max, current?.code != proposed.code, let token = reviewToken else { return false }
        return token.utf8.count == 64 && token.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
}

struct WarehouseDefaultReceipt: Decodable, Sendable {
    let branchId, warehouseId, reviewToken: String
    let previousWarehouseId: String?
    let warehouseVersion: Int64
    let requestId: UUID

    private enum CodingKeys: String, CodingKey { case branchId, warehouseId, reviewToken, previousWarehouseId, warehouseVersion, requestId }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy:CodingKeys.self)
        branchId = try c.decode(String.self,forKey:.branchId)
        warehouseId = try c.decode(String.self,forKey:.warehouseId)
        reviewToken = try c.decode(String.self,forKey:.reviewToken)
        previousWarehouseId = try c.decode(String?.self,forKey:.previousWarehouseId)
        warehouseVersion = try c.decode(Int64.self,forKey:.warehouseVersion)
        requestId = try c.decode(UUID.self,forKey:.requestId)
    }
}

struct AdminWarehouseDefaultClient: Sendable {
    static let path = "/api/v1/admin/inventory/warehouses/branch-default"
    static let previewPath = path + "/preview"
    let apiClient: APIClient
    private var transport: AdminWarehouseCommandTransport { .init(apiClient:apiClient) }

    func preview(_ selection: WarehouseDefaultSelection, origin: APICommandContext) async throws -> WarehouseDefaultReview {
        guard selection.valid else { throw APICommandError.invalidRequest }
        let review: WarehouseDefaultReview = try await transport.send(Self.previewPath,body:selection,origin:origin)
        guard review.matches(selection) else { throw AppError.decoding("No se pudo verificar la bodega predeterminada.") }
        return review
    }

    private struct Command: Encodable, Sendable {
        let branchId, warehouseId, reviewToken: String
        let confirmation = "SET_BRANCH_DEFAULT"
    }

    func confirm(_ review: WarehouseDefaultReview, selection: WarehouseDefaultSelection, key: UUID,
                 origin: APICommandContext) async throws -> WarehouseDefaultReceipt {
        guard review.matches(selection), let token = review.reviewToken else { throw APICommandError.invalidRequest }
        let command = Command(branchId:selection.branchId,warehouseId:selection.warehouseId,reviewToken:token)
        let receipt: WarehouseDefaultReceipt = try await transport.send(Self.path,body:command,key:key,origin:origin)
        guard receipt.branchId == selection.branchId, receipt.warehouseId == selection.warehouseId, receipt.requestId == key,
              receipt.reviewToken == token, receipt.previousWarehouseId == review.current?.id,
              receipt.warehouseVersion == review.proposed.version + 1 else { throw AppError.decoding("No se pudo verificar el recibo del cambio de bodega.") }
        return receipt
    }
}
