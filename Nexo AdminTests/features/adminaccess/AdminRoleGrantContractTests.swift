import Foundation
import XCTest
@testable import Nexo_Admin

func grantNow() -> Date { AdminRoleGrantPolicy.timestamp("2026-09-09T12:00:00Z")! }
func grantAuthority(_ permissions: Set<String> = ["credentials.access_review.view", "credentials.roles.assign", "credentials.roles.revoke", "production.read"]) -> AdminMembershipAuthority {
    AdminMembershipAuthority(actor: AdminMembershipActor(organizationId: "org", userId: "actor", membershipId: "actor-member"), sessionId: "session", permissions: permissions)
}
func grantRole(hash: String = String(repeating: "a", count: 64), codes: [String] = ["production.read"]) -> AdminRoleGrantRole {
    AdminRoleGrantRole(roleId: "role", code: "PRODUCTION_READER", label: "Consulta de producción", version: 0, status: "ACTIVE", roleDefinitionHash: hash, permissionCodes: codes)
}
func grantSnapshot(assigned: Bool = false, version: Int = 0, user: String = "subject", status: String = "ACTIVE",
                   system: Bool = false, codes: [String] = ["production.read"], scopes: [AdminAccessReviewAssignment] = []) -> AdminAccessReviewSnapshot {
    let assignments = assigned ? [AdminAccessReviewRoleAssignment(roleId: "role", code: "PRODUCTION_READER", label: "Consulta de producción", assignedAt: "2026-09-08T12:00:00Z", revokedAt: nil)] : []
    return AdminAccessReviewSnapshot(schemaVersion: 1, organizationId: "org", generatedAt: "2026-09-09T12:00:00Z", mode: "READ_ONLY", availableActions: [],
        memberships: [AdminAccessReviewMembership(id: "member", userId: user, userStatus: "ACTIVE", status: status,
            validFrom: "2026-01-01", validTo: "2027-01-01", version: version, roles: assignments)],
        roles: [AdminAccessReviewRole(id: "role", code: "PRODUCTION_READER", label: "Consulta de producción", status: "ACTIVE", systemRole: system,
            validFrom: "2026-01-01", validTo: nil, permissions: codes.map { AdminAccessReviewRolePermission(code: $0, label: "Consultar producción", status: "ACTIVE", grantedAt: "2026-01-01T00:00:00Z", revokedAt: nil) })],
        permissions: codes.map { AdminAccessReviewPermission(code: $0, label: "Consultar producción", status: "ACTIVE") },
        sessions: [], assignments: scopes, segregationRules: [], reviews: [])
}
func grantCommand(action: AdminRoleGrantAction = .assign, role: AdminRoleGrantRole = grantRole(), version: Int = 0) -> AdminRoleGrantCommand {
    AdminRoleGrantCommand(id: UUID().uuidString.lowercased(), actor: grantAuthority().actor, membershipId: "member", userId: "subject", version: version,
        role: role, permissions: role.permissionCodes.map { AdminRoleGrantPermission(code: $0, label: "Consultar producción") }, action: action, reason: .accessReview, createdAt: grantNow())
}
func grantReceipt(_ command: AdminRoleGrantCommand, roleId: String? = nil, scope: String = "ORGANIZATION", hash: String? = nil) -> AdminRoleGrantReceipt {
    AdminRoleGrantReceipt(schemaVersion: 1, commandId: UUID().uuidString.lowercased(), organizationId: command.actor.organizationId,
        membershipId: command.membershipId, roleId: roleId ?? command.role.roleId, action: command.action.rawValue, scope: scope, version: command.version + 1,
        roleDefinitionHash: hash ?? command.role.roleDefinitionHash, reasonCode: command.reason.rawValue, auditId: UUID().uuidString.lowercased(),
        validUntil: command.action == .assign ? "2026-09-10T12:00:00Z" : nil, changedAt: "2026-09-09T12:00:00Z",
        revokedSessions: command.action == .assign ? 0 : 2, revokedRefreshTokens: command.action == .assign ? 0 : 2)
}

