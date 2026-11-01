import Foundation

struct AdminScopeTerm: Codable, Equatable, Sendable, Identifiable {
    let type: String
    let reference: String
    var id: String { type }
    var title: String {
        switch type {
        case "LEGAL_ENTITY": return "Entidad legal"
        case "ACTIVITY": return "Actividad"
        case "BRANCH": return "Sucursal"
        case "RESOURCE": return "Recurso"
        case "FIELD": return "Campo"
        default: return type
        }
    }
}

struct AdminScopeLocation: Codable, Equatable, Sendable, Identifiable {
    let id: String
    let label: String
    let legalEntityId: String
    let legalEntityLabel: String
    let activityId: String
    let activityLabel: String
    let branchId: String?
    let branchLabel: String?
    var title: String { branchId == nil ? "Actividad: " + label : "Sucursal: " + label }
    var policy: [AdminScopeTerm] {
        var result = [AdminScopeTerm(type: "LEGAL_ENTITY", reference: legalEntityId),
                      AdminScopeTerm(type: "ACTIVITY", reference: activityId)]
        if let branchId { result.append(AdminScopeTerm(type: "BRANCH", reference: branchId)) }
        return result
    }
    func validate() throws {
        guard UUID(uuidString: legalEntityId) != nil, UUID(uuidString: activityId) != nil,
              !label.isEmpty, !legalEntityLabel.isEmpty, !activityLabel.isEmpty else { throw AdminRoleGrantError.invalidContract }
        if let branchId {
            guard UUID(uuidString: branchId) != nil, branchLabel?.isEmpty == false,
                  id == "BRANCH:" + branchId else { throw AdminRoleGrantError.invalidContract }
        } else {
            guard branchLabel == nil, id == "ACTIVITY:" + activityId else { throw AdminRoleGrantError.invalidContract }
        }
    }
}

struct AdminScopeGrant: Codable, Equatable, Sendable, Identifiable {
    let id: String
    let roleId: String
    let assignedAt: String
    let validUntil: String
    let revokedAt: String?
    let scopePolicy: [AdminScopeTerm]
    let scopeRows: Int
    func validate() throws {
        try AdminScopePolicy.validate(scopePolicy)
        guard UUID(uuidString: id) != nil, AdminRoleGrantPolicy.identifier(roleId, limit: 128),
              let start = AdminRoleGrantPolicy.timestamp(assignedAt), let end = AdminRoleGrantPolicy.timestamp(validUntil),
              end > start, scopeRows > 0, scopeRows <= 500, scopeRows % scopePolicy.count == 0,
              revokedAt == nil || AdminRoleGrantPolicy.timestamp(revokedAt!) != nil else { throw AdminRoleGrantError.invalidContract }
    }
}

struct AdminScopeSnapshot: Codable, Equatable, Sendable {
    let schemaVersion: Int
    let mode: String
    let organizationId: String
    let membershipId: String
    let userId: String
    let membershipVersion: Int
    let generatedAt: String
    let canAssign: Bool
    let canRevoke: Bool
    let grants: [AdminScopeGrant]
    let locations: [AdminScopeLocation]
    func validate(authority: AdminMembershipAuthority, membershipId expected: String) throws {
        guard schemaVersion == 1, mode == "READ_ONLY", organizationId == authority.actor.organizationId,
              membershipId == expected, AdminRoleGrantPolicy.identifier(userId), membershipVersion >= 0, membershipVersion < Int.max,
              AdminRoleGrantPolicy.timestamp(generatedAt) != nil, grants.count <= 1000, locations.count <= 1000,
              Set(grants.map(\.id)).count == grants.count, Set(locations.map(\.id)).count == locations.count,
              Set(grants.filter { $0.revokedAt == nil }.map(\.roleId)).count == grants.filter({ $0.revokedAt == nil }).count else {
            throw AdminRoleGrantError.invalidContract
        }
        for grant in grants { try grant.validate() }
        for location in locations { try location.validate() }
    }
}

