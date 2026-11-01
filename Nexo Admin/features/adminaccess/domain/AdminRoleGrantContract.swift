import Foundation

enum AdminRoleGrantAction: String, Codable, CaseIterable, Identifiable, Sendable {
    case assign = "ASSIGN", revoke = "REVOKE"
    var id: String { rawValue }
    var permission: String { "credentials.roles." + rawValue.lowercased() }
    var title: String { self == .assign ? "Asignar rol" : "Revocar rol" }
    var explanation: String {
        self == .assign
            ? "El rol tendrá alcance en toda la organización. Su vigencia quedará limitada por la membresía, el rol y la autoridad de quien lo asigna."
            : "Se retirará esta asignación y se cerrarán las sesiones de esta membresía. Los demás roles conservarán su estado."
    }
}

enum AdminRoleGrantReason: String, Codable, CaseIterable, Identifiable, Sendable {
    case accessReview = "ACCESS_REVIEW", staffChange = "STAFF_CHANGE", securityIncident = "SECURITY_INCIDENT"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .accessReview: return "Revisión de accesos"
        case .staffChange: return "Cambio de responsabilidades"
        case .securityIncident: return "Incidente de seguridad"
        }
    }
}

enum AdminRoleGrantError: Error, Equatable, LocalizedError, Sendable {
    case invalidContract, contextChanged, unconfirmed, forbidden, sessionEnded, notFound, conflict, segregation, invalidRequest
    var errorDescription: String? {
        switch self {
        case .invalidContract: return "La respuesta no pudo validarse. El resultado de la operación sigue sin confirmar."
        case .contextChanged: return "La sesión o la organización cambió. Vuelve a consultar el acceso."
        case .unconfirmed: return "El resultado no está confirmado. Puedes consultar el estado o reintentar la misma operación."
        case .forbidden: return "La operación no está autorizada por tus permisos, el alcance o la protección de este acceso."
        case .sessionEnded: return "La sesión dejó de ser válida. Inicia sesión para consultar el seguimiento."
        case .notFound: return "La membresía o el rol ya no está disponible en esta organización."
        case .conflict: return "El acceso o la definición del rol cambió. Consulta el estado y revisa el seguimiento antes de preparar otra operación."
        case .segregation: return "El rol genera un conflicto de separación de funciones. Revisa los permisos incompatibles antes de continuar."
        case .invalidRequest: return "No se pudo admitir esta operación. Actualiza la consulta y revisa el seguimiento."
        }
    }
}

struct AdminRoleGrantCatalog: Codable, Equatable, Sendable {
    let schemaVersion: Int
    let scope: String
    let roles: [AdminRoleGrantRole]
    func validate() throws {
        guard schemaVersion == 1, scope == "ORGANIZATION", Set(roles.map(\.roleId)).count == roles.count else {
            throw AdminRoleGrantError.invalidContract
        }
        for role in roles { try role.validate() }
    }
}

struct AdminRoleGrantRole: Codable, Equatable, Identifiable, Sendable {
    let roleId: String
    let code: String
    let label: String
    let version: Int
    let status: String
    let roleDefinitionHash: String
    let permissionCodes: [String]
    var id: String { roleId }
    func validate() throws {
        guard AdminRoleGrantPolicy.identifier(roleId, limit: 128), !code.isEmpty, !label.isEmpty,
              version >= 0, !status.isEmpty, AdminRoleGrantPolicy.hash(roleDefinitionHash),
              Set(permissionCodes).count == permissionCodes.count,
              permissionCodes.allSatisfy({ AdminRoleGrantPolicy.identifier($0) && !AdminRoleGrantPolicy.protectedPermission($0) }),
              code != "ORGANIZATION_OWNER" else { throw AdminRoleGrantError.invalidContract }
    }
}

struct AdminRoleGrantPermission: Codable, Equatable, Identifiable, Sendable {
    let code: String
    let label: String
    var id: String { code }
}

