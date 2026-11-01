//
//  AdminMembershipCommand.swift
//  Nexo Admin
//
//  Created by José Ruiz on 9/9/26.
//

import Foundation

enum AdminMembershipAction: String, Codable, CaseIterable, Identifiable, Sendable {
    case suspend = "SUSPEND", revoke = "REVOKE"
    var id: String { rawValue }
    var title: String { self == .suspend ? "Suspender membresía" : "Revocar membresía" }
    var permission: String { "credentials.memberships." + rawValue.lowercased() }
    var finalStatus: String { self == .suspend ? "SUSPENDED" : "REVOKED" }
    var explanation: String {
        self == .suspend
        ? "Bloquea el acceso de esta membresía y revoca sus sesiones e invitaciones pendientes. Conserva sus roles. La reactivación aún no está disponible."
        : "Revoca esta membresía, sus sesiones, invitaciones pendientes y asignaciones de roles. Conserva el historial. Esta acción no tiene reversión en esta pantalla."
    }
    func admits(_ status: String) -> Bool {
        self == .suspend ? status == "ACTIVE" : ["ACTIVE", "SUSPENDED", "INVITED"].contains(status)
    }
}

enum AdminMembershipReason: String, Codable, CaseIterable, Identifiable, Sendable {
    case accessReview = "ACCESS_REVIEW", staffDeparture = "STAFF_DEPARTURE"
    case securityIncident = "SECURITY_INCIDENT", temporaryAbsence = "TEMPORARY_ABSENCE"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .accessReview: return "Revisión de accesos"
        case .staffDeparture: return "Salida de personal"
        case .securityIncident: return "Incidente de seguridad"
        case .temporaryAbsence: return "Ausencia temporal"
        }
    }
}

struct AdminMembershipActor: Codable, Equatable, Sendable {
    let organizationId: String
    let userId: String
    let membershipId: String
}

struct AdminMembershipAuthority: Equatable, Sendable {
    let actor: AdminMembershipActor
    let sessionId: String
    let permissions: Set<String>
    var transport: APICommandContext {
        APICommandContext(organizationId: actor.organizationId, userId: actor.userId, sessionId: sessionId)
    }
    func canSend(_ action: AdminMembershipAction) -> Bool {
        AdminAccessReviewPolicy.canRead(permissions)
        && (permissions.contains(action.permission) || permissions.contains("admin.full_access"))
    }
}

struct AdminMembershipCommand: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let actor: AdminMembershipActor
    let membershipId: String
    let userId: String
    let previousStatus: String
    let version: Int
    let action: AdminMembershipAction
    let reason: AdminMembershipReason
    let createdAt: Date

    func validate() throws {
        let ids = [actor.organizationId, actor.userId, actor.membershipId, membershipId, userId]
        guard ids.allSatisfy(Self.safeIdentifier), actor.userId != userId,
              actor.membershipId != membershipId, action.admits(previousStatus),
              version >= 0, version < Int.max,
              UUID(uuidString: id)?.uuidString.lowercased() == id else {
            throw APICommandError.invalidRequest
        }
    }

    static func safeIdentifier(_ value: String) -> Bool {
        func alphanumeric(_ byte: UInt8) -> Bool {
            (48...57).contains(byte) || (65...90).contains(byte) || (97...122).contains(byte)
        }
        guard let first = value.utf8.first, alphanumeric(first), value.utf8.count <= 192 else { return false }
        return value.utf8.allSatisfy { alphanumeric($0) || [45, 46, 58, 95].contains($0) }
    }

    func endpoint(context: APICommandContext) throws -> APIEndpoint {
        try validate()
        guard context.organizationId == actor.organizationId, context.userId == actor.userId else {
            throw APICommandError.contextChanged
        }
        var endpoint = APIEndpoint(
            path: "/api/v1/admin/memberships/\(membershipId)/\(action.rawValue.lowercased())",
            method: .post,
            headers: ["If-Match": "\"\(version)\"", "X-Reason-Code": reason.rawValue],
            requiresAuth: true, requiresOrganization: true, idempotencyKey: id
        )
        endpoint.bodylessCommandContext = context
        return endpoint
    }

    func canRetry(at now: Date) -> Bool {
        now >= createdAt && now.timeIntervalSince(createdAt) < 24 * 60 * 60
    }
}

