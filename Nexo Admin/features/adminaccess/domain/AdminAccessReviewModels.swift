//
//  AdminAccessReviewModels.swift
//  Nexo Admin
//
//  Created by José Ruiz on 8/9/26.
//

import Foundation

protocol AdminAccessReviewReading: Sendable {
    func accessReviewSnapshot() async throws -> AdminAccessReviewSnapshot
}

enum AdminAccessReviewPolicy {
    static func canRead(_ permissions: Set<String>) -> Bool {
        permissions.contains("credentials.access_review.view") || permissions.contains("admin.full_access")
    }
}

enum AdminAccessReviewError: LocalizedError {
    case unavailable
    case invalidContract
    case organizationMismatch

    var errorDescription: String? {
        switch self {
        case .unavailable: return "La consulta de accesos no está disponible."
        case .invalidContract: return "No se pudo validar la respuesta de accesos. Actualiza para volver a consultar."
        case .organizationMismatch: return "La respuesta no corresponde a la organización activa."
        }
    }
}

struct AdminAccessReviewSnapshot: Decodable, Equatable, Sendable {
    let schemaVersion: Int
    let organizationId: String
    let generatedAt: String
    let mode: String
    let availableActions: [String]
    let memberships: [AdminAccessReviewMembership]
    let roles: [AdminAccessReviewRole]
    let permissions: [AdminAccessReviewPermission]
    let sessions: [AdminAccessReviewSession]
    let assignments: [AdminAccessReviewAssignment]
    let segregationRules: [AdminAccessReviewSegregationRule]
    let reviews: [AdminAccessReviewCampaign]

    func validate(organizationId expected: String) throws {
        guard !expected.isEmpty, organizationId == expected else {
            throw AdminAccessReviewError.organizationMismatch
        }
        guard schemaVersion == 1, mode == "READ_ONLY", availableActions.isEmpty,
              !generatedAt.isEmpty,
              Set(memberships.map(\.id)).count == memberships.count,
              Set(roles.map(\.id)).count == roles.count,
              Set(permissions.map(\.code)).count == permissions.count,
              memberships.allSatisfy({ !$0.id.isEmpty && !$0.userId.isEmpty }),
              roles.allSatisfy({ !$0.id.isEmpty && !$0.code.isEmpty }) else {
            throw AdminAccessReviewError.invalidContract
        }
    }
}

struct AdminAccessReviewMembership: Decodable, Equatable, Identifiable, Sendable {
    let id: String
    let userId: String
    let userStatus: String
    let status: String
    let validFrom: String
    let validTo: String?
    let version: Int
    let roles: [AdminAccessReviewRoleAssignment]
}

struct AdminAccessReviewRoleAssignment: Decodable, Equatable, Identifiable, Sendable {
    var id: String { roleId + "|" + assignedAt }
    let roleId: String
    let code: String
    let label: String
    let assignedAt: String
    let revokedAt: String?
}

struct AdminAccessReviewRole: Decodable, Equatable, Identifiable, Sendable {
    let id: String
    let code: String
    let label: String
    let status: String
    let systemRole: Bool
    let validFrom: String
    let validTo: String?
    let permissions: [AdminAccessReviewRolePermission]
}

struct AdminAccessReviewRolePermission: Decodable, Equatable, Identifiable, Sendable {
    var id: String { code + "|" + grantedAt }
    let code: String
    let label: String
    let status: String
    let grantedAt: String
    let revokedAt: String?
}

struct AdminAccessReviewPermission: Decodable, Equatable, Identifiable, Sendable {
    var id: String { code }
    let code: String
    let label: String
    let status: String
}

struct AdminAccessReviewSession: Decodable, Equatable, Identifiable, Sendable {
    let id: String
    let userId: String
    let membershipId: String
    let status: String
    let createdAt: String
    let lastSeenAt: String
    let expiresAt: String
    let usable: Bool
}

struct AdminAccessReviewAssignment: Decodable, Equatable, Identifiable, Sendable {
    let id: String
    let userId: String
    let permissionCode: String
    let scopeType: String
    let scopeReference: String
    let effect: String
    let startsAt: String
    let endsAt: String?
    let revokedAt: String?
}

struct AdminAccessReviewSegregationRule: Decodable, Equatable, Identifiable, Sendable {
    let id: String
    let code: String
    let leftPermission: String
    let rightPermission: String
    let scopeType: String
    let severity: String
    let status: String
}

struct AdminAccessReviewCampaign: Decodable, Equatable, Identifiable, Sendable {
    let id: String
    let code: String
    let status: String
    let dueAt: String
    let reviewerId: String
    let decisionCount: Int
}

