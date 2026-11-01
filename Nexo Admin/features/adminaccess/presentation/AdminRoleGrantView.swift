import SwiftUI

private struct AdminRoleGrantRepositoryKey: EnvironmentKey {
    static let defaultValue: (any AdminRoleGrantRepository)? = nil
}
extension EnvironmentValues {
    var adminRoleGrantRepository: (any AdminRoleGrantRepository)? {
        get { self[AdminRoleGrantRepositoryKey.self] }
        set { self[AdminRoleGrantRepositoryKey.self] = newValue }
    }
}

struct AdminRoleGrantView: View {
    @ObservedObject private var sessionStore: AuthSessionStore
    @StateObject private var model: AdminRoleGrantViewModel
    @State private var reason: AdminRoleGrantReason?
    @State private var confirmsArchive = false

    init(repository: any AdminRoleGrantRepository, reader: any AdminAccessReviewReading,
         membershipId: String, authority: AdminMembershipAuthority, sessionStore: AuthSessionStore) {
        self.sessionStore = sessionStore
        _model = StateObject(wrappedValue: AdminRoleGrantViewModel(repository: repository, reader: reader,
            membershipId: membershipId, authority: authority,
            currentAuthority: { [weak sessionStore] in sessionStore?.membershipCommandAuthority }, journal: AdminRoleGrantJournal.shared))
    }
    var body: some View {
        List {
            if !model.contextIsCurrent {
                Text("La sesión o la organización cambió. Vuelve a Usuarios y accesos y actualiza la consulta.")
            } else {
                if let message = model.message { Section { Text(message) } }
                if model.busy { ProgressView("Procesando…") }
                if let record = model.record { tracking(record) }
                if let member = model.member, let catalog = model.catalog {
                    Section("Acceso seleccionado") {
                        LabeledContent("Usuario", value: member.userId)
                        LabeledContent("Membresía", value: member.id)
                        LabeledContent("Organización", value: model.authority.actor.organizationId)
                        Text("Los roles de esta pantalla tienen alcance en toda la organización.").font(.footnote)
                    }
                    if model.record == nil {
                        Section("Motivo del cambio") {
                            Picker("Motivo", selection: $reason) {
                                Text("Selecciona un motivo").tag(Optional<AdminRoleGrantReason>.none)
                                ForEach(AdminRoleGrantReason.allCases) { item in Text(item.title).tag(Optional(item)) }
                            }
                        }
                        Section("Roles de la organización") {
                            if catalog.roles.isEmpty { Text("No hay roles operativos disponibles para gestionar.") }
                            ForEach(catalog.roles) { role in
                                VStack(alignment: .leading, spacing: 8) {
                                    Text(role.label).font(.headline)
                                    Text(role.code).font(.caption.monospaced())
                                    DisclosureGroup("Permisos del rol (\(role.permissionCodes.count))") {
                                        ForEach(role.permissionCodes, id: \.self) { code in
                                            Text(model.permissionLabel(code)).font(.subheadline)
                                        }
                                    }
                                    let action = model.action(for: role)
                                    if let unavailable = model.unavailable(action, role: role) {
                                        Text(unavailable).font(.footnote).foregroundStyle(.secondary)
                                    } else {
                                        Button(action.title, role: action == .revoke ? .destructive : nil) {
                                            model.prepare(role: role, reason: reason)
                                        }.disabled(reason == nil || model.busy)
                                    }
                                }.padding(.vertical, 4)
                            }
                        }
                    }
                } else if model.snapshot != nil { Text("La membresía ya no aparece en la consulta actual.") }
            }
        }
        .navigationTitle("Gestionar roles")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { Task { await model.refresh() } } label: { Label("Actualizar", systemImage: "arrow.clockwise") }
                    .disabled(model.busy || !model.contextIsCurrent)
            }
        }
        .task { await model.refresh() }
        .onChange(of: sessionStore.membershipCommandAuthority) { _, value in
            if value != model.authority { model.invalidateContext() }
        }
        .onDisappear { model.cancelConfirmation() }
        .sheet(isPresented: Binding(get: { model.confirmation != nil }, set: { if !$0 { model.cancelConfirmation() } })) {
            if let command = model.confirmation {
                NavigationStack {
                    Form {
                        intent(command)
                        Section("Permisos incluidos") {
                            ForEach(command.permissions) { permission in Text(permission.label) }
                        }
                        Section {
                            Text(command.action.explanation)
                            Button("Confirmar", role: command.action == .revoke ? .destructive : nil) {
                                Task { await model.confirm() }
                            }.disabled(model.busy || !model.contextIsCurrent)
                        }
                    }
                    .navigationTitle("Confirmar cambio de rol")
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { model.cancelConfirmation() } }
                    }
                }
            }
        }
        .alert("Cerrar seguimiento", isPresented: $confirmsArchive) {
            Button("Cancelar", role: .cancel) { }
            Button("Guardar seguimiento") { model.archiveTracking() }
        } message: {
            Text(model.record?.receipt == nil
                ? "El resultado sigue sin confirmar. Se guardará así. La consulta actual no demuestra qué operación produjo el estado observado."
                : "El recibo quedará guardado. Los siguientes cambios usarán el estado recién consultado.")
        }
    }
    @ViewBuilder private func intent(_ command: AdminRoleGrantCommand) -> some View {
        Section(command.action.title) {
            LabeledContent("Rol", value: command.role.label)
            LabeledContent("Usuario", value: command.userId)
            LabeledContent("Membresía", value: command.membershipId)
            LabeledContent("Organización", value: command.actor.organizationId)
            LabeledContent("Alcance", value: "Toda la organización")
            LabeledContent("Motivo", value: command.reason.title)
        }
    }
    @ViewBuilder private func tracking(_ record: AdminRoleGrantRecord) -> some View {
        intent(record.command)
        Section(record.receipt == nil ? "Resultado sin confirmar" : "Operación confirmada") {
            if let receipt = record.receipt {
                LabeledContent("Confirmado", value: reviewDate(receipt.changedAt))
                if let end = receipt.validUntil { LabeledContent("Vigente hasta", value: reviewDate(end)) }
                if record.command.action == .revoke { LabeledContent("Sesiones cerradas", value: String(receipt.revokedSessions)) }
                Text("Recibo: \(receipt.auditId)").font(.caption).textSelection(.enabled)
            } else {
                Text("Un reintento conserva exactamente la operación original.").font(.footnote)
                if model.canRetry { Button("Reintentar la misma operación") { Task { await model.retry() } } }
                if !record.command.canRetry(at: Date()) { Text("El plazo de reintento venció. Consulta el estado antes de cerrar el seguimiento.") }
            }
            Button("Consultar estado") { Task { await model.refresh() } }.disabled(model.busy)
            Button("Cerrar seguimiento") { confirmsArchive = true }.disabled(!model.canArchive)
        }
    }
}
