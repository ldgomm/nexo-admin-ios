import SwiftUI

struct AdminScopeGrantView: View {
    @ObservedObject private var sessionStore: AuthSessionStore
    @StateObject private var model: AdminScopeGrantViewModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var roleId = ""
    @State private var locationId = ""
    @State private var resource = ""
    @State private var field = ""
    @State private var until = Date().addingTimeInterval(86400)
    @State private var reason: AdminRoleGrantReason?
    @State private var confirmsArchive = false

    init(repository: any AdminScopedRoleGrantRepository, reader: any AdminAccessReviewReading,
         membershipId: String, authority: AdminMembershipAuthority, sessionStore: AuthSessionStore) {
        self.sessionStore = sessionStore
        _model = StateObject(wrappedValue: AdminScopeGrantViewModel(repository: repository, reader: reader,
            membershipId: membershipId, authority: authority,
            currentAuthority: { [weak sessionStore] in sessionStore?.membershipCommandAuthority }, journal: AdminScopeJournal.shared))
    }
    var body: some View {
        List {
            if !model.contextIsCurrent {
                Text("La sesión o la organización cambió. Vuelve a Usuarios y accesos y actualiza la consulta.")
            } else {
                if let message = model.message { Section { Text(message) } }
                if model.busy { ProgressView("Consultando ámbitos…") }
                if let record = model.record { tracking(record) }
                if let member = model.member, let scopes = model.scopes, let catalog = model.catalog {
                    Section("Acceso seleccionado") {
                        LabeledContent("Usuario", value: member.userId)
                        LabeledContent("Organización", value: model.authority.actor.organizationId)
                        Text("Cada concesión limita todos los permisos del rol a la ubicación elegida y tiene un vencimiento.").font(.footnote)
                    }
                    if model.record == nil {
                        Section("Motivo del cambio") {
                            Picker("Motivo", selection: $reason) {
                                Text("Selecciona un motivo").tag(Optional<AdminRoleGrantReason>.none)
                                ForEach(AdminRoleGrantReason.allCases) { Text($0.title).tag(Optional($0)) }
                            }
                        }
                        if scopes.canAssign && AdminScopePolicy.permits(model.authority, .assign) { assignmentForm(catalog, scopes: scopes) }
                    }
                    Section("Concesiones registradas") {
                        if scopes.grants.isEmpty { Text("Sin concesiones limitadas registradas.") }
                        ForEach(scopes.grants) { grant in
                            VStack(alignment: .leading, spacing: 8) {
                                Text(catalog.roles.first(where: { $0.roleId == grant.roleId })?.label ?? grant.roleId).font(.headline)
                                Text(grant.revokedAt != nil ? "Revocada" : (AdminRoleGrantPolicy.notEnded(grant.validUntil, at: Date()) ? "Vigencia abierta al consultar" : "Vencida"))
                                    .font(.subheadline)
                                policyDetails(grant.scopePolicy)
                                Text("Desde: \(reviewDate(grant.assignedAt))").font(.caption)
                                Text("Hasta: \(reviewDate(grant.validUntil))").font(.caption)
                                if let revoked = grant.revokedAt { Text("Revocada: \(reviewDate(revoked))").font(.caption) }
                                if model.record == nil, grant.revokedAt == nil,
                                   let role = catalog.roles.first(where: { $0.roleId == grant.roleId }),
                                   AdminScopePolicy.permits(model.authority, .revoke) {
                                    if let unavailable = model.unavailable(.revoke, role: role) {
                                        Text(unavailable).font(.footnote).foregroundStyle(.secondary)
                                    } else {
                                        Button("Revocar esta concesión", role: .destructive) { model.prepareRevoke(grant, reason: reason) }
                                            .disabled(reason == nil || model.busy)
                                    }
                                }
                            }.padding(.vertical, 4)
                        }
                    }
                }
            }
        }
        .navigationTitle("Gestionar ámbitos")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { Task { await model.refresh() } } label: { Label("Actualizar", systemImage: "arrow.clockwise") }
                    .disabled(model.busy || !model.contextIsCurrent)
            }
        }
        .task { await model.refresh() }
        .onChange(of: roleId) { _, _ in field = "" }
        .onChange(of: resource) { _, value in if value.isEmpty { field = "" } }
        .onChange(of: sessionStore.membershipCommandAuthority) { _, value in
            if value != model.authority { model.invalidateContext() }
        }
        .onChange(of: scenePhase) { _, value in
            if value == .active { Task { await model.refresh() } } else { model.conceal() }
        }
        .onDisappear { model.conceal() }
        .sheet(isPresented: Binding(get: { model.confirmation != nil }, set: { if !$0 { model.cancelConfirmation() } })) {
            if let command = model.confirmation {
                NavigationStack {
                    Form {
                        intent(command)
                        Section("Permisos incluidos") { ForEach(command.permissions) { Text($0.label) } }
                        Section {
                            Text(command.action == .assign
                                 ? "El servidor limitará la vigencia a tu autoridad y a la vigencia del acceso y de la ubicación. Las denegaciones existentes seguirán aplicándose."
                                 : "Se retirará esta concesión y se cerrarán las sesiones de la membresía. Se conservará el historial.")
                            Button("Confirmar", role: command.action == .revoke ? .destructive : nil) { Task { await model.confirm() } }
                                .disabled(model.busy || !model.contextIsCurrent)
                        }
                    }
                    .navigationTitle("Confirmar ámbito")
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { model.cancelConfirmation() } } }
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
    @ViewBuilder private func assignmentForm(_ catalog: AdminRoleGrantCatalog, scopes: AdminScopeSnapshot) -> some View {
        Section("Nueva concesión") {
            Picker("Rol", selection: $roleId) {
                Text("Selecciona un rol").tag("")
                ForEach(catalog.roles) { Text($0.label).tag($0.roleId) }
            }
            Picker("Ubicación", selection: $locationId) {
                Text("Selecciona una ubicación").tag("")
                ForEach(scopes.locations) { location in
                    Text(location.title + " · " + location.legalEntityLabel + " · " + location.activityLabel).tag(location.id)
                }
            }
            if let location = scopes.locations.first(where: { $0.id == locationId }) {
                Text(location.branchId == nil ? "Incluye las sucursales de esta actividad." : "Incluye únicamente esta sucursal.").font(.footnote)
                LabeledContent("Entidad legal", value: location.legalEntityLabel)
            }
            TextField("Referencia del recurso (opcional)", text: $resource)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            Text("Deja el recurso vacío para abarcar los recursos de la ubicación. Una referencia inexistente no habilita acceso a datos.")
                .font(.footnote).foregroundStyle(.secondary)
            if let role = catalog.roles.first(where: { $0.roleId == roleId }) {
                if AdminScopePolicy.supportsInventoryFields(role) {
                    Text("Para un saldo de inventario, usa inventory.stock: seguido del identificador del saldo.").font(.footnote)
                    Picker("Campos del recurso", selection: $field) {
                        Text("Todos los campos permitidos por el rol").tag("")
                        ForEach(AdminScopePolicy.inventoryFields, id: \.self) { Text(AdminScopePolicy.fieldTitle($0)).tag($0) }
                    }.disabled(resource.isEmpty)
                }
                DatePicker("Vigente hasta", selection: $until, in: Date()...Date().addingTimeInterval(89 * 86400))
                DisclosureGroup("Permisos del rol (\(role.permissionCodes.count))") {
                    ForEach(role.permissionCodes, id: \.self) { Text(model.permissionLabel($0)) }
                }
                if let unavailable = model.unavailable(.assign, role: role) {
                    Text(unavailable).font(.footnote).foregroundStyle(.secondary)
                } else {
                    Button("Revisar concesión") {
                        model.prepareAssign(role: role, locationId: locationId, resource: resource, field: field, validUntil: until, reason: reason)
                    }.disabled(reason == nil || locationId.isEmpty || model.busy)
                }
            }
        }
    }
    @ViewBuilder private func policyDetails(_ policy: [AdminScopeTerm]) -> some View {
        ForEach(policy) { term in
            LabeledContent(term.title, value: term.type == "FIELD" ? AdminScopePolicy.fieldTitle(term.reference) : referenceLabel(term))
                .font(.subheadline)
        }
    }
    private func referenceLabel(_ term: AdminScopeTerm) -> String {
        for location in model.scopes?.locations ?? [] {
            if term.type == "LEGAL_ENTITY", location.legalEntityId == term.reference { return location.legalEntityLabel }
            if term.type == "ACTIVITY", location.activityId == term.reference { return location.activityLabel }
            if term.type == "BRANCH", location.branchId == term.reference { return location.branchLabel ?? term.reference }
        }
        return term.reference
    }
    @ViewBuilder private func intent(_ command: AdminScopeCommand) -> some View {
        Section(command.action == .assign ? "Asignar ámbito" : "Revocar ámbito") {
            LabeledContent("Rol", value: command.role.label)
            LabeledContent("Usuario", value: command.userId)
            LabeledContent("Organización", value: command.actor.organizationId)
            LabeledContent("Motivo", value: command.reason.title)
            if let location = command.location { LabeledContent("Ubicación", value: location.title) }
            policyDetails(command.action == .assign ? command.policy : (command.grant?.scopePolicy ?? []))
            if let end = command.validUntil ?? command.grant?.validUntil { LabeledContent("Vigente hasta", value: reviewDate(end)) }
            if let grant = command.grant { Text("Concesión: \(grant.id)").font(.caption).textSelection(.enabled) }
        }
    }
    @ViewBuilder private func tracking(_ record: AdminScopeRecord) -> some View {
        intent(record.command)
        Section(record.receipt == nil ? "Resultado sin confirmar" : "Operación confirmada") {
            if let receipt = record.receipt {
                LabeledContent("Confirmado", value: reviewDate(receipt.changedAt))
                LabeledContent("Vigencia efectiva", value: reviewDate(receipt.validUntil))
                if record.command.action == .revoke { LabeledContent("Sesiones cerradas", value: String(receipt.revokedSessions)) }
                Text("Recibo: \(receipt.auditId)").font(.caption).textSelection(.enabled)
            } else {
                Text("Un reintento conserva la concesión, el vencimiento y la operación original.").font(.footnote)
                if model.canRetry { Button("Reintentar la misma operación") { Task { await model.retry() } } }
            }
            Button("Consultar estado") { Task { await model.refresh() } }.disabled(model.busy)
            Button("Cerrar seguimiento") { confirmsArchive = true }.disabled(!model.canArchive)
        }
    }
}
