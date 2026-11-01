import Foundation
import XCTest
@testable import Nexo_Admin

@MainActor
private final class ScopeGrantRepositoryStub: AdminScopedRoleGrantRepository, AdminAccessReviewReading {
    var commands: [AdminScopeCommand] = []
    var roles = AdminRoleGrantCatalog(schemaVersion: 1, scope: "ORGANIZATION", roles: [grantRole()])
    var access = grantSnapshot()
    var scopes = scopeSnapshot()
    var error: AdminRoleGrantError?
    var readFails = false
    var hold = false
    var holdRead = false
    var continuation: CheckedContinuation<AdminScopeReceipt, Error>?
    var readContinuation: CheckedContinuation<AdminScopeSnapshot, Error>?
    func catalog(authority: AdminMembershipAuthority) async throws -> AdminRoleGrantCatalog { roles }
    nonisolated func accessReviewSnapshot() async throws -> AdminAccessReviewSnapshot { await MainActor.run { self.access } }
    func scopedSnapshot(membershipId: String, authority: AdminMembershipAuthority) async throws -> AdminScopeSnapshot {
        if holdRead { return try await withCheckedThrowingContinuation { readContinuation = $0 } }
        if readFails { throw AdminRoleGrantError.notFound }
        return scopes
    }
    func execute(_ command: AdminRoleGrantCommand, authority: AdminMembershipAuthority) async throws -> AdminRoleGrantReceipt {
        XCTFail("Scoped UI must never dispatch the organization-wide command"); throw AdminRoleGrantError.invalidRequest
    }
    func executeScoped(_ command: AdminScopeCommand, authority: AdminMembershipAuthority) async throws -> AdminScopeReceipt {
        commands.append(command)
        if hold { return try await withCheckedThrowingContinuation { continuation = $0 } }
        if let error { throw error }
        access = grantSnapshot(assigned: command.action == .assign, version: command.version + 1)
        scopes = scopeSnapshot(version: command.version + 1)
        return scopeReceipt(command)
    }
}
@MainActor
private final class ScopeJournalStub: AdminScopeJournaling {
    var value: AdminScopeRecord?
    var archived: [AdminScopeRecord] = []
    var failSave = false
    var locked = false
    func load(actor: AdminMembershipActor, membershipId: String) throws -> AdminScopeRecord? { value }
    func save(_ record: AdminScopeRecord) throws {
        if failSave { throw AdminRoleGrantError.invalidContract }; value = record
    }
    func archive(_ record: AdminScopeRecord) throws { archived.append(record); value = nil }
    func acquire(actor: AdminMembershipActor, membershipId: String) -> Bool {
        guard !locked else { return false }; locked = true; return true
    }
    func release(actor: AdminMembershipActor, membershipId: String) { locked = false }
}

