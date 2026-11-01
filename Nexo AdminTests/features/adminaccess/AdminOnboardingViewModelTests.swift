import Foundation
import XCTest
@testable import Nexo_Admin

@MainActor
private final class OnboardingRepositoryStub: AdminOnboardingRepository {
    var drafts: [AdminOnboardingDraft] = []
    var activationCount = 0
    var failIssue = false
    var failActivation = false
    var holdIssue = false
    var holdActivation = false
    var issueContinuation: CheckedContinuation<AdminOnboardingIssueReceipt, Error>?
    var activationContinuation: CheckedContinuation<AdminOnboardingActivationReceipt, Error>?
    var lastProof: AdminOnboardingProof?
    func issue(_ draft: AdminOnboardingDraft, authority: AdminMembershipAuthority) async throws -> AdminOnboardingIssueReceipt {
        drafts.append(draft)
        if holdIssue { return try await withCheckedThrowingContinuation { issueContinuation = $0 } }
        if failIssue { throw AdminOnboardingError.unavailable }
        return onboardingIssueReceipt()
    }
    func activate(_ proof: AdminOnboardingProof, password: String) async throws -> AdminOnboardingActivationReceipt {
        activationCount += 1; lastProof = proof
        if holdActivation { return try await withCheckedThrowingContinuation { activationContinuation = $0 } }
        if failActivation { throw AdminOnboardingError.rejected(401) }
        return onboardingActivationReceipt(proof)
    }
}
@MainActor
final class AdminOnboardingViewModelTests: XCTestCase {
    private func issuer(_ repository: OnboardingRepositoryStub) -> AdminInvitationIssueViewModel {
        let model = AdminInvitationIssueViewModel(repository: repository, authority: onboardingAuthority(), currentAuthority: { onboardingAuthority() })
        model.email = "invite@example.invalid"; model.emailConfirmation = model.email
        return model
    }
    private func activation(_ repository: OnboardingRepositoryStub) throws -> AdminInvitationActivationViewModel {
        let model = AdminInvitationActivationViewModel(repository: repository)
        model.code = try onboardingProof().code()
        model.password = String(repeating: "p", count: 20); model.confirmation = model.password
        return model
    }
    func testInvalidOrUnconfirmedRecipientNeverSends() async {
        let repo = OnboardingRepositoryStub(), model = issuer(OnboardingRepositoryStub())
        model.emailConfirmation = "other@example.invalid"
        await model.submit(); XCTAssertNil(model.draft)
        let forbidden = AdminInvitationIssueViewModel(repository: repo, authority: onboardingAuthority(["admin.full_access"]),
            currentAuthority: { onboardingAuthority(["admin.full_access"]) })
        forbidden.email = "invite@example.invalid"; forbidden.emailConfirmation = forbidden.email
        await forbidden.submit(); XCTAssertEqual(repo.drafts.count, 0)
    }
    func testUnknownOutcomeRetryPreservesKeyTokenAndRecipient() async {
        let repo = OnboardingRepositoryStub(); repo.failIssue = true
        let model = issuer(repo)
        await model.submit(); model.email = "changed@example.invalid"
        repo.failIssue = false; await model.submit()
        XCTAssertEqual(repo.drafts.count, 2); XCTAssertEqual(repo.drafts[0], repo.drafts[1])
        XCTAssertEqual(repo.drafts[1].email, "invite@example.invalid")
        XCTAssertNotNil(model.receipt); XCTAssertNotNil(try? model.activationCode())
        await model.submit(); XCTAssertEqual(repo.drafts.count, 2)
    }
    func testDuplicateTapCannotDispatchWhileIssuanceIsInFlight() async {
        let repo = OnboardingRepositoryStub(); repo.holdIssue = true; let model = issuer(repo)
        let task = Task { await model.submit() }
        for _ in 0..<100 where repo.issueContinuation == nil { await Task.yield() }
        XCTAssertNotNil(repo.issueContinuation)
        await model.submit(); XCTAssertEqual(repo.drafts.count, 1)
        repo.issueContinuation?.resume(returning: onboardingIssueReceipt()); await task.value
    }
    func testChangedAuthorityDiscardsLateReceiptAndSecret() async {
        let repo = OnboardingRepositoryStub(); repo.holdIssue = true
        var current: AdminMembershipAuthority? = onboardingAuthority()
        let model = AdminInvitationIssueViewModel(repository: repo, authority: onboardingAuthority(), currentAuthority: { current })
        model.email = "invite@example.invalid"; model.emailConfirmation = model.email
        let task = Task { await model.submit() }
        for _ in 0..<100 where repo.issueContinuation == nil { await Task.yield() }
        current = nil
        repo.issueContinuation?.resume(returning: onboardingIssueReceipt()); await task.value
        XCTAssertNil(model.receipt); XCTAssertNil(model.draft); XCTAssertFalse(model.canSubmit)
        XCTAssertThrowsError(try model.activationCode())
    }
    func testDismissalDiscardsLateIssuanceResponse() async {
        let repo = OnboardingRepositoryStub(); repo.holdIssue = true; let model = issuer(repo)
        let task = Task { await model.submit() }
        for _ in 0..<100 where repo.issueContinuation == nil { await Task.yield() }
        model.invalidate(); repo.issueContinuation?.resume(returning: onboardingIssueReceipt()); await task.value
        XCTAssertNil(model.draft); XCTAssertNil(model.receipt); XCTAssertFalse(model.isBusy)
    }
    func testActivationSuccessClearsProofAndPasswordWithoutSecondDispatch() async throws {
        let repo = OnboardingRepositoryStub(), model = try activation(OnboardingRepositoryStub())
        await model.submit()
        XCTAssertTrue(model.succeeded); XCTAssertEqual(model.code, ""); XCTAssertEqual(model.password, ""); XCTAssertEqual(model.confirmation, "")
        let counted = try activation(repo); await counted.submit(); await counted.submit()
        XCTAssertEqual(repo.activationCount, 1)
    }
    func testProofRejectionNeverClaimsActivatedAndAllowsCorrection() async throws {
        let repo = OnboardingRepositoryStub(); repo.failActivation = true; let model = try activation(repo)
        await model.submit()
        XCTAssertFalse(model.succeeded); XCTAssertNotNil(model.message); XCTAssertTrue(model.canSubmit)
        model.confirmation = "different"; await model.submit(); XCTAssertEqual(repo.activationCount, 1)
    }
    func testDismissalDropsLateActivationAndSensitiveFields() async throws {
        let repo = OnboardingRepositoryStub(); repo.holdActivation = true; let model = try activation(repo)
        let task = Task { await model.submit() }
        for _ in 0..<100 where repo.activationContinuation == nil { await Task.yield() }
        await model.submit(); XCTAssertEqual(repo.activationCount, 1)
        model.invalidate()
        if let proof = repo.lastProof { repo.activationContinuation?.resume(returning: onboardingActivationReceipt(proof)) }
        await task.value
        XCTAssertFalse(model.succeeded); XCTAssertEqual(model.password, ""); XCTAssertEqual(model.code, "")
    }
}
