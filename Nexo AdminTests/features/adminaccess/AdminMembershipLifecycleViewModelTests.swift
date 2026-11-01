//
//  AdminMembershipLifecycleViewModelTests.swift
//  Nexo Admin
//
//  Created by José Ruiz on 9/9/26.
//

import Foundation
import XCTest
@testable import Nexo_Admin

@MainActor
final class AdminMembershipLifecycleViewModelTests: XCTestCase {
    func testCancelAndMissingReasonNeverSend() async {
        let h = MembershipHarness()
        await h.model.refresh()
        h.model.prepare(.suspend, reason: nil)
        XCTAssertNil(h.model.confirmation)
        h.model.prepare(.suspend, reason: .accessReview)
        h.model.cancelConfirmation()
        await h.model.confirm()
        let count = await h.repository.commands.count
        XCTAssertEqual(count, 0)
    }

    func testReadOnlyUserCannotPrepareOrExecute() async {
        let h = MembershipHarness(authority: membershipAuthority(permissions: ["credentials.access_review.view"]))
        await h.model.refresh()
        h.model.prepare(.suspend, reason: .accessReview)
        await h.model.confirm()
        XCTAssertNil(h.model.confirmation)
        let count = await h.repository.commands.count
        XCTAssertEqual(count, 0)
    }

    func testContextChangeBeforeConfirmSendsNothing() async {
        let h = MembershipHarness()
        await h.prepare()
        h.context.value = nil
        await h.model.confirm()
        let count = await h.repository.commands.count
        XCTAssertEqual(count, 0)
    }

    func testDurableWriteFailurePreventsDispatch() async {
        let h = MembershipHarness()
        h.journal.failSave = true
        await h.prepare()
        await h.model.confirm()
        XCTAssertTrue(h.model.storageBlocked)
        let count = await h.repository.commands.count
        XCTAssertEqual(count, 0)
    }

    func testDoubleConfirmCannotDispatchTwice() async {
        let h = MembershipHarness()
        await h.repository.configure(hold: true)
        await h.prepare()
        let task = Task { await h.model.confirm() }
        await h.repository.waitUntilCalled()
        XCTAssertNotNil(h.journal.value)
        await h.model.confirm()
        let count = await h.repository.commands.count
        XCTAssertEqual(count, 1)
        await h.repository.complete()
        await task.value
    }

    func testTimeoutRetainsExactIntentAcrossViewRecreation() async {
        let h = MembershipHarness()
        await h.repository.configure(failure: .transport)
        await h.prepare()
        await h.model.confirm()
        let intent = h.model.record?.command
        XCTAssertNotNil(intent)
        let restored = h.newModel()
        await restored.retry()
        let commands = await h.repository.commands
        XCTAssertEqual(commands.count, 2)
        XCTAssertEqual(commands.first, commands.last)
        XCTAssertEqual(restored.record?.command, intent)
    }

    func testReceiptMismatchIsUncertainAndNeverSuccess() async {
        let h = MembershipHarness()
        await h.repository.configure(failure: .foreignReceipt)
        await h.prepare()
        await h.model.confirm()
        XCTAssertNil(h.model.record?.receipt)
        XCTAssertTrue(h.model.canRetry)
        XCTAssertNil(h.model.snapshot)
    }

    func testSuccessWithReadFailureKeepsReceiptWithoutStaleActions() async {
        let h = MembershipHarness()
        await h.prepare()
        await h.repository.failReads()
        await h.model.confirm()
        XCTAssertNotNil(h.model.record?.receipt)
        XCTAssertNil(h.model.snapshot)
        XCTAssertFalse(h.model.canOffer(.suspend))
        XCTAssertFalse(h.model.canRetry)
        XCTAssertTrue(h.model.message?.contains("confirmada") == true)
    }

    func testLateResultCannotPopulateAnotherContext() async {
        let h = MembershipHarness()
        await h.repository.configure(hold: true)
        await h.prepare()
        let task = Task { await h.model.confirm() }
        await h.repository.waitUntilCalled()
        h.context.value = nil
        h.model.invalidateContext()
        await h.repository.complete()
        await task.value
        XCTAssertNil(h.model.snapshot)
        XCTAssertFalse(h.model.canOffer(.suspend))
        XCTAssertNotNil(h.journal.value) // Recovery stays scoped to the old actor.
    }

    func testLostPermissionBlocksRetry() async {
        let h = MembershipHarness()
        await h.repository.configure(failure: .transport)
        await h.prepare(); await h.model.confirm()
        h.context.value = membershipAuthority(permissions: ["credentials.access_review.view"])
        await h.model.retry()
        let count = await h.repository.commands.count
        XCTAssertEqual(count, 1)
        XCTAssertFalse(h.model.canRetry)
    }

    func testHTTPRejectionsRetainPendingIntentWithoutInventingSuccess() async {
        for status in [400, 401, 403, 404, 409] {
            let h = MembershipHarness()
            await h.repository.configure(failure: .http(status))
            await h.prepare(); await h.model.confirm()
            XCTAssertNotNil(h.model.record)
            XCTAssertNil(h.model.record?.receipt)
            XCTAssertFalse(h.model.canOffer(.suspend))
            XCTAssertFalse(h.model.canArchive)
        }
    }