struct AdminMembershipReceipt: Codable, Equatable, Sendable {
    let schemaVersion: Int
    let commandId: String
    let organizationId: String
    let membershipId: String
    let action: String
    let previousStatus: String
    let status: String
    let version: Int
    let reasonCode: String
    let auditId: String
    let changedAt: String
    let revokedSessions: Int
    let revokedRefreshTokens: Int
    let revokedResetTokens: Int
    let revokedInvitations: Int
    let revokedRoleAssignments: Int

    func validate(command: AdminMembershipCommand) throws {
        try command.validate()
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var date = iso.date(from: changedAt)
        if date == nil { iso.formatOptions = [.withInternetDateTime]; date = iso.date(from: changedAt) }
        // Server returns the internal idempotency-record UUID, not the request's UUID key.
        guard schemaVersion == 1, UUID(uuidString: commandId)?.uuidString.lowercased() == commandId,
              organizationId == command.actor.organizationId, membershipId == command.membershipId,
              action == command.action.rawValue, previousStatus == command.previousStatus,
              status == command.action.finalStatus, version == command.version + 1,
              reasonCode == command.reason.rawValue,
              UUID(uuidString: auditId)?.uuidString.lowercased() == auditId, date != nil,
              [revokedSessions, revokedRefreshTokens, revokedResetTokens, revokedInvitations,
               revokedRoleAssignments].allSatisfy({ $0 >= 0 }),
              command.action != .suspend || revokedRoleAssignments == 0 else {
            throw AdminAccessReviewError.invalidContract
        }
    }
}

protocol AdminMembershipCommandSending: Sendable {
    func executeMembershipCommand(_ command: AdminMembershipCommand,
                                  context: APICommandContext) async throws -> AdminMembershipReceipt
}

protocol AdminMembershipLifecycleRepository: AdminAccessReviewReading, AdminMembershipCommandSending {}

extension AdminAccessRepository {
    func executeMembershipCommand(_ command: AdminMembershipCommand,
                                  context: APICommandContext) async throws -> AdminMembershipReceipt {
        throw AdminAccessReviewError.unavailable
    }
}

enum AdminMembershipCommandPolicy {
    private static func date(_ value: String) -> Date? {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = iso.date(from: value) { return date }
        iso.formatOptions = [.withInternetDateTime]
        return iso.date(from: value)
    }

    private static func notYetRevoked(_ value: String?, now: Date) -> Bool {
        guard let value else { return true }
        guard let date = date(value) else { return true }
        return date > now
    }

    static func canOffer(_ action: AdminMembershipAction, member: AdminAccessReviewMembership,
                         snapshot: AdminAccessReviewSnapshot, authority: AdminMembershipAuthority,
                         now: Date = Date()) -> Bool {
        guard snapshot.organizationId == authority.actor.organizationId,
              authority.canSend(action), member.userId != authority.actor.userId,
              member.id != authority.actor.membershipId, action.admits(member.status),
              member.version >= 0, member.version < Int.max else { return false }
        let protectedPermissions: Set<String> = ["admin.full_access", "credentials.memberships.suspend",
                                                 "credentials.memberships.revoke"]
        for assignment in member.roles where notYetRevoked(assignment.revokedAt, now: now) {
            if action == .revoke && assignment.revokedAt == nil {
                guard let assigned = date(assignment.assignedAt), assigned < now else { return false }
            }
            guard let role = snapshot.roles.first(where: { $0.id == assignment.roleId }) else { return false }
            if role.systemRole || role.code == "ORGANIZATION_OWNER"
                || assignment.code == "ORGANIZATION_OWNER" { return false }
            if role.permissions.contains(where: { notYetRevoked($0.revokedAt, now: now) && protectedPermissions.contains($0.code) }) {
                return false
            }
        }
        return true
    }
}