@MainActor
final class AdminRoleGrantContractTests: XCTestCase {
    private func denial(_ snapshot: AdminAccessReviewSnapshot, action: AdminRoleGrantAction = .assign,
                        authority: AdminMembershipAuthority = grantAuthority(), role: AdminRoleGrantRole = grantRole()) -> String? {
        AdminRoleGrantPolicy.unavailable(action, role: role, member: snapshot.memberships[0], snapshot: snapshot, authority: authority, at: grantNow())
    }
    func testOrganizationAssignmentAndExistingRoleRevocationAreAllowed() {
        XCTAssertNil(denial(grantSnapshot()))
        XCTAssertNil(denial(grantSnapshot(assigned: true), action: .revoke))
    }
    func testExactReviewAndActionPermissionsAreRequiredWithoutFullAccessShortcut() {
        let permissionSets: [Set<String>] = [["admin.full_access"], ["credentials.roles.assign", "production.read"], ["credentials.access_review.view"]]
        for permissions in permissionSets {
            XCTAssertNotNil(denial(grantSnapshot(), authority: grantAuthority(permissions)))
        }
    }
    func testSelfChangeSuspensionAndProtectedRolesAreBlocked() {
        XCTAssertNotNil(denial(grantSnapshot(user: "actor")))
        XCTAssertNotNil(denial(grantSnapshot(status: "SUSPENDED")))
        XCTAssertNotNil(denial(grantSnapshot(system: true)))
        XCTAssertNotNil(denial(grantSnapshot(assigned: true, system: true), action: .revoke))
    }
    func testGrantCannotExceedActorPermissionsButRevokeNeedsOnlyItsManagementPermission() {
        let authority = grantAuthority(["credentials.access_review.view", "credentials.roles.assign", "credentials.roles.revoke"])
        XCTAssertNotNil(denial(grantSnapshot(), authority: authority))
        XCTAssertNil(denial(grantSnapshot(assigned: true), action: .revoke, authority: authority))
    }
    func testExistingScopeRestrictionBlocksWideningToOrganization() {
        for code in ["production.read", "production.*", "*"] {
            let scope = AdminAccessReviewAssignment(id: "scope", userId: "subject", permissionCode: code, scopeType: "BRANCH", scopeReference: "branch",
                effect: "ALLOW", startsAt: "2026-01-01T00:00:00Z", endsAt: nil, revokedAt: nil)
            XCTAssertNotNil(denial(grantSnapshot(scopes: [scope])))
        }
    }
    func testAlreadyAssignedOrMissingAssignmentCannotSendOppositeCommand() {
        XCTAssertNotNil(denial(grantSnapshot(assigned: true)))
        XCTAssertNotNil(denial(grantSnapshot(), action: .revoke))
    }
    func testEmptyOrChangedPermissionDefinitionNeedsNewReview() {
        XCTAssertNotNil(denial(grantSnapshot(codes: []), role: grantRole(codes: [])))
        XCTAssertNotNil(denial(grantSnapshot(codes: ["production.write"])))
    }
    func testCatalogRejectsProtectedPermissionsMalformedHashAndDuplicateRole() {
        for role in [grantRole(hash: "bad"), grantRole(codes: ["credentials.roles.assign"]), grantRole(codes: ["admin.full_access"])] {
            XCTAssertThrowsError(try AdminRoleGrantCatalog(schemaVersion: 1, scope: "ORGANIZATION", roles: [role]).validate())
        }
        XCTAssertThrowsError(try AdminRoleGrantCatalog(schemaVersion: 1, scope: "BRANCH", roles: []).validate())
        XCTAssertThrowsError(try AdminRoleGrantCatalog(schemaVersion: 1, scope: "ORGANIZATION", roles: [grantRole(), grantRole()]).validate())
    }
    func testReceiptIsBoundToReviewedRoleHashMembershipActionVersionAndScope() throws {
        let command = grantCommand()
        try grantReceipt(command).validate(command: command)
        for receipt in [grantReceipt(command, roleId: "other"), grantReceipt(command, scope: "BRANCH"), grantReceipt(command, hash: String(repeating: "b", count: 64))] {
            XCTAssertThrowsError(try receipt.validate(command: command))
        }
        XCTAssertThrowsError(try grantReceipt(grantCommand(version: 1)).validate(command: command))
        XCTAssertThrowsError(try grantReceipt(grantCommand(action: .revoke)).validate(command: command))
    }
    func testRetryWindowAndIdentifierLimitsFailClosed() {
        let command = grantCommand()
        XCTAssertTrue(command.canRetry(at: grantNow().addingTimeInterval(3600)))
        XCTAssertFalse(command.canRetry(at: grantNow().addingTimeInterval(23 * 3600)))
        XCTAssertFalse(command.canRetry(at: grantNow().addingTimeInterval(-1)))
        for value in ["../member", "x/y", "x?y", "x\nheader", String(repeating: "a", count: 129)] {
            XCTAssertFalse(AdminRoleGrantPolicy.identifier(value, limit: 128))
        }
    }
}