    func testArchiveNeedsNewReadAndExplicitAction() async {
        let h = MembershipHarness()
        await h.repository.configure(failure: .transport)
        await h.prepare(); await h.model.confirm()
        h.model.archiveTracking()
        XCTAssertNotNil(h.model.record)
        await h.model.refresh()
        XCTAssertTrue(h.model.canArchive)
        XCTAssertNotNil(h.model.record)
        h.model.archiveTracking()
        XCTAssertNil(h.model.record)
        XCTAssertNil(h.journal.archived.first?.receipt)
        XCTAssertEqual(h.journal.archived.count, 1)
    }

    func testExpiredIntentDoesNotGenerateAnotherKey() async {
        let h = MembershipHarness()
        h.journal.value = AdminMembershipCommandRecord(command: membershipIntent(createdAt: Date().addingTimeInterval(-86401)), receipt: nil)
        let restored = h.newModel()
        await restored.retry()
        await restored.refresh()
        XCTAssertFalse(restored.canOffer(.suspend))
        XCTAssertNotNil(restored.record)
        let count = await h.repository.commands.count
        XCTAssertEqual(count, 0)
    }

    func testSharedJournalLeaseStopsSecondViewFromSending() async {
        let h = MembershipHarness()
        await h.repository.configure(hold: true)
        await h.prepare()
        let task = Task { await h.model.confirm() }
        await h.repository.waitUntilCalled()
        let second = h.newModel()
        await second.retry()
        let count = await h.repository.commands.count
        XCTAssertEqual(count, 1)
        await h.repository.complete(); await task.value
    }

    func testRefreshedVersionIsUsedOnlyForNewConfirmedIntent() async {
        let h = MembershipHarness()
        await h.repository.configure(version: 9)
        await h.prepare()
        XCTAssertEqual(h.model.confirmation?.version, 9)
        await h.model.confirm()
        XCTAssertEqual(h.model.record?.receipt?.version, 10)
        XCTAssertEqual(h.model.member?.version, 10)
        XCTAssertEqual(h.model.member?.status, "SUSPENDED")
    }
}

@MainActor
private final class MembershipContextBox {
    var value: AdminMembershipAuthority?
    init(_ value: AdminMembershipAuthority) { self.value = value }
}

@MainActor
private final class MembershipHarness {
    let repository = MembershipRepositoryStub()
    let journal = MembershipMemoryJournal()
    let context: MembershipContextBox
    let authority: AdminMembershipAuthority
    lazy var model = newModel()
    init(authority: AdminMembershipAuthority = membershipAuthority()) {
        self.authority = authority; context = MembershipContextBox(authority)
    }
    func newModel() -> AdminMembershipLifecycleViewModel {
        AdminMembershipLifecycleViewModel(repository: repository, membershipId: "member", authority: authority,
                                          currentAuthority: { [context] in context.value }, journal: journal)
    }
    func prepare() async {
        await model.refresh(); model.prepare(.suspend, reason: .accessReview)
    }
}

@MainActor
private final class MembershipMemoryJournal: AdminMembershipCommandJournaling {
    var value: AdminMembershipCommandRecord?
    var archived: [AdminMembershipCommandRecord] = []
    var failSave = false
    var leased = false
    func load(actor: AdminMembershipActor, membershipId: String) throws -> AdminMembershipCommandRecord? { value }
    func save(_ record: AdminMembershipCommandRecord) throws {
        if failSave { throw APICommandError.invalidRequest }
        value = record
    }
    func archive(_ record: AdminMembershipCommandRecord) throws { archived.append(record); value = nil }
    func acquire(actor: AdminMembershipActor, membershipId: String) -> Bool {
        guard !leased else { return false }; leased = true; return true
    }
    func release(actor: AdminMembershipActor, membershipId: String) { leased = false }
}

private actor MembershipRepositoryStub: AdminMembershipLifecycleRepository {
    enum Failure: Sendable { case transport, foreignReceipt, http(Int) }
    private(set) var commands: [AdminMembershipCommand] = []
    private var failure: Failure?
    private var readFailure = false
    private var held = false
    private var continuation: CheckedContinuation<Void, Never>?
    private var waiting: CheckedContinuation<Void, Never>?
    private var version = 4
    private var status = "ACTIVE"
    func configure(failure: Failure? = nil, hold: Bool = false, version: Int = 4) {
        self.failure = failure; held = hold; self.version = version
    }
    func failReads() { readFailure = true }
    func waitUntilCalled() async {
        if commands.isEmpty { await withCheckedContinuation { waiting = $0 } }
    }
    func complete() { continuation?.resume(); continuation = nil }
    func accessReviewSnapshot() async throws -> AdminAccessReviewSnapshot {
        if readFailure { throw AdminAccessReviewError.unavailable }
        return try membershipSnapshot(status: status, version: version)
    }
    func executeMembershipCommand(_ command: AdminMembershipCommand, context: APICommandContext) async throws -> AdminMembershipReceipt {
        commands.append(command); waiting?.resume(); waiting = nil
        if held { await withCheckedContinuation { continuation = $0 } }
        switch failure {
        case .transport: throw URLError(.timedOut)
        case .foreignReceipt: return try membershipReceipt(command, changes: ["organizationId": "foreign"])
        case .http(let status):
            if status == 401 { throw AppError.unauthorized }
            throw APICommandError.rejected(status)
        case nil:
            status = command.action.finalStatus; version = command.version + 1
            return try membershipReceipt(command)
        }
    }
}
