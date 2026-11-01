//
//  AdminMembershipCommandTests.swift
//  Nexo Admin
//
//  Created by José Ruiz on 9/9/26.
//

import Foundation
import XCTest
@testable import Nexo_Admin

final class AdminMembershipCommandTests: XCTestCase {
    func testReadBusinessWildcardAndWriteAloneCannotManage() {
        let cases: [Set<String>] = [["credentials.access_review.view"], ["business.full_access"], ["*"],
                                   ["credentials.memberships.suspend"], ["ORGANIZATION_OWNER"]]
        for permissions in cases {
            XCTAssertFalse(membershipAuthority(permissions: permissions).canSend(.suspend))
        }
    }

    func testSpecificPermissionsDoNotSubstituteEachOther() {
        let suspend = membershipAuthority()
        XCTAssertTrue(suspend.canSend(.suspend)); XCTAssertFalse(suspend.canSend(.revoke))
        let revoke = membershipAuthority(permissions: ["credentials.access_review.view", "credentials.memberships.revoke"])
        XCTAssertTrue(revoke.canSend(.revoke)); XCTAssertFalse(revoke.canSend(.suspend))
        XCTAssertTrue(membershipAuthority(permissions: ["admin.full_access"]).canSend(.revoke))
    }

    func testTransitionMatrixIsTerminalForRevokedMembership() {
        XCTAssertTrue(AdminMembershipAction.suspend.admits("ACTIVE"))
        for state in ["SUSPENDED", "INVITED", "REVOKED", "UNKNOWN"] {
            XCTAssertFalse(AdminMembershipAction.suspend.admits(state))
        }
        for state in ["ACTIVE", "SUSPENDED", "INVITED"] { XCTAssertTrue(AdminMembershipAction.revoke.admits(state)) }
        XCTAssertFalse(AdminMembershipAction.revoke.admits("REVOKED"))
    }

    func testSelfUserIsProtectedEvenWithDifferentMembership() throws {
        let snapshot = try membershipSnapshot(userId: "actor")
        XCTAssertFalse(AdminMembershipCommandPolicy.canOffer(.suspend, member: snapshot.memberships[0],
                                                             snapshot: snapshot, authority: membershipAuthority()))
    }

    func testSystemOwnerManagementAndUnresolvedRolesAreProtected() throws {
        for role in ["system", "owner", "manager", "unknown"] {
            let snapshot = try membershipSnapshot(role: role)
            XCTAssertFalse(AdminMembershipCommandPolicy.canOffer(.suspend, member: snapshot.memberships[0],
                                                                 snapshot: snapshot, authority: membershipAuthority()))
        }
    }

    func testForeignOrganizationIsNotOffered() throws {
        let snapshot = try membershipSnapshot(organization: "foreign")
        XCTAssertFalse(AdminMembershipCommandPolicy.canOffer(.suspend, member: snapshot.memberships[0],
                                                             snapshot: snapshot, authority: membershipAuthority()))
    }

    func testBodylessEndpointCarriesFrozenVersionReasonAndUUID() throws {
        let command = membershipIntent()
        let endpoint = try command.endpoint(context: membershipAuthority().transport)
        XCTAssertEqual(endpoint.path, "/api/v1/admin/memberships/member/suspend")
        XCTAssertEqual(endpoint.method, .post)
        XCTAssertEqual(endpoint.headers, ["If-Match": "\"4\"", "X-Reason-Code": "ACCESS_REVIEW"])
        XCTAssertEqual(endpoint.idempotencyKey, command.id)
        XCTAssertTrue(endpoint.queryItems.isEmpty)
        XCTAssertEqual(endpoint.bodylessCommandContext, membershipAuthority().transport)
    }

    func testUnsafePathIdentifiersAndVersionOverflowAreRejected() {
        for id in ["../owner", "a/b", "member?x=1", "member%2fowner", "", "a\r\nb"] {
            XCTAssertThrowsError(try membershipIntent(memberId: id).validate())
        }
        XCTAssertThrowsError(try membershipIntent(version: -1).validate())
        XCTAssertThrowsError(try membershipIntent(version: Int.max).validate())
    }

    func testReceiptMustMatchEveryIntentField() throws {
        let command = membershipIntent()
        let invalid: [(String, Any)] = [
            ("schemaVersion", 2), ("commandId", "not-a-uuid"), ("organizationId", "foreign"),
            ("membershipId", "another"), ("action", "REVOKE"), ("previousStatus", "SUSPENDED"),
            ("status", "ACTIVE"), ("version", 4), ("reasonCode", "STAFF_DEPARTURE"),
            ("auditId", ""), ("changedAt", "yesterday"), ("revokedSessions", -1),
            ("revokedRefreshTokens", -1), ("revokedResetTokens", -1), ("revokedInvitations", -1),
            ("revokedRoleAssignments", 1)
        ]
        for (key, value) in invalid {
            let receipt = try membershipReceipt(command, changes: [key: value])
            XCTAssertThrowsError(try receipt.validate(command: command), key)
        }
        XCTAssertNoThrow(try membershipReceipt(command).validate(command: command))
    }

