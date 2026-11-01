import Foundation
import XCTest
@testable import Nexo_Admin

@MainActor
private final class RoleGrantRepositoryStub: AdminRoleGrantRepository, AdminAccessReviewReading {
    var unlimitedAssignment = false
    var commands: [AdminRoleGrantCommand] = []
    var roles = AdminRoleGrantCatalog(schemaVersion: 1, scope: "ORGANIZATION", roles: [grantRole()])
    var access = grantSnapshot()
    var error: AdminRoleGrantError?
    var readFails = false
    var hold = false
    var continuation: CheckedContinuation<AdminRoleGrantReceipt, Error>?
    func catalog(authority: AdminMembershipAuthority) async throws -> AdminRoleGrantCatalog { roles }
    nonisolated func accessReviewSnapshot() async throws -> AdminAccessReviewSnapshot {
        try await MainActor.run {
            if self.readFails { throw AdminAccessReviewError.unavailable }
            return self.access
        }
    }
    func execute(_ command: AdminRoleGrantCommand, authority: AdminMembershipAuthority) async throws -> AdminRoleGrantReceipt {
        commands.append(command)
        if hold { return try await withCheckedThrowingContinuation { continuation = $0 } }
        if let error { throw error }
        access = grantSnapshot(assigned: command.action == .assign, version: command.version + 1)
        if unlimitedAssignment && command.action == .assign { return try unlimitedRoleReceipt(command) }
        return grantReceipt(command)
    }
}
@MainActor
private final class RoleGrantJournalStub: AdminRoleGrantJournaling {
    var value: AdminRoleGrantRecord?
    var archived: [AdminRoleGrantRecord] = []
    var failSave = false
    var locked = false
    func load(actor: AdminMembershipActor, membershipId: String) throws -> AdminRoleGrantRecord? { value }
    func save(_ record: AdminRoleGrantRecord) throws {
        if failSave { throw AdminRoleGrantError.invalidContract }
        value = record
    }
    func archive(_ record: AdminRoleGrantRecord) throws { archived.append(record); value = nil }
    func acquire(actor: AdminMembershipActor, membershipId: String) -> Bool {
        guard !locked else { return false }; locked = true; return true
    }
    func release(actor: AdminMembershipActor, membershipId: String) { locked = false }
}

