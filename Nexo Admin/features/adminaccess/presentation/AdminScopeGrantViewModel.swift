import Combine
import Foundation

@MainActor
final class AdminScopeGrantViewModel: ObservableObject {
    @Published private(set) var snapshot: AdminAccessReviewSnapshot?
    @Published private(set) var scopes: AdminScopeSnapshot?
    @Published private(set) var catalog: AdminRoleGrantCatalog?
    @Published private(set) var confirmation: AdminScopeCommand?
    @Published private(set) var record: AdminScopeRecord?
    @Published private(set) var busy = false
    @Published private(set) var message: String?
    @Published private(set) var storageBlocked = false
    @Published private(set) var refreshedAfterAttempt = false
    let authority: AdminMembershipAuthority
    let membershipId: String
    private let repository: any AdminScopedRoleGrantRepository
    private let reader: any AdminAccessReviewReading
    private let journal: any AdminScopeJournaling
    private let currentAuthority: @MainActor () -> AdminMembershipAuthority?
    private var generation = 0
    private let now: () -> Date

    init(repository: any AdminScopedRoleGrantRepository, reader: any AdminAccessReviewReading,
         membershipId: String, authority: AdminMembershipAuthority,
         currentAuthority: @escaping @MainActor () -> AdminMembershipAuthority?,
         journal: any AdminScopeJournaling, now: @escaping () -> Date = Date.init) {
        self.repository = repository; self.reader = reader; self.membershipId = membershipId
        self.authority = authority; self.currentAuthority = currentAuthority; self.journal = journal; self.now = now
        recover()
    }
    var contextIsCurrent: Bool { currentAuthority() == authority }
    var member: AdminAccessReviewMembership? { snapshot?.memberships.first { $0.id == membershipId } }
    var canRetry: Bool {
        guard let record else { return false }
        return contextIsCurrent && !busy && !storageBlocked && record.receipt == nil
            && AdminScopePolicy.permits(authority, record.command.action) && record.command.canRetry(at: now())
    }
    var canArchive: Bool { contextIsCurrent && !busy && !storageBlocked && record != nil && refreshedAfterAttempt }
    func permissionLabel(_ code: String) -> String { snapshot?.permissions.first { $0.code == code }?.label ?? code }
    func unavailable(_ action: AdminRoleGrantAction, role: AdminRoleGrantRole) -> String? {
        guard contextIsCurrent, !busy, !storageBlocked, record == nil,
              let snapshot, let member, let scopes, scopes.membershipVersion == member.version, catalog?.roles.contains(role) == true else {
            return "Actualiza la consulta o termina el seguimiento pendiente."
        }
        guard AdminScopePolicy.permits(authority, action), (action == .assign ? scopes.canAssign : scopes.canRevoke) else { return "El servidor no habilita esta operación para tu acceso." }
        if action == .assign && role.permissionCodes.contains(where: AdminScopePolicy.alias) { return "El rol contiene permisos que no admiten esta delegación limitada." }
        return AdminRoleGrantPolicy.unavailable(action, role: role, member: member, snapshot: snapshot, authority: authority, at: now(), restricted: true)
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
        conceal()
        message = AdminRoleGrantError.contextChanged.localizedDescription
    }
    func conceal() {
        generation += 1; snapshot = nil; scopes = nil; catalog = nil; confirmation = nil; refreshedAfterAttempt = false
    }
    func cancelConfirmation() { confirmation = nil }
    private func base(role: AdminRoleGrantRole, action: AdminRoleGrantAction, reason: AdminRoleGrantReason) -> AdminRoleGrantCommand? {
        guard let member else { return nil }
        return AdminRoleGrantCommand(id: UUID().uuidString.lowercased(), actor: authority.actor,
            membershipId: member.id, userId: member.userId, version: member.version, role: role,
            permissions: role.permissionCodes.map { AdminRoleGrantPermission(code: $0, label: permissionLabel($0)) },
            action: action, reason: reason, createdAt: now())
    }
    func prepareAssign(role: AdminRoleGrantRole, locationId: String, resource: String, field: String,
                       validUntil: Date, reason: AdminRoleGrantReason?) {
        confirmation = nil
        guard unavailable(.assign, role: role) == nil, let snapshot, let member,
              let location = scopes?.locations.first(where: { $0.id == locationId }) else { return }
        guard let reason else { message = "Selecciona un motivo antes de continuar."; return }
        var policy = location.policy
        if !resource.isEmpty { policy.append(AdminScopeTerm(type: "RESOURCE", reference: resource)) }
        if !field.isEmpty { policy.append(AdminScopeTerm(type: "FIELD", reference: field)) }
        guard !AdminScopePolicy.missingHistoricalDimensions(policy, role: role, userId: member.userId, snapshot: snapshot) else {
            message = "El historial exige conservar dimensiones adicionales del alcance. Revisa el recurso y el campo antes de continuar."; return
        }
        guard let base = base(role: role, action: .assign, reason: reason) else { return }
        let formatter = ISO8601DateFormatter()
        let intent = AdminScopeCommand(base: base, policy: policy, validUntil: formatter.string(from: validUntil), location: location, grant: nil)
        do { try intent.validate(); confirmation = intent; message = nil }
        catch { message = "Revisa el recurso, el campo y el vencimiento. La vigencia debe ser futura y no superar 90 días." }
    }
    func prepareRevoke(_ grant: AdminScopeGrant, reason: AdminRoleGrantReason?) {
        confirmation = nil
        guard scopes?.grants.contains(grant) == true, grant.revokedAt == nil,
              let role = catalog?.roles.first(where: { $0.roleId == grant.roleId }), unavailable(.revoke, role: role) == nil else { return }
        guard let reason else { message = "Selecciona un motivo antes de continuar."; return }
        guard let base = base(role: role, action: .revoke, reason: reason) else { return }
        let intent = AdminScopeCommand(base: base, policy: [], validUntil: nil, location: nil, grant: grant)
        do { try intent.validate(); confirmation = intent; message = nil }
        catch { message = AdminRoleGrantError.invalidRequest.localizedDescription }
    }
    func refresh() async {
        guard !busy else { return }
        busy = true; defer { busy = false }
        await read()
    }
    private func read() async {
        snapshot = nil; scopes = nil; catalog = nil; confirmation = nil; refreshedAfterAttempt = false
        let readGeneration = generation
        guard contextIsCurrent, AdminScopePolicy.canRead(authority) else { invalidateContext(); return }
        do {
            let access = try await reader.accessReviewSnapshot()
            try Task.checkCancellation()
            guard contextIsCurrent, generation == readGeneration else { conceal(); return }
            try access.validate(organizationId: authority.actor.organizationId)
            let scopeRead = try await repository.scopedSnapshot(membershipId: membershipId, authority: authority)
            try Task.checkCancellation()
            guard contextIsCurrent, generation == readGeneration else { conceal(); return }
            try scopeRead.validate(authority: authority, membershipId: membershipId)
            guard let member = access.memberships.first(where: { $0.id == membershipId }),
                  member.version == scopeRead.membershipVersion, member.userId == scopeRead.userId else { throw AdminRoleGrantError.conflict }
            for grant in scopeRead.grants {
                guard member.roles.contains(where: {
                    $0.roleId == grant.roleId && AdminRoleGrantPolicy.timestamp($0.assignedAt) == AdminRoleGrantPolicy.timestamp(grant.assignedAt)
                        && $0.revokedAt.flatMap(AdminRoleGrantPolicy.timestamp) == grant.revokedAt.flatMap(AdminRoleGrantPolicy.timestamp)
                }) else { throw AdminRoleGrantError.invalidContract }
            }
            let roles = try await repository.catalog(authority: authority)
            try Task.checkCancellation()
            guard contextIsCurrent, generation == readGeneration else { conceal(); return }
            try roles.validate()
            snapshot = access; scopes = scopeRead; catalog = roles; refreshedAfterAttempt = record != nil
            if record == nil { message = nil }
        } catch {
            if !contextIsCurrent { invalidateContext(); return }
            message = "No se pudo consultar el acceso y sus ámbitos. Actualiza la consulta antes de preparar una operación."
            if record != nil { message = "No se pudo actualizar la consulta. El seguimiento de la operación se conserva." }
        }
    }
    func confirm() async {
        guard let intent = confirmation, unavailable(intent.action, role: intent.role) == nil,
              member?.version == intent.version, member?.userId == intent.userId,
              (intent.action == .assign ? scopes?.locations.contains(where: { $0 == intent.location }) == true : scopes?.grants.contains(where: { $0 == intent.grant }) == true),
              intent.action != .assign || (intent.validUntil.flatMap(AdminRoleGrantPolicy.timestamp).map { $0 > now() } ?? false) else { confirmation = nil; return }
        confirmation = nil
        await execute(intent, retry: false)
    }
    func retry() async {
        guard canRetry, let record else { return }
        await execute(record.command, retry: true)
    }
    private func execute(_ intent: AdminScopeCommand, retry: Bool) async {
        guard contextIsCurrent, !busy, !storageBlocked, intent.actor == authority.actor,
              AdminScopePolicy.permits(authority, intent.action), intent.canRetry(at: now()),
              journal.acquire(actor: authority.actor, membershipId: membershipId) else { return }
        busy = true
        defer { busy = false; journal.release(actor: authority.actor, membershipId: membershipId) }
        refreshedAfterAttempt = false
        let attemptGeneration = generation
        do {
            try intent.validate()
            let existing = try journal.load(actor: authority.actor, membershipId: membershipId)
            guard (retry ? (existing?.command == intent && existing?.receipt == nil) : existing == nil) else {
                recover(); message = "Ya existe un intento para esta membresía. Consulta su seguimiento."; return
            }
            let pending = AdminScopeRecord(command: intent, receipt: nil)
            try journal.save(pending)
            record = pending
        } catch { blockStorage(); return }
        snapshot = nil; scopes = nil; catalog = nil; message = nil
        do {
            let receipt = try await repository.executeScoped(intent, authority: authority)
            try receipt.validate(command: intent)
            let confirmed = AdminScopeRecord(command: intent, receipt: receipt)
            do { try journal.save(confirmed) } catch { blockStorage(); return }
            record = confirmed
            guard contextIsCurrent, generation == attemptGeneration else { conceal(); return }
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
