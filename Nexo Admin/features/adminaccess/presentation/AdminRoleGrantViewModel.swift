import Combine
import Foundation

@MainActor
final class AdminRoleGrantViewModel: ObservableObject {
    @Published private(set) var snapshot: AdminAccessReviewSnapshot?
    @Published private(set) var catalog: AdminRoleGrantCatalog?
    @Published private(set) var confirmation: AdminRoleGrantCommand?
    @Published private(set) var record: AdminRoleGrantRecord?
    @Published private(set) var busy = false
    @Published private(set) var message: String?
    @Published private(set) var storageBlocked = false
    @Published private(set) var refreshedAfterAttempt = false
    let authority: AdminMembershipAuthority
    let membershipId: String
    private let repository: any AdminRoleGrantRepository
    private let reader: any AdminAccessReviewReading
    private let journal: any AdminRoleGrantJournaling
    private let currentAuthority: @MainActor () -> AdminMembershipAuthority?
    private let now: () -> Date

    init(repository: any AdminRoleGrantRepository, reader: any AdminAccessReviewReading,
         membershipId: String, authority: AdminMembershipAuthority,
         currentAuthority: @escaping @MainActor () -> AdminMembershipAuthority?,
         journal: any AdminRoleGrantJournaling, now: @escaping () -> Date = Date.init) {
        self.repository = repository; self.reader = reader; self.membershipId = membershipId
        self.authority = authority; self.currentAuthority = currentAuthority; self.journal = journal; self.now = now
        recover()
    }
    var contextIsCurrent: Bool { currentAuthority() == authority }
    var member: AdminAccessReviewMembership? { snapshot?.memberships.first { $0.id == membershipId } }
    var canRetry: Bool {
        guard let record else { return false }
        return contextIsCurrent && !busy && !storageBlocked && record.receipt == nil
            && AdminRoleGrantPolicy.permits(authority, record.command.action) && record.command.canRetry(at: now())
    }
    var canArchive: Bool { contextIsCurrent && !busy && !storageBlocked && record != nil && refreshedAfterAttempt }
    func permissionLabel(_ code: String) -> String { snapshot?.permissions.first { $0.code == code }?.label ?? code }
    func unavailable(_ action: AdminRoleGrantAction, role: AdminRoleGrantRole) -> String? {
        guard contextIsCurrent, !busy, !storageBlocked, record == nil,
              let snapshot, let member, catalog?.roles.contains(role) == true else {
            return "Actualiza la consulta o termina el seguimiento pendiente."
        }
        return AdminRoleGrantPolicy.unavailable(action, role: role, member: member, snapshot: snapshot, authority: authority, at: now())
    }
    func action(for role: AdminRoleGrantRole) -> AdminRoleGrantAction {
        member?.roles.contains(where: { $0.roleId == role.roleId && AdminRoleGrantPolicy.notEnded($0.revokedAt, at: now()) }) == true ? .revoke : .assign
    }
    private func recover() {
        do { record = try journal.load(actor: authority.actor, membershipId: membershipId) }
        catch { blockStorage() }
    }
    private func blockStorage() {
        storageBlocked = true; confirmation = nil
        message = "No se pudo guardar o recuperar el seguimiento. La operación queda bloqueada hasta recuperar ese registro."
    }
    func invalidateContext() {
        snapshot = nil; catalog = nil; confirmation = nil
        message = AdminRoleGrantError.contextChanged.localizedDescription
    }
    func cancelConfirmation() { confirmation = nil }
    func prepare(role: AdminRoleGrantRole, reason: AdminRoleGrantReason?) {
        confirmation = nil
        let action = action(for: role)
        guard unavailable(action, role: role) == nil, let member else { return }
        guard let reason else { message = "Selecciona un motivo antes de continuar."; return }
        let intent = AdminRoleGrantCommand(id: UUID().uuidString.lowercased(), actor: authority.actor,
            membershipId: member.id, userId: member.userId, version: member.version, role: role,
            permissions: role.permissionCodes.map { AdminRoleGrantPermission(code: $0, label: permissionLabel($0)) },
            action: action, reason: reason, createdAt: now())
        do { try intent.validate(); confirmation = intent; message = nil }
        catch { message = AdminRoleGrantError.invalidRequest.localizedDescription }
    }
    func refresh() async {
        guard !busy else { return }
        busy = true; defer { busy = false }
        await read()
    }
    private func read() async {
        snapshot = nil; catalog = nil; confirmation = nil; refreshedAfterAttempt = false
        guard contextIsCurrent, AdminRoleGrantPolicy.canRead(authority) else { invalidateContext(); return }
        do {
            let access = try await reader.accessReviewSnapshot()
            try Task.checkCancellation()
            guard contextIsCurrent else { invalidateContext(); return }
            try access.validate(organizationId: authority.actor.organizationId)
            let roles = try await repository.catalog(authority: authority)
            try Task.checkCancellation()
            guard contextIsCurrent else { invalidateContext(); return }
            try roles.validate()
            snapshot = access; catalog = roles; refreshedAfterAttempt = record != nil
            if record == nil { message = nil }
        } catch {
            if !contextIsCurrent { invalidateContext(); return }
            message = "No se pudo actualizar la membresía y sus roles."
            if record != nil { message = "No se pudo actualizar la consulta. El seguimiento de la operación se conserva." }
        }
    }
    func confirm() async {
        guard let intent = confirmation, unavailable(intent.action, role: intent.role) == nil,
              member?.version == intent.version, member?.userId == intent.userId else { confirmation = nil; return }
        confirmation = nil
        await execute(intent, retry: false)
    }
    func retry() async {
        guard canRetry, let record else { return }
        await execute(record.command, retry: true)
    }
    private func execute(_ intent: AdminRoleGrantCommand, retry: Bool) async {
        guard contextIsCurrent, !busy, !storageBlocked, intent.actor == authority.actor,
              AdminRoleGrantPolicy.permits(authority, intent.action), intent.canRetry(at: now()),
              journal.acquire(actor: authority.actor, membershipId: membershipId) else { return }
        busy = true
        defer { busy = false; journal.release(actor: authority.actor, membershipId: membershipId) }
        refreshedAfterAttempt = false
        do {
            try intent.validate()
            let existing = try journal.load(actor: authority.actor, membershipId: membershipId)
            guard (retry ? (existing?.command == intent && existing?.receipt == nil) : existing == nil) else {
                recover(); message = "Ya existe un intento para esta membresía. Consulta su seguimiento."; return
            }
            let pending = AdminRoleGrantRecord(command: intent, receipt: nil)
            try journal.save(pending)
            record = pending
        } catch { blockStorage(); return }
        snapshot = nil; catalog = nil; message = nil
        do {
            let receipt = try await repository.execute(intent, authority: authority)
            try receipt.validate(command: intent)
            let confirmed = AdminRoleGrantRecord(command: intent, receipt: receipt)
            do { try journal.save(confirmed) } catch { blockStorage(); return }
            record = confirmed
            guard contextIsCurrent else { invalidateContext(); return }
            message = "Operación confirmada. El recibo quedó guardado."
            await read()
        } catch {
            guard contextIsCurrent else { invalidateContext(); return }
            message = (error as? AdminRoleGrantError ?? .unconfirmed).localizedDescription
        }
    }
    // A fresh read permits archiving, but never turns an uncertain attempt into a successful receipt.
    func archiveTracking() {
        guard canArchive, let record, journal.acquire(actor: authority.actor, membershipId: membershipId) else { return }
        defer { journal.release(actor: authority.actor, membershipId: membershipId) }
        do {
            try journal.archive(record); self.record = nil
            message = record.receipt == nil ? "Seguimiento guardado con resultado sin confirmar." : "Recibo guardado."
        } catch { blockStorage() }
    }
}