    func testServerInternalCommandUUIDIsDistinctFromRequestKey() throws {
        let command = membershipIntent()
        let receipt = try membershipReceipt(command)
        XCTAssertNotEqual(receipt.commandId, command.id)
        XCTAssertNoThrow(try receipt.validate(command: command))
    }

    func testScheduledRevocationOfProtectedRoleDoesNotExposeAction() throws {
        let original = try membershipSnapshot(role: "manager")
        let role = AdminAccessReviewRoleAssignment(roleId: "role", code: "ROLE", label: "Role",
                                                 assignedAt: "2026-01-01T00:00:00Z", revokedAt: "2099-01-01T00:00:00Z")
        let member = AdminAccessReviewMembership(id: "member", userId: "subject", userStatus: "ACTIVE", status: "ACTIVE",
                                                validFrom: "2026-01-01", validTo: nil, version: 4, roles: [role])
        XCTAssertFalse(AdminMembershipCommandPolicy.canOffer(.suspend, member: member, snapshot: original, authority: membershipAuthority()))
    }

    func testRetryWindowCannotReuseExpiredOrFutureDatedIntent() {
        let command = membershipIntent()
        XCTAssertTrue(command.canRetry(at: command.createdAt.addingTimeInterval(100)))
        XCTAssertFalse(command.canRetry(at: command.createdAt.addingTimeInterval(86400)))
        XCTAssertFalse(command.canRetry(at: command.createdAt.addingTimeInterval(-1)))
    }
}

func membershipAuthority(permissions: Set<String> = ["credentials.access_review.view", "credentials.memberships.suspend"]) -> AdminMembershipAuthority {
    AdminMembershipAuthority(actor: AdminMembershipActor(organizationId: "org", userId: "actor", membershipId: "actor_member"),
                             sessionId: "session", permissions: permissions)
}

func membershipIntent(memberId: String = "member", version: Int = 4, createdAt: Date = Date()) -> AdminMembershipCommand {
    AdminMembershipCommand(id: UUID().uuidString.lowercased(), actor: membershipAuthority().actor,
                           membershipId: memberId, userId: "subject", previousStatus: "ACTIVE", version: version,
                           action: .suspend, reason: .accessReview, createdAt: createdAt)
}

func membershipReceipt(_ intent: AdminMembershipCommand, changes: [String: Any] = [:]) throws -> AdminMembershipReceipt {
    var object: [String: Any] = [
        "schemaVersion": 1, "commandId": "10000000-0000-4000-8000-000000000001", "organizationId": intent.actor.organizationId,
        "membershipId": intent.membershipId, "action": intent.action.rawValue, "previousStatus": intent.previousStatus,
        "status": intent.action.finalStatus, "version": intent.version + 1, "reasonCode": intent.reason.rawValue,
        "auditId": "20000000-0000-4000-8000-000000000001", "changedAt": "2026-09-09T00:00:00Z", "revokedSessions": 1,
        "revokedRefreshTokens": 1, "revokedResetTokens": 0, "revokedInvitations": 0, "revokedRoleAssignments": 0
    ]
    changes.forEach { object[$0.key] = $0.value }
    return try JSONDecoder().decode(AdminMembershipReceipt.self, from: JSONSerialization.data(withJSONObject: object))
}

func membershipSnapshot(userId: String = "subject", organization: String = "org", status: String = "ACTIVE",
                        version: Int = 4, role: String? = nil) throws -> AdminAccessReviewSnapshot {
    let assignments: [[String: Any]] = role == nil ? [] : [["roleId": "role", "code": role == "owner" ? "ORGANIZATION_OWNER" : "ROLE",
                                                        "label": "Role", "assignedAt": "2026-01-01T00:00:00Z"]]
    let roles: [[String: Any]] = role == nil || role == "unknown" ? [] : [[
        "id": "role", "code": role == "owner" ? "ORGANIZATION_OWNER" : "ROLE", "label": "Role", "status": "ACTIVE",
        "systemRole": role == "system", "validFrom": "2026-01-01T00:00:00Z",
        "permissions": role == "manager" ? [["code": "credentials.memberships.revoke", "label": "Manage", "status": "ACTIVE", "grantedAt": "2026-01-01T00:00:00Z"]] : []
    ]]
    let object: [String: Any] = ["schemaVersion": 1, "organizationId": organization, "generatedAt": "2026-09-09T00:00:00Z",
        "mode": "READ_ONLY", "availableActions": [], "memberships": [["id": "member", "userId": userId, "userStatus": "ACTIVE",
            "status": status, "validFrom": "2026-01-01T00:00:00Z", "version": version, "roles": assignments]],
        "roles": roles, "permissions": [], "sessions": [], "assignments": [], "segregationRules": [], "reviews": []]
    return try JSONDecoder().decode(AdminAccessReviewSnapshot.self, from: JSONSerialization.data(withJSONObject: object))
}