func unlimitedRoleReceipt(_ command: AdminRoleGrantCommand, expiry: Any = NSNull()) throws -> AdminRoleGrantReceipt {
    var payload = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(grantReceipt(command))) as? [String: Any])
    payload["validUntil"] = expiry
    return try JSONDecoder().decode(AdminRoleGrantReceipt.self, from: JSONSerialization.data(withJSONObject: payload))
}

@MainActor
final class AdminRoleGrantUnlimitedReceiptTests: XCTestCase {
    func testCanonicalNullExpiryAssignmentIsConfirmed() throws {
        let command = grantCommand(), receipt = try unlimitedRoleReceipt(command)
        XCTAssertNil(receipt.validUntil)
        XCTAssertNoThrow(try receipt.validate(command: command))
    }
    func testFiniteExpiryStillRequiresAValidLaterInstant() throws {
        let command = grantCommand()
        XCTAssertNoThrow(try unlimitedRoleReceipt(command, expiry: "2026-09-10T12:00:00Z").validate(command: command))
        for expiry in ["invalid", "infinity", "2026-09-09T12:00:00Z", "2026-09-08T12:00:00Z"] {
            XCTAssertThrowsError(try unlimitedRoleReceipt(command, expiry: expiry).validate(command: command))
        }
    }
    func testUnlimitedReceiptStillRequiresExactContextAndVersion() throws {
        let command = grantCommand()
        let original = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(grantReceipt(command))) as? [String: Any])
        let changes: [(String, Any)] = [("organizationId", "foreign"), ("membershipId", "foreign"),
            ("roleId", "foreign"), ("action", "REVOKE"), ("scope", "RESTRICTED"), ("version", 22),
            ("roleDefinitionHash", String(repeating: "b", count: 64)), ("reasonCode", "STAFF_CHANGE"),
            ("auditId", "invalid"), ("commandId", "invalid"), ("changedAt", "invalid"),
            ("revokedSessions", 1), ("revokedRefreshTokens", 1)]
        for (key, value) in changes {
            var payload = original; payload["validUntil"] = NSNull(); payload[key] = value
            let receipt = try JSONDecoder().decode(AdminRoleGrantReceipt.self, from: JSONSerialization.data(withJSONObject: payload))
            XCTAssertThrowsError(try receipt.validate(command: command), key)
        }
    }
    func testRevokeStillRejectsAnExpiryDate() throws {
        let command = grantCommand(action: .revoke)
        XCTAssertNoThrow(try unlimitedRoleReceipt(command).validate(command: command))
        XCTAssertThrowsError(try unlimitedRoleReceipt(command, expiry: "2026-09-10T12:00:00Z").validate(command: command))
    }
    func testUnlimitedReceiptSurvivesJournalRecoveryAndArchive() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let command = grantCommand(), receipt = try unlimitedRoleReceipt(command)
        let journal = AdminRoleGrantJournal(root: root)
        try journal.save(AdminRoleGrantRecord(command: command, receipt: nil))
        let record = AdminRoleGrantRecord(command: command, receipt: receipt)
        try journal.save(record)
        let reopened = AdminRoleGrantJournal(root: root)
        XCTAssertEqual(try reopened.load(actor: command.actor, membershipId: command.membershipId), record)
        try reopened.archive(record)
        XCTAssertNil(try reopened.load(actor: command.actor, membershipId: command.membershipId))
        let saved = try Data(contentsOf: root.appendingPathComponent("history-" + command.id + ".json"))
        XCTAssertEqual(try JSONDecoder().decode(AdminRoleGrantRecord.self, from: saved), record)
    }
}