struct AdminRoleGrantCommand: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let actor: AdminMembershipActor
    let membershipId: String
    let userId: String
    let version: Int
    let role: AdminRoleGrantRole
    let permissions: [AdminRoleGrantPermission]
    let action: AdminRoleGrantAction
    let reason: AdminRoleGrantReason
    let createdAt: Date

    func validate() throws {
        try role.validate()
        guard UUID(uuidString: id)?.uuidString.lowercased() == id.lowercased(),
              [actor.organizationId, actor.userId, actor.membershipId, membershipId, userId].allSatisfy({ AdminRoleGrantPolicy.identifier($0) }),
              actor.userId != userId, actor.membershipId != membershipId, version >= 0, version < Int.max,
              Set(permissions.map(\.code)) == Set(role.permissionCodes), permissions.count == role.permissionCodes.count,
              permissions.allSatisfy({ !$0.label.isEmpty }), createdAt.timeIntervalSince1970.isFinite else {
            throw AdminRoleGrantError.invalidRequest
        }
    }
    func canRetry(at now: Date) -> Bool {
        let age = now.timeIntervalSince(createdAt)
        return age >= 0 && age < 23 * 3600
    }
}

struct AdminRoleGrantReceipt: Codable, Equatable, Sendable {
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
    let validUntil: String?
    let changedAt: String
    let revokedSessions: Int
    let revokedRefreshTokens: Int
    func validate(command: AdminRoleGrantCommand) throws {
        try command.validate()
        guard schemaVersion == 1, UUID(uuidString: commandId) != nil, UUID(uuidString: auditId) != nil,
              organizationId == command.actor.organizationId, membershipId == command.membershipId,
              roleId == command.role.roleId, action == command.action.rawValue, scope == "ORGANIZATION",
              version == command.version + 1, roleDefinitionHash == command.role.roleDefinitionHash,
              reasonCode == command.reason.rawValue, let changed = AdminRoleGrantPolicy.timestamp(changedAt),
              revokedSessions >= 0, revokedRefreshTokens >= 0 else { throw AdminRoleGrantError.invalidContract }
        if command.action == .assign {
            guard revokedSessions == 0, revokedRefreshTokens == 0 else { throw AdminRoleGrantError.invalidContract }
            if let validUntil {
                guard let end = AdminRoleGrantPolicy.timestamp(validUntil), end > changed else {
                    throw AdminRoleGrantError.invalidContract
                }
            }
        } else if validUntil != nil { throw AdminRoleGrantError.invalidContract }
    }
}

@MainActor
protocol AdminRoleGrantRepository: AnyObject {
    func catalog(authority: AdminMembershipAuthority) async throws -> AdminRoleGrantCatalog
    func execute(_ command: AdminRoleGrantCommand, authority: AdminMembershipAuthority) async throws -> AdminRoleGrantReceipt
}

