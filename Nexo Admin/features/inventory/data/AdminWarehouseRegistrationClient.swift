import Foundation

struct WarehouseRegistrationDraft: Codable, Equatable, Sendable {
    let branchId, code, name: String

    static func validCode(_ text: String) -> Bool {
        (1...64).contains(text.utf8.count) && text.utf8.allSatisfy {
            (65...90).contains($0) || (48...57).contains($0) || [45,46,95].contains($0)
        }
    }

    var valid: Bool {
        !branchId.isEmpty && branchId.utf16.count <= 128 && !branchId.unicodeScalars.contains { CharacterSet.whitespacesAndNewlines.union(.controlCharacters).contains($0) }
            && Self.validCode(code) && !name.isEmpty && name == name.trimmingCharacters(in:.whitespacesAndNewlines)
            && name.unicodeScalars.count <= 256 && !name.unicodeScalars.contains { $0.value < 32 || (127...159).contains($0.value) }
    }
}

struct WarehouseRegistrationPreview: Decodable, Sendable {
    let branchId, branchName, timezoneId, code, name: String
    let available: Bool
    let reviewToken: String?

    private enum CodingKeys: String, CodingKey { case branchId, branchName, timezoneId, code, name, available, reviewToken }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        branchId = try c.decode(String.self,forKey:.branchId)
        branchName = try c.decode(String.self,forKey:.branchName)
        timezoneId = try c.decode(String.self,forKey:.timezoneId)
        code = try c.decode(String.self,forKey:.code)
        name = try c.decode(String.self,forKey:.name)
        available = try c.decode(Bool.self,forKey:.available)
        reviewToken = try c.decode(String?.self,forKey:.reviewToken)
    }

    func matches(_ draft: WarehouseRegistrationDraft) -> Bool {
        guard draft.valid, draft.branchId == branchId, draft.code == code, draft.name == name,
              !branchName.isEmpty, !timezoneId.isEmpty else { return false }
        guard available else { return reviewToken == nil }
        guard let token = reviewToken else { return false }
        return token.utf8.count == 64 && token.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
}

struct WarehouseRegistrationReceipt: Decodable, Sendable {
    let warehouseId, branchId, code, name, timezoneId, reviewToken: String
    let isDefault: Bool
    let requestId: UUID
}

enum WarehouseRegistrationFailure: Error, Sendable { case conflict, invalid }

struct AdminWarehouseRegistrationClient: Sendable {
    static let path = "/api/v1/admin/inventory/warehouses"
    static let previewPath = path + "/preview"
    let apiClient: APIClient

    static func isRoute(_ value: String) -> Bool { value == path || value == previewPath }

    func context() throws -> APICommandContext {
        guard let provider = apiClient as? APIReadContextProviding else { throw APICommandError.invalidRequest }
        return try provider.currentReadContext()
    }

    private func check(_ origin: APICommandContext) throws {
        guard try context() == origin else { throw APICommandError.contextChanged }
    }

    func preview(_ draft: WarehouseRegistrationDraft, origin: APICommandContext) async throws -> WarehouseRegistrationPreview {
        try check(origin)
        guard draft.valid else { throw APICommandError.invalidRequest }
        var endpoint = APIEndpoint(path:Self.previewPath,method:.post,requiresOrganization:true)
        endpoint.warehouseRegistrationContext = origin
        let preview: WarehouseRegistrationPreview = try await apiClient.send(endpoint,body:draft)
        try check(origin)
        guard preview.matches(draft) else { throw AppError.decoding("No se pudo verificar la revisión de la bodega.") }
        return preview
    }

    private struct Command: Encodable, Sendable {
        let branchId, code, name, reviewToken: String
        let confirmation = "REGISTER_WAREHOUSE"
    }

    func register(_ preview: WarehouseRegistrationPreview, draft: WarehouseRegistrationDraft, key: UUID,
                  origin: APICommandContext) async throws -> WarehouseRegistrationReceipt {
        try check(origin)
        guard preview.matches(draft), preview.available, let token = preview.reviewToken else { throw APICommandError.invalidRequest }
        let command = Command(branchId:draft.branchId,code:draft.code,name:draft.name,reviewToken:token)
        var endpoint = APIEndpoint(path:Self.path,method:.post,requiresOrganization:true,idempotencyKey:key.uuidString.lowercased())
        endpoint.warehouseRegistrationContext = origin
        let receipt: WarehouseRegistrationReceipt = try await apiClient.send(endpoint,body:command)
        try check(origin)
        guard receipt.branchId == draft.branchId, receipt.code == draft.code, receipt.name == draft.name,
              receipt.timezoneId == preview.timezoneId, !receipt.isDefault, receipt.reviewToken == token, receipt.requestId == key,
              receipt.warehouseId.hasPrefix("wh_"), let id = UUID(uuidString:String(receipt.warehouseId.dropFirst(3))),
              receipt.warehouseId == "wh_" + id.uuidString.lowercased() else {
            throw AppError.decoding("No se pudo verificar el recibo del alta.")
        }
        return receipt
    }
}