extension AuthSessionStore {
    var membershipCommandAuthority: AdminMembershipAuthority? {
        guard phase == .authenticated, let user = currentUser, user.status == "ACTIVE",
              let session = currentSession, session.status == "ACTIVE", session.userId == user.id,
              let org = activeOrganization, selectedOrganizationId == org.id,
              let member = activeMembership, member.status == "ACTIVE",
              member.userId == user.id, member.organizationId == org.id else { return nil }
        return AdminMembershipAuthority(actor: AdminMembershipActor(
            organizationId: org.id, userId: user.id, membershipId: member.id
        ), sessionId: session.id, permissions: effectivePermissions)
    }
}

protocol AdminPeriodicReviewRepository: Sendable {
    func periodicReviewWorkspace() async throws -> AdminPeriodicWorkspace
    func executePeriodicReview(_ command: AdminPeriodicCommand, context: APICommandContext) async throws -> AdminPeriodicReceipt
}
extension AdminPeriodicReviewRepository {
    func periodicReviewWorkspace() async throws -> AdminPeriodicWorkspace { throw AdminAccessReviewError.unavailable }
    func executePeriodicReview(_ command: AdminPeriodicCommand, context: APICommandContext) async throws -> AdminPeriodicReceipt { throw AdminAccessReviewError.unavailable }
}
struct AdminPeriodicCommand: Codable, Equatable, Sendable {
    let id: String
    let actor: AdminMembershipActor
    let sessionId: String
    let action: String
    let headers: [String: String]
    static func allowedHeaders(path: String) -> Set<String>? {
        let base = "/api/v1/admin/access-review/workflow/"
        switch path {
        case base + "create": return ["x-review-membership-id", "x-review-reviewer-membership-id", "x-review-due-at"]
        case base + "decide": return ["x-review-campaign-id", "x-review-target-id", "x-review-decision", "if-match"]
        case base + "close", base + "cancel": return ["x-review-campaign-id", "if-match"]
        case base + "export": return ["x-review-campaign-id"]
        default: return nil
        }
    }
    func endpoint(context: APICommandContext) throws -> APIEndpoint {
        let path = "/api/v1/admin/access-review/workflow/" + action.lowercased()
        guard ["CREATE", "DECIDE", "CLOSE", "CANCEL", "EXPORT"].contains(action), UUID(uuidString: id) != nil,
              context.organizationId == actor.organizationId, context.userId == actor.userId, context.sessionId == sessionId,
              Self.allowedHeaders(path: path) == Set(headers.keys.map { $0.lowercased() }),
              headers.values.allSatisfy({ !$0.contains("\n") && !$0.contains("\r") && !$0.isEmpty && $0.count <= 192 }) else { throw APICommandError.invalidRequest }
        var endpoint = APIEndpoint(path: path, method: .post, headers: headers, requiresOrganization: true, idempotencyKey: id)
        endpoint.bodylessCommandContext = context
        return endpoint
    }
}

extension AdminPeriodicReceipt {
    func validate(_ command: AdminPeriodicCommand) throws {
        guard schemaVersion == 1, organizationId == command.actor.organizationId, action == command.action,
              [campaignId, commandId, auditId].allSatisfy({ UUID(uuidString: $0) != nil }), version >= 0,
              ["OPEN", "CLOSED", "CANCELLED"].contains(status),
              command.headers["X-Review-Campaign-Id"].map({ $0 == campaignId }) ?? true,
              command.headers["X-Review-Target-Id"] == targetId else { throw AdminAccessReviewError.invalidContract }
        guard command.headers["X-Review-Decision"] == decision else { throw AdminAccessReviewError.invalidContract }
        if action == "CREATE" {
            guard status == "OPEN", version == 0, command.headers["X-Review-Membership-Id"] == membershipId,
                  command.headers["X-Review-Reviewer-Membership-Id"] == reviewerMembershipId else { throw AdminAccessReviewError.invalidContract }
        } else if action != "EXPORT" {
            guard let expected = command.headers["If-Match"].flatMap({ Int($0.replacingOccurrences(of: "\"", with: "")) }), expected < Int.max,
                  version == expected + 1, status == (action == "CLOSE" ? "CLOSED" : action == "CANCEL" ? "CANCELLED" : "OPEN") else { throw AdminAccessReviewError.invalidContract }
        }
        if action == "EXPORT" { _ = try exportData() }
        else if content != nil || sha256 != nil || contentType != nil { throw AdminAccessReviewError.invalidContract }
    }
}
