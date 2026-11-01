import Foundation
import XCTest
@testable import Nexo_Admin

func scopeAuthority() -> AdminMembershipAuthority {
    grantAuthority(["credentials.access_review.view", "credentials.roles.assign", "credentials.roles.revoke",
                    "credentials.scopes.assign", "credentials.scopes.revoke", "production.read", "business.inventory.view"])
}
func scopeLocation() -> AdminScopeLocation {
    AdminScopeLocation(id: "BRANCH:00000000-0000-0000-0000-000000000003", label: "Sucursal Norte",
        legalEntityId: "00000000-0000-0000-0000-000000000001", legalEntityLabel: "Entidad Uno",
        activityId: "00000000-0000-0000-0000-000000000002", activityLabel: "Comercio",
        branchId: "00000000-0000-0000-0000-000000000003", branchLabel: "Sucursal Norte")
}
func scopeGrant() -> AdminScopeGrant {
    AdminScopeGrant(id: "00000000-0000-0000-0000-000000000004", roleId: "role", assignedAt: "2026-09-08T12:00:00Z",
        validUntil: "2026-09-10T12:00:00Z", revokedAt: nil, scopePolicy: scopeLocation().policy, scopeRows: 3)
}
func scopeSnapshot(version: Int = 0, grants: [AdminScopeGrant] = [], organization: String = "org", canAssign: Bool = true) -> AdminScopeSnapshot {
    AdminScopeSnapshot(schemaVersion: 1, mode: "READ_ONLY", organizationId: organization, membershipId: "member", userId: "subject",
        membershipVersion: version, generatedAt: "2026-09-09T12:00:00Z", canAssign: canAssign, canRevoke: true,
        grants: grants, locations: [scopeLocation()])
}
func scopeCommand(action: AdminRoleGrantAction = .assign, role: AdminRoleGrantRole = grantRole()) -> AdminScopeCommand {
    AdminScopeCommand(base: grantCommand(action: action, role: role), policy: action == .assign ? scopeLocation().policy : [],
        validUntil: action == .assign ? "2026-09-10T12:00:00Z" : nil, location: action == .assign ? scopeLocation() : nil,
        grant: action == .revoke ? scopeGrant() : nil)
}
func scopeReceipt(_ command: AdminScopeCommand) -> AdminScopeReceipt {
    AdminScopeReceipt(schemaVersion: 1, commandId: UUID().uuidString, organizationId: "org", membershipId: "member", roleId: "role",
        action: command.action.rawValue, scope: "RESTRICTED", version: command.version + 1, roleDefinitionHash: command.role.roleDefinitionHash,
        reasonCode: command.reason.rawValue, auditId: UUID().uuidString,
        validUntil: command.validUntil ?? command.grant!.validUntil, changedAt: "2026-09-09T12:00:00Z",
        revokedSessions: command.action == .assign ? 0 : 2, revokedRefreshTokens: command.action == .assign ? 0 : 2,
        scopeGrantId: command.grant?.id ?? UUID().uuidString, scopePolicy: command.action == .assign ? command.policy : command.grant!.scopePolicy,
        scopeRows: command.action == .assign ? command.policy.count * command.role.permissionCodes.count : command.grant!.scopeRows,
        roleCommandId: UUID().uuidString, roleAuditId: UUID().uuidString)
}
func scopeChanging<T: Codable>(_ value: T, _ update: (inout [String: Any]) -> Void) throws -> T {
    var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any])
    update(&json)
    return try JSONDecoder().decode(T.self, from: JSONSerialization.data(withJSONObject: json))
}