struct AdminScopeCommand: Codable, Equatable, Sendable, Identifiable {
    let base: AdminRoleGrantCommand
    let policy: [AdminScopeTerm]
    let validUntil: String?
    let location: AdminScopeLocation?
    let grant: AdminScopeGrant?
    var id: String { base.id }
    var actor: AdminMembershipActor { base.actor }
    var membershipId: String { base.membershipId }
    var userId: String { base.userId }
    var version: Int { base.version }
    var role: AdminRoleGrantRole { base.role }
    var permissions: [AdminRoleGrantPermission] { base.permissions }
    var action: AdminRoleGrantAction { base.action }
    var reason: AdminRoleGrantReason { base.reason }
    func canRetry(at now: Date) -> Bool { base.canRetry(at: now) }
    func validate() throws {
        try base.validate()
        guard role.permissionCodes.count <= 100 else { throw AdminRoleGrantError.invalidRequest }
        if action == .assign {
            try AdminScopePolicy.validate(policy)
            guard let location, grant == nil, let validUntil, let end = AdminRoleGrantPolicy.timestamp(validUntil),
                  end > base.createdAt, end <= base.createdAt.addingTimeInterval(90 * 86400),
                  !role.permissionCodes.isEmpty, !role.permissionCodes.contains(where: AdminScopePolicy.alias) else {
                throw AdminRoleGrantError.invalidRequest
            }
            try location.validate()
            guard policy.filter({ !["RESOURCE", "FIELD"].contains($0.type) }) == location.policy else { throw AdminRoleGrantError.invalidRequest }
            if let field = policy.first(where: { $0.type == "FIELD" }) {
                guard AdminScopePolicy.supportsInventoryFields(role), AdminScopePolicy.inventoryFields.contains(field.reference) else {
                    throw AdminRoleGrantError.invalidRequest
                }
            }
        } else {
            guard policy.isEmpty, validUntil == nil, location == nil, let grant,
                  grant.roleId == role.roleId, grant.revokedAt == nil else { throw AdminRoleGrantError.invalidRequest }
            try grant.validate()
        }
    }
}

struct AdminScopeReceipt: Codable, Equatable, Sendable {
    let schemaVersion: Int
    let commandId: String
    let organizationId: String
    let membershipId: String
    let roleId: String
    let action: String
    let scope: String
    let version: Int
    let roleDefinitionHash: String
    let reasonCode: String
    let auditId: String
    let validUntil: String
    let changedAt: String
    let revokedSessions: Int
    let revokedRefreshTokens: Int
    let scopeGrantId: String
    let scopePolicy: [AdminScopeTerm]
    let scopeRows: Int
    let roleCommandId: String
    let roleAuditId: String
    func validate(command: AdminScopeCommand) throws {
        try command.validate(); try AdminScopePolicy.validate(scopePolicy)
        guard schemaVersion == 1, scope == "RESTRICTED",
              [commandId, auditId, scopeGrantId, roleCommandId, roleAuditId].allSatisfy({ UUID(uuidString: $0) != nil }),
              organizationId == command.actor.organizationId, membershipId == command.membershipId,
              roleId == command.role.roleId, action == command.action.rawValue, version == command.version + 1,
              roleDefinitionHash == command.role.roleDefinitionHash, reasonCode == command.reason.rawValue,
              let changed = AdminRoleGrantPolicy.timestamp(changedAt), let end = AdminRoleGrantPolicy.timestamp(validUntil),
              revokedSessions >= 0, revokedRefreshTokens >= 0 else { throw AdminRoleGrantError.invalidContract }
        if command.action == .assign {
            guard let requested = command.validUntil.flatMap(AdminRoleGrantPolicy.timestamp),
                  end > changed, end <= requested, revokedSessions == 0, revokedRefreshTokens == 0,
                  scopeRows == command.permissions.count * command.policy.count,
                  AdminScopePolicy.same(scopePolicy, command.policy) else { throw AdminRoleGrantError.invalidContract }
        } else {
            guard let grant = command.grant, UUID(uuidString: scopeGrantId) == UUID(uuidString: grant.id),
                  end == AdminRoleGrantPolicy.timestamp(grant.validUntil), scopeRows == grant.scopeRows,
                  AdminScopePolicy.same(scopePolicy, grant.scopePolicy) else { throw AdminRoleGrantError.invalidContract }
        }
    }
}