@MainActor
final class AdminRoleGrantViewModelTests: XCTestCase {
    private func model(_ repo: RoleGrantRepositoryStub, _ journal: RoleGrantJournalStub,
                       current: @escaping @MainActor () -> AdminMembershipAuthority? = { grantAuthority() }) -> AdminRoleGrantViewModel {
        AdminRoleGrantViewModel(repository: repo, reader: repo, membershipId: "member", authority: grantAuthority(),
            currentAuthority: current, journal: journal, now: grantNow)
    }
    func testPrepareShowsCanonicalPermissionsAndCancelNeverSends() async {
        let repo = RoleGrantRepositoryStub(), journal = RoleGrantJournalStub(), viewModel = model(RoleGrantRepositoryStub(), RoleGrantJournalStub())
        await viewModel.refresh(); viewModel.prepare(role: grantRole(), reason: nil); XCTAssertNil(viewModel.confirmation)
        let subject = model(repo, journal); await subject.refresh(); subject.prepare(role: grantRole(), reason: .accessReview)
        XCTAssertEqual(subject.confirmation?.permissions.first?.label, "Consultar producción")
        subject.cancelConfirmation(); await subject.confirm()
        XCTAssertTrue(repo.commands.isEmpty); XCTAssertNil(journal.value)
    }
    func testLostResponseRetriesSameFrozenKeyHashVersionAndRole() async throws {
        let repo = RoleGrantRepositoryStub(), journal = RoleGrantJournalStub(); repo.error = .unconfirmed
        let subject = model(repo, journal); await subject.refresh(); subject.prepare(role: grantRole(), reason: .staffChange)
        await subject.confirm(); let original = try XCTUnwrap(journal.value?.command)
        repo.roles = AdminRoleGrantCatalog(schemaVersion: 1, scope: "ORGANIZATION", roles: [grantRole(hash: String(repeating: "b", count: 64))])
        await subject.refresh(); subject.prepare(role: repo.roles.roles[0], reason: .securityIncident); XCTAssertNil(subject.confirmation)
        repo.error = nil; await subject.retry()
        XCTAssertEqual(repo.commands, [original, original]); XCTAssertNotNil(journal.value?.receipt)
        await subject.retry(); XCTAssertEqual(repo.commands.count, 2)
    }
    func testDurableIntentMustBeSavedBeforeNetworkDispatch() async {
        let repo = RoleGrantRepositoryStub(), journal = RoleGrantJournalStub(); journal.failSave = true
        let subject = model(repo, journal); await subject.refresh(); subject.prepare(role: grantRole(), reason: .accessReview)
        await subject.confirm(); XCTAssertTrue(repo.commands.isEmpty); XCTAssertTrue(subject.storageBlocked)
    }
    func testDuplicateConfirmationCannotDispatchWhileReceiptIsPending() async throws {
        let repo = RoleGrantRepositoryStub(), journal = RoleGrantJournalStub(); repo.hold = true
        let subject = model(repo, journal); await subject.refresh(); subject.prepare(role: grantRole(), reason: .accessReview)
        let task = Task { await subject.confirm() }
        for _ in 0..<100 where repo.continuation == nil { await Task.yield() }
        XCTAssertNotNil(repo.continuation); XCTAssertNotNil(journal.value)
        await subject.confirm(); await subject.retry(); XCTAssertEqual(repo.commands.count, 1)
        repo.continuation?.resume(returning: grantReceipt(try XCTUnwrap(journal.value?.command))); await task.value
    }
    func testContextChangeInvalidatesPreparedConfirmationWithoutDispatch() async {
        var current: AdminMembershipAuthority? = grantAuthority()
        let repo = RoleGrantRepositoryStub(), journal = RoleGrantJournalStub()
        let viewModel = model(repo, journal, current: { current })
        await viewModel.refresh(); viewModel.prepare(role: grantRole(), reason: .accessReview)
        current = nil; viewModel.invalidateContext(); await viewModel.confirm()
        XCTAssertTrue(repo.commands.isEmpty); XCTAssertNil(viewModel.snapshot); XCTAssertNil(viewModel.confirmation)
    }
    func testLateReceiptRemainsDurableButCannotShowInReplacementContext() async throws {
        var current: AdminMembershipAuthority? = grantAuthority()
        let repo = RoleGrantRepositoryStub(), journal = RoleGrantJournalStub(); repo.hold = true
        let subject = model(repo, journal, current: { current }); await subject.refresh(); subject.prepare(role: grantRole(), reason: .accessReview)
        let task = Task { await subject.confirm() }
        for _ in 0..<100 where repo.continuation == nil { await Task.yield() }
        current = nil
        repo.continuation?.resume(returning: grantReceipt(try XCTUnwrap(journal.value?.command))); await task.value
        XCTAssertNotNil(journal.value?.receipt); XCTAssertNil(subject.snapshot); XCTAssertNil(subject.catalog); XCTAssertFalse(subject.canArchive)
    }
    func testConflictPreservesIntentAndFreshReadDoesNotInventSuccess() async {
        let repo = RoleGrantRepositoryStub(), journal = RoleGrantJournalStub(); repo.error = .segregation
        let subject = model(repo, journal); await subject.refresh(); subject.prepare(role: grantRole(), reason: .accessReview)
        await subject.confirm(); XCTAssertEqual(subject.message, AdminRoleGrantError.segregation.localizedDescription)
        XCTAssertFalse(subject.canArchive); await subject.refresh(); XCTAssertTrue(subject.canArchive)
        XCTAssertNil(subject.record?.receipt); subject.archiveTracking()
        XCTAssertNil(subject.record); XCTAssertEqual(journal.archived.count, 1); XCTAssertNil(journal.archived[0].receipt)
    }
    func testRefreshFailureBlocksArchivingAndRecoveredAttemptCanRetry() async {
        let repo = RoleGrantRepositoryStub(), journal = RoleGrantJournalStub(); journal.value = AdminRoleGrantRecord(command: grantCommand(), receipt: nil)
        let subject = model(repo, journal); repo.readFails = true; await subject.refresh()
        XCTAssertFalse(subject.canArchive); XCTAssertTrue(subject.canRetry); subject.archiveTracking(); XCTAssertNotNil(journal.value)
        repo.readFails = false; await subject.retry(); XCTAssertNotNil(subject.record?.receipt)
    }
    func testChangedCatalogInvalidatesSelectionBeforeConfirmation() async {
        let repo = RoleGrantRepositoryStub(), journal = RoleGrantJournalStub()
        let viewModel = model(repo, journal); await viewModel.refresh(); viewModel.prepare(role: grantRole(), reason: .accessReview)
        repo.roles = AdminRoleGrantCatalog(schemaVersion: 1, scope: "ORGANIZATION", roles: [grantRole(hash: String(repeating: "b", count: 64))])
        await viewModel.refresh(); await viewModel.confirm(); XCTAssertNil(viewModel.confirmation); XCTAssertTrue(repo.commands.isEmpty)
    }
}


extension AdminRoleGrantViewModelTests {
    func testUnlimitedReceiptConfirmsAndPersistsWithoutAnUncertainRetry() async throws {
        let repo = RoleGrantRepositoryStub(), journal = RoleGrantJournalStub()
        repo.unlimitedAssignment = true
        let subject = model(repo, journal)
        await subject.refresh()
        subject.prepare(role: grantRole(), reason: .accessReview)
        await subject.confirm()
        XCTAssertEqual(subject.message, "Operación confirmada. El recibo quedó guardado.")
        XCTAssertNotNil(subject.record?.receipt)
        XCTAssertNil(subject.record?.receipt?.validUntil)
        XCTAssertEqual(subject.record, journal.value)
        XCTAssertFalse(subject.canRetry)
        await subject.retry()
        XCTAssertEqual(repo.commands.count, 1)
        XCTAssertTrue(subject.canArchive)
        subject.archiveTracking()
        XCTAssertEqual(journal.archived.count, 1)
        XCTAssertNotNil(journal.archived.first?.receipt)
    }
}