@MainActor
final class AdminScopeGrantContractTests: XCTestCase {
    func testScopeManagementNeedsAllThreeExplicitPermissions() {
        XCTAssertTrue(AdminScopePolicy.permits(scopeAuthority(), .assign))
        for permission in ["credentials.access_review.view", "credentials.roles.assign", "credentials.scopes.assign"] {
            XCTAssertFalse(AdminScopePolicy.permits(grantAuthority(scopeAuthority().permissions.subtracting([permission])), .assign))
        }
        XCTAssertFalse(AdminScopePolicy.canRead(grantAuthority(["admin.full_access"])))
    }
    func testIncompleteDuplicateWildcardAndInjectedScopeTermsAreRejected() {
        for policy in [[], [AdminScopeTerm(type: "FIELD", reference: "stock.cost")],
                       scopeLocation().policy + [scopeLocation().policy[0]],
                       [AdminScopeTerm(type: "BRANCH", reference: "*")],
                       scopeLocation().policy + [AdminScopeTerm(type: "RESOURCE", reference: "x\r\nX-Branch-Id: other")]] {
            XCTAssertThrowsError(try AdminScopePolicy.validate(policy))
        }
    }
    func testAssignmentLocationCannotBeSubstitutedOrExpanded() throws {
        let command = scopeCommand(); try command.validate()
        let tampered = try scopeChanging(command) { $0["policy"] = [["type": "BRANCH", "reference": "00000000-0000-0000-0000-000000000099"]] }
        XCTAssertThrowsError(try tampered.validate())
        let invalid = try scopeChanging(scopeLocation()) { $0["id"] = "ACTIVITY:foreign" }
        XCTAssertThrowsError(try invalid.validate())
    }
    func testExpiryMustBeFutureAndBoundedWhileRetryKeepsOriginalExpiry() throws {
        for end in ["2026-09-08T00:00:00Z", "2027-09-09T12:00:00Z", "infinity"] {
            let value = try scopeChanging(scopeCommand()) { $0["validUntil"] = end }
            XCTAssertThrowsError(try value.validate())
        }
        let value = try scopeChanging(scopeCommand()) { $0["validUntil"] = "2026-09-09T12:00:01Z" }
        try value.validate(); XCTAssertTrue(value.canRetry(at: grantNow().addingTimeInterval(60)))
    }
    func testFieldRequiresResourceAndCompatibleInventoryRole() throws {
        let role = grantRole(codes: ["business.inventory.view"]), base = grantCommand(role: grantRole(codes: ["business.inventory.view"]))
        let policy = scopeLocation().policy + [AdminScopeTerm(type: "RESOURCE", reference: "inventory.stock:00000000-0000-0000-0000-000000000005"), AdminScopeTerm(type: "FIELD", reference: "stock.cost")]
        let command = AdminScopeCommand(base: base, policy: policy, validUntil: "2026-09-10T12:00:00Z", location: scopeLocation(), grant: nil)
        try command.validate(); XCTAssertTrue(AdminScopePolicy.supportsInventoryFields(role))
        let wrongRole = AdminScopeCommand(base: grantCommand(), policy: policy, validUntil: command.validUntil, location: scopeLocation(), grant: nil)
        XCTAssertThrowsError(try wrongRole.validate())
        let missingResource = AdminScopeCommand(base: base, policy: policy.filter { $0.type != "RESOURCE" }, validUntil: command.validUntil, location: scopeLocation(), grant: nil)
        XCTAssertThrowsError(try missingResource.validate())
    }
    func testSnapshotRejectsForeignOrganizationDuplicateGrantsAndMalformedLocations() throws {
        try scopeSnapshot(grants: [scopeGrant()]).validate(authority: scopeAuthority(), membershipId: "member")
        XCTAssertThrowsError(try scopeSnapshot(organization: "foreign").validate(authority: scopeAuthority(), membershipId: "member"))
        XCTAssertThrowsError(try scopeSnapshot(grants: [scopeGrant(), scopeGrant()]).validate(authority: scopeAuthority(), membershipId: "member"))
        let wrong = try scopeChanging(scopeSnapshot()) { $0["locations"] = [["id": "BRANCH:x", "label": "Wrong", "legalEntityId": "x", "legalEntityLabel": "X", "activityId": "x", "activityLabel": "X"]] }
        XCTAssertThrowsError(try wrong.validate(authority: scopeAuthority(), membershipId: "member"))
    }
    func testReceiptCannotChangeMembershipPolicyRevisionExpiryOrScope() throws {
        let command = scopeCommand(), receipt = scopeReceipt(command); try receipt.validate(command: command)
        let changes: [(String, Any)] = [("membershipId", "other"), ("roleId", "other"), ("version", 5), ("scope", "ORGANIZATION"),
            ("validUntil", "2026-09-11T12:00:00Z"), ("scopeRows", 0), ("revokedSessions", 1), ("scopePolicy", [["type": "BRANCH", "reference": "00000000-0000-0000-0000-000000000099"]])]
        for (key, value) in changes {
            let wrong = try scopeChanging(receipt) { $0[key] = value }; XCTAssertThrowsError(try wrong.validate(command: command), key)
        }
    }
    func testRevocationRequiresExactGrantAndRetainsItsHistoricalExpiry() throws {
        let command = scopeCommand(action: .revoke), receipt = scopeReceipt(scopeCommand(action: .revoke))
        try receipt.validate(command: command)
        for (key, value) in [("scopeGrantId", UUID().uuidString), ("validUntil", "2026-09-11T12:00:00Z")] {
            let wrong = try scopeChanging(receipt) { $0[key] = value }; XCTAssertThrowsError(try wrong.validate(command: command))
        }
        let wrong = try scopeChanging(command) { $0["validUntil"] = "2026-09-10T12:00:00Z" }
        XCTAssertThrowsError(try wrong.validate())
    }
    func testRevokedHistoricalFieldDimensionCannotBeDropped() {
        let row = AdminAccessReviewAssignment(id: "historic", userId: "subject", permissionCode: "production.*", scopeType: "FIELD",
            scopeReference: "stock.cost", effect: "ALLOW", startsAt: "2026-01-01T00:00:00Z", endsAt: "2026-02-01T00:00:00Z", revokedAt: "2026-02-01T00:00:00Z")
        XCTAssertTrue(AdminScopePolicy.missingHistoricalDimensions(scopeLocation().policy, role: grantRole(), userId: "subject", snapshot: grantSnapshot(scopes: [row])))
        XCTAssertFalse(AdminScopePolicy.missingHistoricalDimensions(scopeLocation().policy, role: grantRole(), userId: "other", snapshot: grantSnapshot(scopes: [row])))
    }
    func testGlobalRolePolicyStillRejectsWideningWhileScopedPolicyChecksDimensions() {
        let row = AdminAccessReviewAssignment(id: "scope", userId: "subject", permissionCode: "production.read", scopeType: "BRANCH",
            scopeReference: scopeLocation().branchId!, effect: "ALLOW", startsAt: "2026-01-01T00:00:00Z", endsAt: nil, revokedAt: nil)
        let snapshot = grantSnapshot(scopes: [row]), member = snapshot.memberships[0]
        XCTAssertNotNil(AdminRoleGrantPolicy.unavailable(.assign, role: grantRole(), member: member, snapshot: snapshot, authority: scopeAuthority(), at: grantNow()))
        XCTAssertNil(AdminRoleGrantPolicy.unavailable(.assign, role: grantRole(), member: member, snapshot: snapshot, authority: scopeAuthority(), at: grantNow(), restricted: true))
    }
}
