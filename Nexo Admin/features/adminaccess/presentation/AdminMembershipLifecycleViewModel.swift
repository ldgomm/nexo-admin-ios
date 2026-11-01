//
//  AdminMembershipLifecycleViewModel.swift
//  Nexo Admin
//
//  Created by José Ruiz on 9/9/26.
//

import Combine
import Foundation

@MainActor
final class AdminMembershipLifecycleViewModel: ObservableObject {
    @Published private(set) var snapshot: AdminAccessReviewSnapshot?
    @Published private(set) var confirmation: AdminMembershipCommand?
    @Published private(set) var record: AdminMembershipCommandRecord?
    @Published private(set) var busy = false
    @Published private(set) var message: String?
    @Published private(set) var storageBlocked = false
    @Published private(set) var refreshedAfterAttempt = false
    let membershipId: String
    let authority: AdminMembershipAuthority
    private let repository: any AdminMembershipLifecycleRepository
    private let journal: any AdminMembershipCommandJournaling
    private let currentAuthority: @MainActor () -> AdminMembershipAuthority?
    private let now: () -> Date

    init(repository: any AdminMembershipLifecycleRepository, membershipId: String,
         authority: AdminMembershipAuthority,
         currentAuthority: @escaping @MainActor () -> AdminMembershipAuthority?,
         journal: any AdminMembershipCommandJournaling, now: @escaping () -> Date = Date.init) {
        self.repository = repository
        self.membershipId = membershipId
        self.authority = authority
        self.currentAuthority = currentAuthority
        self.journal = journal
        self.now = now
        recover()
    }

    var contextIsCurrent: Bool { currentAuthority() == authority }
    var member: AdminAccessReviewMembership? { snapshot?.memberships.first { $0.id == membershipId } }
    var canRetry: Bool {
        guard let record else { return false }
        return contextIsCurrent && !busy && !storageBlocked && record.receipt == nil
            && authority.canSend(record.command.action) && record.command.canRetry(at: now())
    }
    var canArchive: Bool { contextIsCurrent && !busy && !storageBlocked && record != nil && refreshedAfterAttempt }

    func canOffer(_ action: AdminMembershipAction) -> Bool {
        guard contextIsCurrent, !busy, !storageBlocked, record == nil,
              let snapshot, let member else { return false }
        return AdminMembershipCommandPolicy.canOffer(action, member: member, snapshot: snapshot, authority: authority)
    }

    private func recover() {
        do {
            record = try journal.load(actor: authority.actor, membershipId: membershipId)
        } catch { blockStorage() }
    }

    private func blockStorage() {
        storageBlocked = true
        confirmation = nil
        message = "No se pudo conservar o recuperar el seguimiento de la operación. No envíes otra operación hasta recuperar ese registro."
    }

    func invalidateContext() {
        confirmation = nil
        snapshot = nil
        message = APICommandError.contextChanged.localizedDescription
    }

    func cancelConfirmation() { confirmation = nil }

    func prepare(_ action: AdminMembershipAction, reason: AdminMembershipReason?) {
        confirmation = nil
        guard canOffer(action), let member else { return }
        guard let reason else { message = "Selecciona un motivo antes de continuar."; return }
        confirmation = AdminMembershipCommand(
            id: UUID().uuidString.lowercased(), actor: authority.actor,
            membershipId: member.id, userId: member.userId, previousStatus: member.status,
            version: member.version, action: action, reason: reason, createdAt: now()
        )
        message = nil
    }

    func refresh() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        await readSnapshot()
    }

    private func readSnapshot() async {
        snapshot = nil
        confirmation = nil
        refreshedAfterAttempt = false
        guard contextIsCurrent, AdminAccessReviewPolicy.canRead(authority.permissions) else {
            invalidateContext(); return
        }
        do {
            let value = try await repository.accessReviewSnapshot()
            try Task.checkCancellation()
            guard contextIsCurrent else { invalidateContext(); return }
            try value.validate(organizationId: authority.actor.organizationId)
            snapshot = value
            refreshedAfterAttempt = record != nil
        } catch {
            if !contextIsCurrent { invalidateContext(); return }
            if record == nil {
                message = "No se pudo actualizar el acceso. Vuelve a consultar antes de continuar."
            } else {
                message = record?.receipt == nil
                    ? "No se pudo actualizar el acceso. El resultado pendiente no se ha confirmado."
                    : "La operación está confirmada; falta actualizar los datos del acceso."
            }
        }
    }

    func confirm() async {
        guard let intent = confirmation, canOffer(intent.action),
              member?.version == intent.version, member?.status == intent.previousStatus else {
            confirmation = nil; return
        }
        confirmation = nil
        await execute(intent, retry: false)
    }

    func retry() async {
        guard canRetry, let record else { return }
        await execute(record.command, retry: true)
    }

    private func execute(_ intent: AdminMembershipCommand, retry: Bool) async {
        guard !busy, contextIsCurrent, authority.actor == intent.actor,
              authority.canSend(intent.action), intent.canRetry(at: now()),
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
            let pending = AdminMembershipCommandRecord(command: intent, receipt: nil)
            try journal.save(pending) // Must be durable before the first byte can be sent.
            record = pending
        } catch { blockStorage(); return }

        snapshot = nil
        message = nil
        do {
            let receipt = try await repository.executeMembershipCommand(intent, context: authority.transport)
            try receipt.validate(command: intent)
            let confirmed = AdminMembershipCommandRecord(command: intent, receipt: receipt)
            do { try journal.save(confirmed) } catch { blockStorage(); return }
            record = confirmed
            guard contextIsCurrent else { invalidateContext(); return }
            message = "Operación confirmada."
            await readSnapshot()
        } catch {
            guard contextIsCurrent else { invalidateContext(); return }
            if let commandError = error as? APICommandError {
                message = commandError.localizedDescription
            } else if let appError = error as? AppError, appError == .unauthorized || appError == .missingSession {
                message = "La sesión dejó de ser válida. Inicia sesión para consultar el estado del intento."
            } else {
                message = "El resultado no está confirmado. Consulta el estado o reintenta la misma operación."
            }
        }
    }

    // Only an explicit confirmation after a new authoritative read can finish tracking.
    // Archiving an uncertain intent is never labelled as command success.
    func archiveTracking() {
        guard canArchive, let record,
              journal.acquire(actor: authority.actor, membershipId: membershipId) else { return }
        defer { journal.release(actor: authority.actor, membershipId: membershipId) }
        do {
            try journal.archive(record)
            self.record = nil
            message = record.receipt == nil ? "Seguimiento archivado con resultado sin confirmar." : "Recibo guardado."
        } catch { blockStorage() }
    }
}