enum AdminRoleGrantPolicy {
    static func identifier(_ value: String, limit: Int = 192) -> Bool {
        value.utf8.count <= limit && AdminMembershipCommand.safeIdentifier(value)
    }
    static func hash(_ value: String) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
    static func protectedPermission(_ code: String) -> Bool { code == "admin.full_access" || code.hasPrefix("credentials.") }
    static func permits(_ authority: AdminMembershipAuthority, _ action: AdminRoleGrantAction) -> Bool {
        authority.permissions.contains("credentials.access_review.view") && authority.permissions.contains(action.permission)
    }
    static func canRead(_ authority: AdminMembershipAuthority) -> Bool {
        AdminRoleGrantAction.allCases.contains { permits(authority, $0) }
    }
    static func timestamp(_ value: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let result = formatter.date(from: value) { return result }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: value)
    }
    static func date(_ value: String) -> Date? {
        guard value.count == 10 else { return nil }
        return timestamp(value + "T00:00:00Z")
    }
    static func notEnded(_ value: String?, at now: Date) -> Bool {
        guard let value else { return true }
        guard let date = timestamp(value) else { return false }
        return date > now
    }
    static func validDates(from: String, to: String?, at now: Date) -> Bool {
        guard let start = date(from), start <= now else { return false }
        guard let to else { return true }
        guard let end = date(to) else { return false }
        return end > now
    }

    static func unavailable(_ action: AdminRoleGrantAction, role: AdminRoleGrantRole,
                            member: AdminAccessReviewMembership, snapshot: AdminAccessReviewSnapshot,
                            authority: AdminMembershipAuthority, at now: Date, restricted: Bool = false) -> String? {
        guard permits(authority, action), snapshot.organizationId == authority.actor.organizationId else {
            return "No tienes autorización para esta operación."
        }
        guard member.userId != authority.actor.userId, member.id != authority.actor.membershipId else {
            return "No puedes modificar tus propios roles."
        }
        guard member.userStatus == "ACTIVE", member.status == "ACTIVE", member.version >= 0, member.version < Int.max,
              validDates(from: member.validFrom, to: member.validTo, at: now) else { return "La membresía no está activa o vigente." }
        guard let definition = snapshot.roles.first(where: { $0.id == role.roleId }),
              !definition.systemRole, definition.code != "ORGANIZATION_OWNER",
              definition.code == role.code, definition.label == role.label, definition.status == role.status,
              !definition.permissions.contains(where: { protectedPermission($0.code) && notEnded($0.revokedAt, at: now) }) else {
            return "La definición del rol requiere una nueva consulta."
        }
        for assignment in member.roles where notEnded(assignment.revokedAt, at: now) {
            guard let assigned = snapshot.roles.first(where: { $0.id == assignment.roleId }) else { return "Actualiza los roles de esta membresía." }
            if assigned.systemRole || assigned.code == "ORGANIZATION_OWNER" || assigned.permissions.contains(where: {
                $0.code == "admin.full_access" && notEnded($0.revokedAt, at: now)
            }) { return "Este acceso está protegido y requiere una revisión específica." }
        }
        let liveAssignments = member.roles.filter { $0.roleId == role.roleId && notEnded($0.revokedAt, at: now) }
        if action == .revoke {
            guard liveAssignments.count == 1, let start = timestamp(liveAssignments[0].assignedAt), start <= now else {
                return "No hay una asignación vigente que pueda revocarse."
            }
            return nil
        }
        guard liveAssignments.isEmpty else { return "El rol ya tiene una asignación vigente o programada." }
        guard role.status == "ACTIVE", validDates(from: definition.validFrom, to: definition.validTo, at: now),
              !role.permissionCodes.isEmpty, Set(role.permissionCodes).isSubset(of: authority.permissions) else {
            return "El rol debe estar vigente y todos sus permisos deben estar dentro de tu autoridad."
        }
        let currentPermissions = definition.permissions.filter {
            $0.status == "ACTIVE" && (timestamp($0.grantedAt).map { $0 <= now } ?? false) && notEnded($0.revokedAt, at: now)
        }
        guard Set(currentPermissions.map(\.code)) == Set(role.permissionCodes), !definition.permissions.contains(where: {
            (timestamp($0.grantedAt).map { $0 > now } ?? true) && notEnded($0.revokedAt, at: now)
        }) else { return "Los permisos del rol cambiaron o tienen cambios programados. Actualiza la consulta." }
        for scope in snapshot.assignments where !restricted && scope.userId == member.userId && notEnded(scope.revokedAt, at: now) && notEnded(scope.endsAt, at: now) {
            if scope.permissionCode == "*" || role.permissionCodes.contains(where: {
                $0 == scope.permissionCode || (scope.permissionCode.hasSuffix(".*") && $0.hasPrefix(String(scope.permissionCode.dropLast())))
            }) { return "Este acceso tiene restricciones de alcance que deben revisarse antes de asignar un rol para toda la organización." }
        }
        return nil
    }
}
