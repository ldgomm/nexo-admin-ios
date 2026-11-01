import Combine
import Foundation

@MainActor
final class AdminInvitationIssueViewModel: ObservableObject {
    @Published var email = ""
    @Published var emailConfirmation = ""
    @Published private(set) var isBusy = false
    @Published private(set) var draft: AdminOnboardingDraft?
    @Published private(set) var receipt: AdminOnboardingIssueReceipt?
    @Published private(set) var message: String?
    @Published private(set) var invalidated = false
    private let repository: any AdminOnboardingRepository
    private let authority: AdminMembershipAuthority
    private let currentAuthority: () -> AdminMembershipAuthority?
    private var generation = UUID()
    init(repository: any AdminOnboardingRepository, authority: AdminMembershipAuthority,
         currentAuthority: @escaping () -> AdminMembershipAuthority?) {
        self.repository = repository; self.authority = authority; self.currentAuthority = currentAuthority
    }
    var organization: String { authority.actor.organizationId }
    var contextIsCurrent: Bool { currentAuthority() == authority }
    var canSubmit: Bool {
        guard !invalidated, !isBusy, receipt == nil, currentAuthority() == authority,
              AdminOnboardingContract.permits(authority) else { return false }
        if let draft { return (try? draft.validate()) != nil }
        guard let normalized = try? AdminOnboardingContract.email(email),
              let confirmation = try? AdminOnboardingContract.email(emailConfirmation) else { return false }
        return normalized == confirmation
    }
    func submit() async {
        guard canSubmit else { return }
        let run = generation
        isBusy = true; message = nil
        defer { if generation == run { isBusy = false } }
        do {
            if draft == nil { draft = try AdminOnboardingDraft.create(email: email) }
            guard let intent = draft else { throw AdminOnboardingError.invalidInput }
            let response = try await repository.issue(intent, authority: authority)
            guard generation == run else { return }
            guard currentAuthority() == authority else { invalidate(); return }
            try response.validate(organization: authority.actor.organizationId)
            receipt = response
        } catch {
            guard generation == run else { return }
            guard currentAuthority() == authority else { invalidate(); return }
            message = (error as? AdminOnboardingError)?.errorDescription ?? AdminOnboardingError.unavailable.errorDescription
        }
    }
    func activationCode() throws -> String {
        guard !invalidated, currentAuthority() == authority, let receipt, let draft else {
            throw AdminOnboardingError.contextChanged
        }
        try receipt.validate(organization: authority.actor.organizationId)
        return try AdminOnboardingProof(organizationUuid: receipt.organizationUuid, invitationId: receipt.invitationId,
            membershipId: receipt.membershipId, email: draft.email, activationToken: draft.activationToken,
            expiresAt: receipt.expiresAt).code()
    }
    func invalidate() {
        generation = UUID(); draft = nil; receipt = nil; email = ""; emailConfirmation = ""
        isBusy = false; invalidated = true; message = AdminOnboardingError.contextChanged.errorDescription
    }
}

@MainActor
final class AdminInvitationActivationViewModel: ObservableObject {
    @Published var code = ""
    @Published var password = ""
    @Published var confirmation = ""
    @Published private(set) var isBusy = false
    @Published private(set) var succeeded = false
    @Published private(set) var attempted = false
    @Published private(set) var message: String?
    private let repository: any AdminOnboardingRepository
    private var generation = UUID()
    private var invalidated = false
    init(repository: any AdminOnboardingRepository) { self.repository = repository }
    var recipient: String? { (try? AdminOnboardingProof.parse(code))?.email }
    var canSubmit: Bool {
        !invalidated && !isBusy && !succeeded && (try? AdminOnboardingProof.parse(code)) != nil
            && AdminOnboardingContract.validPassword(password) && password == confirmation
    }
    func submit() async {
        guard canSubmit else { return }
        let run = generation
        isBusy = true; message = nil; attempted = true
        defer { if generation == run { isBusy = false } }
        do {
            let proof = try AdminOnboardingProof.parse(code)
            let response = try await repository.activate(proof, password: password)
            guard generation == run else { return }
            try response.validate(proof: proof)
            succeeded = true; code = ""; password = ""; confirmation = ""
        } catch {
            guard generation == run else { return }
            message = (error as? AdminOnboardingError)?.errorDescription ?? AdminOnboardingError.unavailable.errorDescription
        }
    }
    func invalidate() {
        generation = UUID(); invalidated = true; isBusy = false
        code = ""; password = ""; confirmation = ""; message = nil
    }
}
