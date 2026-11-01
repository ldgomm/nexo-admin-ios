import Foundation
import XCTest
@testable import Nexo_Admin

func onboardingAuthority(_ permissions: Set<String> = AdminOnboardingContract.requiredPermissions) -> AdminMembershipAuthority {
    AdminMembershipAuthority(actor: AdminMembershipActor(organizationId: "org", userId: "actor", membershipId: "member"),
                             sessionId: "session", permissions: permissions)
}
func onboardingIssueReceipt() -> AdminOnboardingIssueReceipt {
    AdminOnboardingIssueReceipt(schemaVersion: 1, commandId: UUID().uuidString.lowercased(), organizationId: "org",
        organizationUuid: UUID().uuidString.lowercased(), invitationId: UUID().uuidString.lowercased(),
        membershipId: "mem_invite_" + UUID().uuidString.lowercased(), status: "PENDING",
        expiresAt: ISO8601DateFormatter().string(from: Date().addingTimeInterval(3600)),
        auditId: UUID().uuidString.lowercased(), rolesAssigned: 0)
}
func onboardingProof() throws -> AdminOnboardingProof {
    let receipt = onboardingIssueReceipt()
    return AdminOnboardingProof(organizationUuid: receipt.organizationUuid, invitationId: receipt.invitationId,
        membershipId: receipt.membershipId, email: "invite@example.invalid", activationToken: try AdminOnboardingContract.randomToken(),
        expiresAt: receipt.expiresAt)
}
func onboardingActivationReceipt(_ proof: AdminOnboardingProof) -> AdminOnboardingActivationReceipt {
    AdminOnboardingActivationReceipt(schemaVersion: 1, invitationId: proof.invitationId, membershipId: proof.membershipId,
        status: "ACTIVE", auditId: UUID().uuidString.lowercased(), rolesAssigned: 0, sessionIssued: false)
}

final class AdminOnboardingContractTests: XCTestCase {
    func testOnlyBothExplicitPermissionsPermitIssuance() {
        XCTAssertTrue(AdminOnboardingContract.permits(onboardingAuthority()))
        let cases: [Set<String>] = [[], ["admin.full_access"], ["*"], ["credentials.access_review.view"],
                                   ["credentials.invitations.create"], ["business.full_access"]]
        for permissions in cases {
            XCTAssertFalse(AdminOnboardingContract.permits(onboardingAuthority(permissions)))
        }
        XCTAssertFalse(AdminOnboardingContract.permits(nil))
    }
    func testDraftUsesCanonicalUUIDAndThirtyTwoRandomBytes() throws {
        let a = try AdminOnboardingDraft.create(email: " Invite@Example.Invalid ")
        let b = try AdminOnboardingDraft.create(email: a.email)
        try a.validate()
        XCTAssertEqual(a.email, "invite@example.invalid")
        XCTAssertEqual(AdminOnboardingContract.decodeBase64URL(a.activationToken)?.count, 32)
        XCTAssertNotEqual(a.key, b.key); XCTAssertNotEqual(a.activationToken, b.activationToken)
        XCTAssertFalse(a.description.contains(a.activationToken))
    }
    func testInvalidEmailAndExpiredDraftAreRejected() throws {
        for email in ["", "a@", "a b@example.invalid", "a@@example.invalid", "a@localhost"] {
            XCTAssertThrowsError(try AdminOnboardingDraft.create(email: email))
        }
        let draft = try AdminOnboardingDraft.create(email: "invite@example.invalid")
        XCTAssertThrowsError(try draft.validate(now: draft.createdAt.addingTimeInterval(86401)))
    }
    func testProofRoundTripsWithoutPuttingSecretsInURL() throws {
        let proof = try onboardingProof(); let code = try proof.code()
        XCTAssertEqual(try AdminOnboardingProof.parse(code), proof)
        XCTAssertFalse(code.contains("://")); XCTAssertFalse(code.contains(proof.email))
        XCTAssertFalse(proof.description.contains(proof.activationToken))
    }
    func testMalformedOversizedAndExpiredProofsAreRejected() throws {
        let code = try onboardingProof().code()
        for malformed in ["", "https://example.invalid/" + code, code + "=", "NXI1." + String(repeating: "A", count: 5000)] {
            XCTAssertThrowsError(try AdminOnboardingProof.parse(malformed))
        }
        XCTAssertThrowsError(try AdminOnboardingProof.parse(code, now: Date().addingTimeInterval(7200)))
    }
    func testPasswordLengthMatchesServerUTF16Boundary() {
        XCTAssertFalse(AdminOnboardingContract.validPassword(String(repeating: "p", count: 14)))
        XCTAssertTrue(AdminOnboardingContract.validPassword(String(repeating: "p", count: 15)))
        XCTAssertTrue(AdminOnboardingContract.validPassword(String(repeating: "p", count: 128)))
        XCTAssertFalse(AdminOnboardingContract.validPassword(String(repeating: "p", count: 129)))
        XCTAssertFalse(AdminOnboardingContract.validPassword(String(repeating: " ", count: 20)))
        XCTAssertTrue(AdminOnboardingContract.validPassword(String(repeating: "😀", count: 8)))
    }
    func testIssueReceiptRejectsWrongTenantAndAssignedRoles() throws {
        let receipt = onboardingIssueReceipt()
        try receipt.validate(organization: "org")
        XCTAssertThrowsError(try receipt.validate(organization: "foreign"))
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(receipt)) as? [String: Any])
        json["rolesAssigned"] = 1
        let altered = try JSONDecoder().decode(AdminOnboardingIssueReceipt.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertThrowsError(try altered.validate(organization: "org"))
    }
    func testActivationReceiptRejectsSessionRolesAndWrongMembership() throws {
        let proof = try onboardingProof(), receipt = onboardingActivationReceipt(proof)
        try receipt.validate(proof: proof)
        let cases: [(String, Any)] = [("sessionIssued", true), ("rolesAssigned", 1), ("membershipId", "other"), ("status", "PENDING")]
        for (key, value) in cases {
            var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(receipt)) as? [String: Any])
            json[key] = value
            let altered = try JSONDecoder().decode(AdminOnboardingActivationReceipt.self, from: JSONSerialization.data(withJSONObject: json))
            XCTAssertThrowsError(try altered.validate(proof: proof))
        }
    }
}
