import Foundation
import XCTest
@testable import Nexo_Admin

@MainActor
final class AdminScopeGrantJournalTests: XCTestCase {
    func testPendingScopeSurvivesNewJournalInstanceWithItsOriginalIntent() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let command = scopeCommand(), record = AdminScopeRecord(command: scopeCommand(), receipt: nil)
        let journal = AdminScopeJournal(root: root); try journal.save(record)
        let restored = try AdminScopeJournal(root: root).load(actor: command.actor, membershipId: command.membershipId)
        XCTAssertEqual(restored, record); XCTAssertEqual(restored?.command.policy, scopeLocation().policy)
    }
    func testPendingCommandCannotBeReplacedAndConfirmedReceiptCannotBeErased() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let journal = AdminScopeJournal(root: root), command = scopeCommand()
        try journal.save(AdminScopeRecord(command: command, receipt: nil))
        XCTAssertThrowsError(try journal.save(AdminScopeRecord(command: scopeCommand(), receipt: nil)))
        let confirmed = AdminScopeRecord(command: command, receipt: scopeReceipt(command)); try journal.save(confirmed)
        XCTAssertThrowsError(try journal.save(AdminScopeRecord(command: command, receipt: nil)))
        XCTAssertEqual(try journal.load(actor: command.actor, membershipId: command.membershipId), confirmed)
    }
    func testUnreadableJournalThrowsAndArchiveRetainsUncertainResult() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let journal = AdminScopeJournal(root: root), record = AdminScopeRecord(command: scopeCommand(), receipt: nil)
        try journal.save(record); try journal.archive(record)
        XCTAssertNil(try journal.load(actor: record.command.actor, membershipId: record.command.membershipId))
        let history = root.appendingPathComponent("history-" + record.command.id + ".json")
        XCTAssertEqual(try JSONDecoder().decode(AdminScopeRecord.self, from: Data(contentsOf: history)), record)
        try journal.save(record)
        let pending = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil).first { !$0.lastPathComponent.hasPrefix("history-") })
        try Data("{broken".utf8).write(to: pending)
        XCTAssertThrowsError(try journal.load(actor: record.command.actor, membershipId: record.command.membershipId))
    }
}
