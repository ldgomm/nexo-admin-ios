//
//  AdminMembershipCommandJournalTests.swift
//  Nexo Admin
//
//  Created by José Ruiz on 9/9/26.
//

import Foundation
import XCTest
@testable import Nexo_Admin

@MainActor
final class AdminMembershipCommandJournalTests: XCTestCase {
    private func folder() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("membership-test-" + UUID().uuidString)
    }

    func testPendingIntentSurvivesNewJournalInstance() throws {
        let root = folder(); defer { try? FileManager.default.removeItem(at: root) }
        let record = AdminMembershipCommandRecord(command: membershipIntent(), receipt: nil)
        try AdminMembershipCommandJournal(root: root).save(record)
        let restored = try AdminMembershipCommandJournal(root: root).load(actor: record.command.actor, membershipId: "member")
        XCTAssertEqual(restored, record)
    }

    func testJournalIsolatesActorsOrganizationsAndMembers() throws {
        let root = folder(); defer { try? FileManager.default.removeItem(at: root) }
        let store = AdminMembershipCommandJournal(root: root)
        let record = AdminMembershipCommandRecord(command: membershipIntent(), receipt: nil)
        try store.save(record)
        for actor in [AdminMembershipActor(organizationId: "foreign", userId: "actor", membershipId: "actor_member"),
                      AdminMembershipActor(organizationId: "org", userId: "other", membershipId: "actor_member"),
                      AdminMembershipActor(organizationId: "org", userId: "actor", membershipId: "new_member")] {
            XCTAssertNil(try store.load(actor: actor, membershipId: "member"))
        }
        XCTAssertNil(try store.load(actor: record.command.actor, membershipId: "other_member"))
    }

    func testConflictingIntentCannotOverwritePendingOrReceipt() throws {
        let root = folder(); defer { try? FileManager.default.removeItem(at: root) }
        let store = AdminMembershipCommandJournal(root: root)
        let command = membershipIntent()
        let receipt = try membershipReceipt(command)
        try store.save(AdminMembershipCommandRecord(command: command, receipt: receipt))
        XCTAssertThrowsError(try store.save(AdminMembershipCommandRecord(command: membershipIntent(), receipt: nil)))
        XCTAssertThrowsError(try store.save(AdminMembershipCommandRecord(command: command, receipt: nil)))
        XCTAssertEqual(try store.load(actor: command.actor, membershipId: "member")?.receipt, receipt)
    }

    func testMalformedRecordFailsClosedInsteadOfBecomingEmpty() throws {
        let root = folder(); defer { try? FileManager.default.removeItem(at: root) }
        let store = AdminMembershipCommandJournal(root: root)
        let command = membershipIntent()
        try store.save(AdminMembershipCommandRecord(command: command, receipt: nil))
        let files = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        try Data("invalid".utf8).write(to: XCTUnwrap(files.first))
        XCTAssertThrowsError(try store.load(actor: command.actor, membershipId: "member"))
    }

    func testArchiveKeepsUnconfirmedRecordWithoutFabricatingReceipt() throws {
        let root = folder(); defer { try? FileManager.default.removeItem(at: root) }
        let store = AdminMembershipCommandJournal(root: root)
        let record = AdminMembershipCommandRecord(command: membershipIntent(), receipt: nil)
        try store.save(record); try store.archive(record)
        XCTAssertNil(try store.load(actor: record.command.actor, membershipId: "member"))
        let file = root.appendingPathComponent("history-" + record.command.id + ".json")
        let archived = try JSONDecoder().decode(AdminMembershipCommandRecord.self, from: Data(contentsOf: file))
        XCTAssertEqual(record, archived)
    }

    func testLeaseIsSharedAcrossInstancesAndReleasedExplicitly() {
        let root = folder()
        let first = AdminMembershipCommandJournal(root: root)
        let second = AdminMembershipCommandJournal(root: root)
        let actor = membershipAuthority().actor
        XCTAssertTrue(first.acquire(actor: actor, membershipId: "member"))
        XCTAssertFalse(second.acquire(actor: actor, membershipId: "member"))
        first.release(actor: actor, membershipId: "member")
        XCTAssertTrue(second.acquire(actor: actor, membershipId: "member"))
        second.release(actor: actor, membershipId: "member")
    }
}