@MainActor
final class AdminScopeGrantViewModelTests: XCTestCase {
    private func model(_ repo: ScopeGrantRepositoryStub, _ journal: ScopeJournalStub,
                       current: @escaping @MainActor () -> AdminMembershipAuthority? = { scopeAuthority() }) -> AdminScopeGrantViewModel {
        AdminScopeGrantViewModel(repository: repo, reader: repo, membershipId: "member", authority: scopeAuthority(),
            currentAuthority: current, journal: journal, now: grantNow)
    }
    private func prepare(_ model: AdminScopeGrantViewModel) {
        model.prepareAssign(role: grantRole(), locationId: scopeLocation().id, resource: "", field: "",
            validUntil: grantNow().addingTimeInterval(3600), reason: .accessReview)
    }
    func testUnavailableReadAndVersionMismatchDisableAllMutations() async {
        let repo = ScopeGrantRepositoryStub(), journal = ScopeJournalStub(), viewModel = model(ScopeGrantRepositoryStub(), ScopeJournalStub())
        await viewModel.refresh(); XCTAssertNotNil(viewModel.scopes)
        let subject = model(repo, journal); repo.readFails = true; await subject.refresh(); prepare(subject); await subject.confirm()
        XCTAssertNil(subject.scopes); XCTAssertTrue(repo.commands.isEmpty)
        repo.readFails = false; repo.scopes = scopeSnapshot(version: 9); await subject.refresh(); prepare(subject)
        XCTAssertNil(subject.confirmation); XCTAssertNil(subject.snapshot)
    }
    func testServerCapabilityAndSelfChangeBlockConfirmation() async {
        let repo = ScopeGrantRepositoryStub(), journal = ScopeJournalStub(), subject = model(ScopeGrantRepositoryStub(), ScopeJournalStub())
        await subject.refresh(); prepare(subject); XCTAssertNotNil(subject.confirmation)
        let viewModel = model(repo, journal); repo.scopes = scopeSnapshot(canAssign: false); await viewModel.refresh(); prepare(viewModel)
        XCTAssertNil(viewModel.confirmation)
        repo.scopes = scopeSnapshot(); repo.access = grantSnapshot(user: "actor"); await viewModel.refresh(); prepare(viewModel)
        XCTAssertNil(viewModel.confirmation); XCTAssertTrue(repo.commands.isEmpty)
    }
    func testRevocationUsesSelectedServerGrantAndCancelDoesNotSend() async throws {
        let repo = ScopeGrantRepositoryStub(), journal = ScopeJournalStub(); repo.access = grantSnapshot(assigned: true); repo.scopes = scopeSnapshot(grants: [scopeGrant()])
        let subject = model(repo, journal); await subject.refresh(); subject.prepareRevoke(scopeGrant(), reason: .securityIncident)
        XCTAssertEqual(subject.confirmation?.grant?.id, scopeGrant().id); XCTAssertTrue(subject.confirmation?.policy.isEmpty == true)
        subject.cancelConfirmation(); await subject.confirm(); XCTAssertTrue(repo.commands.isEmpty)
        subject.prepareRevoke(scopeGrant(), reason: .securityIncident); await subject.confirm()
        XCTAssertEqual(repo.commands.count, 1); XCTAssertEqual(repo.commands[0].grant, scopeGrant()); XCTAssertNotNil(journal.value?.receipt)
    }
    func testUnlinkedGrantHistoryCannotBeOfferedForRevocation() async {
        let repo = ScopeGrantRepositoryStub(), journal = ScopeJournalStub(); repo.scopes = scopeSnapshot(grants: [scopeGrant()])
        let subject = model(repo, journal); await subject.refresh(); subject.prepareRevoke(scopeGrant(), reason: .accessReview)
        XCTAssertNil(subject.scopes); XCTAssertNil(subject.confirmation); XCTAssertTrue(repo.commands.isEmpty)
    }
    func testLostResponseRetriesExactlyTheFrozenScopeExpiryAndKey() async throws {
        let repo = ScopeGrantRepositoryStub(), journal = ScopeJournalStub(); repo.error = .unconfirmed
        let subject = model(repo, journal); await subject.refresh(); prepare(subject); await subject.confirm()
        let original = try XCTUnwrap(journal.value?.command); XCTAssertNil(journal.value?.receipt)
        await subject.refresh(); prepare(subject); XCTAssertNil(subject.confirmation)
        repo.error = nil; await subject.retry(); XCTAssertEqual(repo.commands, [original, original]); XCTAssertNotNil(journal.value?.receipt)
        await subject.retry(); XCTAssertEqual(repo.commands.count, 2)
    }
    func testDurableIntentMustPrecedeAnyRequest() async {
        let repo = ScopeGrantRepositoryStub(), journal = ScopeJournalStub(); journal.failSave = true
        let subject = model(repo, journal); await subject.refresh(); prepare(subject); await subject.confirm()
        XCTAssertTrue(repo.commands.isEmpty); XCTAssertTrue(subject.storageBlocked)
    }
    func testDoubleTapCannotDispatchAnotherCommand() async throws {
        let repo = ScopeGrantRepositoryStub(), journal = ScopeJournalStub(); repo.hold = true
        let subject = model(repo, journal); await subject.refresh(); prepare(subject)
        let task = Task { await subject.confirm() }
        for _ in 0..<100 where repo.continuation == nil { await Task.yield() }
        await subject.confirm(); await subject.retry(); XCTAssertEqual(repo.commands.count, 1)
        repo.continuation?.resume(returning: scopeReceipt(try XCTUnwrap(journal.value?.command))); await task.value
        XCTAssertNotNil(journal.value?.receipt)
    }
    func testContextChangePreservesLateReceiptWithoutRestoringVisibleData() async throws {
        var current: AdminMembershipAuthority? = scopeAuthority()
        let repo = ScopeGrantRepositoryStub(), journal = ScopeJournalStub(); repo.hold = true
        let subject = model(repo, journal, current: { current }); await subject.refresh(); prepare(subject)
        let task = Task { await subject.confirm() }
        for _ in 0..<100 where repo.continuation == nil { await Task.yield() }
        current = nil; subject.invalidateContext()
        repo.continuation?.resume(returning: scopeReceipt(try XCTUnwrap(journal.value?.command))); await task.value
        XCTAssertNotNil(journal.value?.receipt); XCTAssertNil(subject.snapshot); XCTAssertNil(subject.scopes); XCTAssertFalse(subject.canArchive)
    }
    func testBackgroundConcealmentRejectsLateReadEvenWithSameSession() async {
        let held = ScopeGrantRepositoryStub(); held.holdRead = true
        let visible = model(held, ScopeJournalStub()); let read = Task { await visible.refresh() }
        for _ in 0..<100 where held.readContinuation == nil { await Task.yield() }
        visible.conceal(); held.readContinuation?.resume(returning: scopeSnapshot()); await read.value
        XCTAssertNil(visible.scopes); XCTAssertNil(visible.snapshot)
    }
    func testConflictReadAndArchiveNeverInventAReceipt() async {
        let repo = ScopeGrantRepositoryStub(), journal = ScopeJournalStub(); repo.error = .segregation
        let subject = model(repo, journal); await subject.refresh(); prepare(subject); await subject.confirm()
        XCTAssertEqual(subject.message, AdminRoleGrantError.segregation.localizedDescription); XCTAssertFalse(subject.canArchive)
        await subject.refresh(); XCTAssertTrue(subject.canArchive); XCTAssertNil(subject.record?.receipt)
        subject.archiveTracking(); XCTAssertNil(subject.record); XCTAssertEqual(journal.archived.count, 1); XCTAssertNil(journal.archived[0].receipt)
    }
}