@MainActor
protocol AdminScopedRoleGrantRepository: AdminRoleGrantRepository {
    func scopedSnapshot(membershipId: String, authority: AdminMembershipAuthority) async throws -> AdminScopeSnapshot
    func executeScoped(_ command: AdminScopeCommand, authority: AdminMembershipAuthority) async throws -> AdminScopeReceipt
}

enum AdminScopePolicy {
    static let inventoryFields = ["stock.identity", "stock.quantity", "stock.cost"]
    static func fieldTitle(_ value: String) -> String {
        switch value {
        case "stock.identity": return "Identificación del artículo"
        case "stock.quantity": return "Cantidades y disponibilidad"
        case "stock.cost": return "Costes"
        default: return value
        }
    }
    static func supportsInventoryFields(_ role: AdminRoleGrantRole) -> Bool {
        !role.permissionCodes.isEmpty && Set(role.permissionCodes).isSubset(of: ["inventory.view", "business.inventory.view"])
    }
    static func alias(_ code: String) -> Bool { code == "*" || code.hasSuffix(".*") || code.hasSuffix(".full_access") }
    static func permits(_ authority: AdminMembershipAuthority, _ action: AdminRoleGrantAction) -> Bool {
        AdminRoleGrantPolicy.permits(authority, action) && authority.permissions.contains("credentials.scopes." + action.rawValue.lowercased())
    }
    static func canRead(_ authority: AdminMembershipAuthority) -> Bool {
        AdminRoleGrantAction.allCases.contains { permits(authority, $0) }
    }
    static func validate(_ terms: [AdminScopeTerm]) throws {
        let types = Set(terms.map(\.type))
        guard (1...5).contains(terms.count), types.count == terms.count,
              types.isSubset(of: ["LEGAL_ENTITY", "ACTIVITY", "BRANCH", "RESOURCE", "FIELD"]),
              !types.isDisjoint(with: ["ACTIVITY", "BRANCH"]), !types.contains("FIELD") || types.contains("RESOURCE") else {
            throw AdminRoleGrantError.invalidContract
        }
        for term in terms {
            let pattern = term.type == "FIELD" ? "^[A-Za-z_][A-Za-z0-9_]*(\\.[A-Za-z_][A-Za-z0-9_]*)*$" : "^[A-Za-z0-9][A-Za-z0-9_.:/-]{0,255}$"
            guard term.reference.utf8.count <= 256, !term.reference.contains("\n"), !term.reference.contains("\r"),
                  term.reference.range(of: pattern, options: .regularExpression) != nil else { throw AdminRoleGrantError.invalidContract }
            if ["LEGAL_ENTITY", "ACTIVITY", "BRANCH"].contains(term.type), UUID(uuidString: term.reference) == nil {
                throw AdminRoleGrantError.invalidContract
            }
        }
    }
    static func same(_ lhs: [AdminScopeTerm], _ rhs: [AdminScopeTerm]) -> Bool {
        guard (try? validate(lhs)) != nil, (try? validate(rhs)) != nil else { return false }
        func values(_ terms: [AdminScopeTerm]) -> [String: String] {
            Dictionary(uniqueKeysWithValues: terms.map { ($0.type, ["LEGAL_ENTITY", "ACTIVITY", "BRANCH"].contains($0.type) ? $0.reference.lowercased() : $0.reference) })
        }
        return values(lhs) == values(rhs)
    }
    static func missingHistoricalDimensions(_ policy: [AdminScopeTerm], role: AdminRoleGrantRole,
                                             userId: String, snapshot: AdminAccessReviewSnapshot) -> Bool {
        let types = Set(policy.map(\.type))
        return snapshot.assignments.contains { row in
            row.userId == userId && row.effect == "ALLOW" && !types.contains(row.scopeType) && role.permissionCodes.contains { code in
                row.permissionCode == code || row.permissionCode == "*" ||
                    (row.permissionCode.hasSuffix(".*") && code.hasPrefix(String(row.permissionCode.dropLast())))
            }
        }
    }
}
