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

struct WarehouseRegistrationPreview: Codable, Equatable, Sendable {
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

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(branchId, forKey: .branchId)
        try c.encode(branchName, forKey: .branchName)
        try c.encode(timezoneId, forKey: .timezoneId)
        try c.encode(code, forKey: .code)
        try c.encode(name, forKey: .name)
        try c.encode(available, forKey: .available)
        try c.encode(reviewToken, forKey: .reviewToken)
    }

    var draft: WarehouseRegistrationDraft { .init(branchId: branchId, code: code, name: name) }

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

enum WarehouseCommandFailure: Error, Sendable { case conflict, invalid }

struct AdminWarehouseRegistrationClient: Sendable {
    static let path = "/api/v1/admin/inventory/warehouses"
    static let previewPath = path + "/preview"
    let apiClient: APIClient

    private var transport: AdminWarehouseCommandTransport { .init(apiClient:apiClient) }

    func context() throws -> APICommandContext { try transport.context() }

    func preview(_ draft: WarehouseRegistrationDraft, origin: APICommandContext) async throws -> WarehouseRegistrationPreview {
        guard draft.valid else { throw APICommandError.invalidRequest }
        let preview: WarehouseRegistrationPreview = try await transport.send(Self.previewPath,body:draft,origin:origin)
        guard preview.matches(draft) else { throw AppError.decoding("No se pudo verificar la revisión de la bodega.") }
        return preview
    }

    private struct Command: Encodable, Sendable {
        let branchId, code, name, reviewToken: String
        let confirmation = "REGISTER_WAREHOUSE"
    }

    func register(_ preview: WarehouseRegistrationPreview, draft: WarehouseRegistrationDraft, key: UUID,
                  origin: APICommandContext) async throws -> WarehouseRegistrationReceipt {
        guard preview.matches(draft), preview.available, let token = preview.reviewToken else { throw APICommandError.invalidRequest }
        let command = Command(branchId:draft.branchId,code:draft.code,name:draft.name,reviewToken:token)
        let receipt: WarehouseRegistrationReceipt = try await transport.send(Self.path,body:command,key:key,origin:origin)
        guard receipt.branchId == draft.branchId, receipt.code == draft.code, receipt.name == draft.name,
              receipt.timezoneId == preview.timezoneId, !receipt.isDefault, receipt.reviewToken == token, receipt.requestId == key,
              receipt.warehouseId.hasPrefix("wh_"), let id = UUID(uuidString:String(receipt.warehouseId.dropFirst(3))),
              receipt.warehouseId == "wh_" + id.uuidString.lowercased() else {
            throw AppError.decoding("No se pudo verificar el recibo del alta.")
        }
        return receipt
    }
}
