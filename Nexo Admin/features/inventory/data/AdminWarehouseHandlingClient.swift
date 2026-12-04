import Foundation

enum WarehouseHandlingChange: String, Codable, Sendable {
    case grant = "GRANT", revoke = "REVOKE"
    var title: String { self == .grant ? "Otorgar" : "Retirar" }
}

struct WarehouseHandlingMember: Decodable, Hashable, Identifiable, Sendable {
    let id, membershipId, displayName, scopeType, scopeId: String
    let status, membershipStatus: String
}

struct WarehouseHandlingDraft: Equatable, Codable, Sendable {
    let branchId, warehouseId, membershipId, userRef: String
    let operation: WarehouseOperation
    let change: WarehouseHandlingChange
    var valid: Bool {
        [branchId,warehouseId,membershipId,userRef].allSatisfy(WarehouseDefaultSelection.validReference) && operation != .transportCost
    }
    var fields: [String:String] {
        ["branchId":branchId,"warehouseId":warehouseId,"membershipId":membershipId,"operation":operation.rawValue,"change":change.rawValue]
    }
}

struct WarehouseHandlingReview: Codable, Equatable, Sendable {
    enum Reason: String, Codable, Sendable { case ready = "READY", own = "SELF", inactive = "INACTIVE_MEMBER", granted = "ALREADY_GRANTED", future = "SCHEDULED", absent = "NOT_GRANTED" }
    let branchId, warehouseId, membershipId, userRef, warehouseCode, warehouseName: String
    let operation: WarehouseOperation
    let change: WarehouseHandlingChange
    let active, scheduled: Int64
    let reason: Reason
    let reviewToken: String?
    var draft: WarehouseHandlingDraft { .init(branchId:branchId,warehouseId:warehouseId,membershipId:membershipId,userRef:userRef,operation:operation,change:change) }

    func matches(_ expected: WarehouseHandlingDraft) -> Bool {
        guard draft == expected, expected.valid, WarehouseRegistrationDraft.validCode(warehouseCode),
              !warehouseName.isEmpty, warehouseName.unicodeScalars.count <= 256, active >= 0, scheduled >= 0 else { return false }
        if reason == .ready {
            guard let token=reviewToken, token.range(of:#"\A[a-f0-9]{64}\z"#,options:.regularExpression) != nil else { return false }
            return change == .grant ? active == 0 && scheduled == 0 : active > 0
        }
        guard reviewToken == nil else { return false }
        switch reason {
        case .own: return true
        case .inactive: return change == .grant
        case .granted: return change == .grant && active > 0
        case .future: return change == .grant && active == 0 && scheduled > 0
        case .absent: return change == .revoke && active == 0
        case .ready: return false
        }
    }
    var explanation: String {
        switch reason {
        case .own: return "Otro administrador debe gestionar tus permisos."
        case .inactive: return "La cuenta o la membresía está inactiva."
        case .granted: return "Este permiso ya está vigente para toda la bodega."
        case .future: return "Este permiso tiene una asignación programada."
        case .absent: return "No hay asignaciones vigentes de este permiso para toda la bodega."
        case .ready: return change == .grant ? "El permiso empieza al confirmar y sigue vigente hasta su retiro." :
                "Se cerrarán las asignaciones vigentes de este permiso para toda la bodega."
        }
    }
}

struct WarehouseHandlingReceipt: Codable, Equatable, Sendable {
    let branchId, warehouseId, membershipId, userRef: String
    let operation: WarehouseOperation
    let change: WarehouseHandlingChange
    let affected: Int64
    let reviewToken: String
    let requestId: UUID
    var draft: WarehouseHandlingDraft { .init(branchId:branchId,warehouseId:warehouseId,membershipId:membershipId,userRef:userRef,operation:operation,change:change) }
}

struct AdminWarehouseHandlingClient: Sendable {
    static let path = "/api/v1/admin/inventory/warehouses/handling"
    static let previewPath = path + "/preview"
    static let teamPath = path + "/members"
    let apiClient: APIClient
    private var transport: AdminWarehouseCommandTransport { .init(apiClient:apiClient) }
    func context() throws -> APICommandContext { try transport.context() }

    func members(search: String, origin: APICommandContext) async throws -> [WarehouseHandlingMember] {
        guard try context()==origin else { throw APICommandError.contextChanged }
        let q=search.trimmingCharacters(in:.whitespacesAndNewlines)
        guard q.utf16.count <= 256, q.rangeOfCharacter(from: .controlCharacters) == nil else { throw APICommandError.invalidRequest }
        var request=APIEndpoint(path:Self.teamPath,method:.get,requiresOrganization:true)
        request.queryItems=[.init(name:"limit",value:"50")]
        if !q.isEmpty { request.queryItems.append(.init(name:"q",value:q)) }
        request.readContext=origin
        struct Page: Decodable, Sendable { let users: [WarehouseHandlingMember] }
        let page: Page=try await apiClient.send(request)
        try Task.checkCancellation()
        guard try context()==origin else { throw APICommandError.contextChanged }
        var ids=Set<String>()
        guard page.users.count<=50, page.users.allSatisfy({ member in
            member.scopeType=="ORGANIZATION" && member.scopeId==origin.organizationId &&
                WarehouseDefaultSelection.validReference(member.id) && WarehouseDefaultSelection.validReference(member.membershipId) &&
                !member.displayName.isEmpty && ids.insert(member.membershipId).inserted
        }) else { throw AppError.decoding("No se pudo verificar el equipo de la organización.") }
        return page.users
    }

    func preview(_ draft: WarehouseHandlingDraft, origin: APICommandContext) async throws -> WarehouseHandlingReview {
        guard draft.valid else { throw APICommandError.invalidRequest }
        let value: WarehouseHandlingReview=try await transport.send(Self.previewPath,body:draft.fields,origin:origin)
        guard value.matches(draft) else { throw AppError.decoding("La revisión no coincide con el colaborador o la bodega.") }
        return value
    }
    func confirm(_ value: WarehouseHandlingReview, key: UUID, origin: APICommandContext) async throws -> WarehouseHandlingReceipt {
        guard value.matches(value.draft), value.reason == .ready, let token=value.reviewToken else { throw APICommandError.invalidRequest }
        var fields=value.draft.fields
        fields["reviewToken"]=token
        fields["confirmation"]="CONFIRM_WAREHOUSE_HANDLING"
        let receipt: WarehouseHandlingReceipt=try await transport.send(Self.path,body:fields,key:key,origin:origin)
        guard receipt.draft==value.draft, receipt.reviewToken==token, receipt.requestId==key,
              receipt.affected == (value.change == .grant ? 1 : value.active) else {
            throw AppError.decoding("No se pudo verificar el recibo del permiso.")
        }
        return receipt
    }
}