extension AdminAccessRepository {
    func accessReviewSnapshot() async throws -> AdminAccessReviewSnapshot {
        throw AdminAccessReviewError.unavailable
    }
}

// V313_WIRE_BEGIN
import Foundation
import CryptoKit
enum AdminPeriodicContractError: Error { case invalidContract }
struct AdminPeriodicWorkspace: Decodable, Equatable, Sendable {
    let schemaVersion: Int
    let organizationId: String
    let actorMembershipId: String
    let availableActions: [String]
    let memberships: [AdminPeriodicMember]
    let campaigns: [AdminPeriodicCampaign]
    func validate(organization: String, actorMembership: String) throws {
        guard schemaVersion == 1, organizationId == organization,
              actorMembershipId == actorMembership, memberships.count <= 1000, campaigns.count <= 250,
              Set(availableActions).isSubset(of: ["CREATE", "DECIDE", "CLOSE", "CANCEL", "EXPORT"]),
              Set(memberships.map(\.id)).count == memberships.count,
              Set(campaigns.map(\.campaignId)).count == campaigns.count else { throw AdminPeriodicContractError.invalidContract }
        for campaign in campaigns { try campaign.validate(organizationId) }
    }
}
struct AdminPeriodicMember: Decodable, Equatable, Identifiable, Sendable {
    let id: String
    let userId: String
    let reviewerCandidate: Bool
}
struct AdminPeriodicCampaign: Decodable, Equatable, Identifiable, Sendable {
    var id: String { campaignId }
    let schemaVersion: Int
    let organizationId: String
    let campaignId: String
    let status: String
    let createdAt: String
    let dueAt: String
    let createdBy: String
    let membershipId: String
    let reviewerMembershipId: String
    let version: Int
    let targets: [AdminPeriodicTarget]
    func validate(_ organization: String) throws {
        guard schemaVersion == 1, organizationId == organization, UUID(uuidString: campaignId) != nil,
              ["OPEN", "CLOSED", "CANCELLED"].contains(status), version >= 0, version < Int.max,
              !targets.isEmpty, targets.count <= 100, Set(targets.map(\.id)).count == targets.count,
              status != "CLOSED" || targets.allSatisfy({ $0.decision != nil }) else { throw AdminPeriodicContractError.invalidContract }
        for target in targets {
            guard UUID(uuidString: target.id) != nil, target.decision == nil || ["RETAIN", "REVOKE"].contains(target.decision!),
                  !target.assignment.roleId.isEmpty, target.assignment.roleHash.count == 64,
                  target.decision == nil || target.auditId.flatMap(UUID.init(uuidString:)) != nil else { throw AdminPeriodicContractError.invalidContract }
        }
    }
}
struct AdminPeriodicTarget: Decodable, Equatable, Identifiable, Sendable {
    let id: String
    let assignment: AdminPeriodicAssignment
    let decision: String?
    let auditId: String?
}
struct AdminPeriodicAssignment: Decodable, Equatable, Sendable {
    let roleId: String
    let roleCode: String
    let roleHash: String
    let assignedAt: String
    let revokedAt: String?
    let roleStatus: String
    let roleValidFrom: String
    let roleValidTo: String?
    let permissions: [AdminPeriodicPermission]
    let policy: [AdminPeriodicScope]
    let validUntil: String?
}
struct AdminPeriodicPermission: Decodable, Equatable, Sendable {
    let code: String
    let status: String
    let grantedAt: String
    let revokedAt: String?
}
struct AdminPeriodicScope: Decodable, Equatable, Sendable {
    let type: String
    let reference: String
}
struct AdminPeriodicReceipt: Decodable, Equatable, Sendable {
    let schemaVersion: Int
    let organizationId: String
    let campaignId: String
    let targetId: String?
    let action: String
    let version: Int
    let commandId: String
    let auditId: String
    let status: String
    let membershipId: String
    let reviewerMembershipId: String
    let decision: String?
    let contentType: String?
    let content: String?
    let sha256: String?
    func exportData() throws -> Data {
        guard action == "EXPORT", status == "CLOSED", contentType == "application/json", let content, let sha256,
              let data = content.data(using: .utf8), data.count <= 1_000_000,
              SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == sha256 else { throw AdminPeriodicContractError.invalidContract }
        let document = try JSONDecoder().decode(AdminPeriodicCampaign.self, from: data)
        try document.validate(organizationId)
        guard document.campaignId == campaignId, document.status == "CLOSED", document.version == version else { throw AdminPeriodicContractError.invalidContract }
        return data
    }
}
// V313_WIRE_END
