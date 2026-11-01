import Foundation
import XCTest
@testable import Nexo_Admin

@MainActor
final class AdminRoleGrantJournalTests: XCTestCase {
    private func directory() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true) }
    func testPendingIntentAndReceiptSurviveJournalRecreation() throws {
        let root = directory(); defer { try? FileManager.default.removeItem(at: root) }
        let command = grantCommand(), journal = AdminRoleGrantJournal(root: root)
        try journal.save(AdminRoleGrantRecord(command: command, receipt: nil))
        let reopened = AdminRoleGrantJournal(root: root)
        XCTAssertEqual(try reopened.load(actor: command.actor, membershipId: command.membershipId)?.command, command)
        let confirmed = AdminRoleGrantRecord(command: command, receipt: grantReceipt(command)); try reopened.save(confirmed)
        XCTAssertEqual(try journal.load(actor: command.actor, membershipId: command.membershipId), confirmed)
    }
    func testDifferentIntentCannotOverwritePendingAttempt() throws {
        let root = directory(); defer { try? FileManager.default.removeItem(at: root) }
        let command = grantCommand(), journal = AdminRoleGrantJournal(root: root)
        try journal.save(AdminRoleGrantRecord(command: command, receipt: nil))
        XCTAssertThrowsError(try journal.save(AdminRoleGrantRecord(command: grantCommand(action: .revoke), receipt: nil)))
        XCTAssertEqual(try journal.load(actor: command.actor, membershipId: command.membershipId)?.command, command)
    }
    func testCorruptedJournalFailsClosedAndLeasePreventsConcurrentSend() throws {
        let root = directory(); defer { try? FileManager.default.removeItem(at: root) }
        let command = grantCommand(), first = AdminRoleGrantJournal(root: root), second = AdminRoleGrantJournal(root: root)
        XCTAssertTrue(first.acquire(actor: command.actor, membershipId: command.membershipId))
        XCTAssertFalse(second.acquire(actor: command.actor, membershipId: command.membershipId))
        first.release(actor: command.actor, membershipId: command.membershipId)
        XCTAssertTrue(second.acquire(actor: command.actor, membershipId: command.membershipId)); second.release(actor: command.actor, membershipId: command.membershipId)
        try first.save(AdminRoleGrantRecord(command: command, receipt: nil))
        let file = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil).first)
        try Data("invalid".utf8).write(to: file)
        XCTAssertThrowsError(try second.load(actor: command.actor, membershipId: command.membershipId))
    }
    func testArchiveRetainsUnconfirmedHistoryAndSeparatesOrganizations() throws {
        let root = directory(); defer { try? FileManager.default.removeItem(at: root) }
        let journal = AdminRoleGrantJournal(root: root), record = AdminRoleGrantRecord(command: grantCommand(), receipt: nil)
        try journal.save(record)
        XCTAssertNil(try journal.load(actor: AdminMembershipActor(organizationId: "other", userId: "actor", membershipId: "actor-member"), membershipId: "member"))
        try journal.archive(record); XCTAssertNil(try journal.load(actor: record.command.actor, membershipId: record.command.membershipId))
        let data = try Data(contentsOf: root.appendingPathComponent("history-" + record.command.id + ".json"))
        XCTAssertEqual(try JSONDecoder().decode(AdminRoleGrantRecord.self, from: data), record)
    }
}
