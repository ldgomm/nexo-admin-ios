//
//  AdminMembershipDetailView.swift
//  Nexo Admin
//
//  Created by José Ruiz on 9/9/26.
//

import Foundation
import SwiftUI

struct AdminMembershipDetailView: View {
    @ObservedObject private var sessionStore: AuthSessionStore
    @StateObject private var model: AdminMembershipLifecycleViewModel
    @State private var reason: AdminMembershipReason?
    @State private var confirmsArchive = false
    @Environment(\.adminRoleGrantRepository) private var roleGrantRepository
    private let accessReader: any AdminAccessReviewReading

    init(repository: any AdminMembershipLifecycleRepository, membershipId: String,
         sessionStore: AuthSessionStore, authority: AdminMembershipAuthority) {
        self.sessionStore = sessionStore
        self.accessReader = repository
        _model = StateObject(wrappedValue: AdminMembershipLifecycleViewModel(
            repository: repository, membershipId: membershipId, authority: authority,
            currentAuthority: { [weak sessionStore] in sessionStore?.membershipCommandAuthority },
            journal: AdminMembershipCommandJournal.shared
        ))
    }

    var body: some View {
        List {
            if !model.contextIsCurrent {
                Text("El contexto cambió. Vuelve a Usuarios y accesos y actualiza la consulta.")
            } else {
                if let message = model.message {
                    Section { Text(message) }
                }
                if model.busy { ProgressView("Consultando…") }
                if let record = model.record {
                    tracking(record)
                }
                if let snapshot = model.snapshot, let member = model.member {
                    details(member, snapshot: snapshot)
                    if AdminMembershipAction.allCases.contains(where: model.canOffer) {
                        Section("Gestionar membresía") {
                            Picker("Motivo", selection: $reason) {
                                Text("Selecciona un motivo").tag(Optional<AdminMembershipReason>.none)
                                ForEach(AdminMembershipReason.allCases) { item in
                                    Text(item.title).tag(Optional(item))
                                }
                            }
                            ForEach(AdminMembershipAction.allCases) { action in
                                if model.canOffer(action) {
                                    Button(action.title, role: .destructive) { model.prepare(action, reason: reason) }
                                        .disabled(reason == nil)
                                }
                            }
                        }
                    }
                } else if model.snapshot != nil {
                    Text("Esta membresía no figura en la consulta actual.")
                }
            }
        }
        .navigationTitle("Detalle de acceso")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { Task { await model.refresh() } } label: {
                    Label("Actualizar", systemImage: "arrow.clockwise")
                }.disabled(model.busy || !model.contextIsCurrent)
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
                        Section(command.action.title) {
                            LabeledContent("Organización", value: command.actor.organizationId)
                            LabeledContent("Usuario", value: command.userId)
                            LabeledContent("Membresía", value: command.membershipId)
                            LabeledContent("Motivo", value: command.reason.title)
                            Text(command.action.explanation)
                        }
                        Button("Confirmar", role: .destructive) { Task { await model.confirm() } }
                            .disabled(model.busy || !model.contextIsCurrent)
                    }
                    .navigationTitle("Confirmar operación")
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Cancelar") { model.cancelConfirmation() }
                        }
                    }
                }
            }
        }
        .alert("Cerrar seguimiento", isPresented: $confirmsArchive) {
            Button("Cancelar", role: .cancel) {}
            Button("Guardar seguimiento") { model.archiveTracking() }
        } message: {
            Text(model.record?.receipt == nil
                 ? "El resultado del intento sigue sin confirmar. Se guardará así y no volverá a enviarse desde este seguimiento. La consulta muestra el estado actual, pero no demuestra qué operación lo produjo."
                 : "El recibo quedará guardado. Las siguientes acciones usarán el estado recién consultado.")
        }
    }

    @ViewBuilder private func tracking(_ record: AdminMembershipCommandRecord) -> some View {
        Section(record.receipt == nil ? "Operación pendiente de confirmar" : "Operación confirmada") {
            Text(record.command.action.title)
            LabeledContent("Organización", value: record.command.actor.organizationId)
            LabeledContent("Usuario", value: record.command.userId)
            LabeledContent("Membresía", value: record.command.membershipId)
            LabeledContent("Motivo", value: record.command.reason.title)
            if let receipt = record.receipt {
                LabeledContent("Estado", value: reviewStatus(receipt.status))
                LabeledContent("Confirmado", value: reviewDate(receipt.changedAt))
                LabeledContent("Sesiones revocadas", value: String(receipt.revokedSessions))
                LabeledContent("Roles revocados", value: String(receipt.revokedRoleAssignments))
                Text("Recibo: \(receipt.auditId)").font(.caption).textSelection(.enabled)
            } else {
                Text("Un reintento conserva la operación original. No se envía automáticamente.").font(.footnote)
                if model.canRetry {
                    Button("Reintentar la misma operación") { Task { await model.retry() } }
                } else if !record.command.canRetry(at: Date()) {
                    Text("Venció el plazo de reintento. Consulta el estado antes de cerrar este seguimiento.")
                }
            }
            Button("Consultar estado") { Task { await model.refresh() } }.disabled(model.busy)
            Button("Cerrar seguimiento") { confirmsArchive = true }.disabled(!model.canArchive)
        }
    }

    @ViewBuilder private func details(_ member: AdminAccessReviewMembership,
                                      snapshot: AdminAccessReviewSnapshot) -> some View {
            Section("Identidad registrada") {
                LabeledContent("Usuario", value: member.userId)
                LabeledContent("Estado del usuario", value: reviewStatus(member.userStatus))
                LabeledContent("Membresía", value: member.id)
                LabeledContent("Estado", value: reviewStatus(member.status))
                LabeledContent("Desde", value: reviewDate(member.validFrom))
                if let end = member.validTo { LabeledContent("Hasta", value: reviewDate(end)) }
            }
            if let repository = roleGrantRepository, AdminRoleGrantPolicy.canRead(model.authority),
               model.record == nil, !model.storageBlocked, !model.busy {
                Section {
                    NavigationLink("Gestionar roles") {
                        AdminRoleGrantView(repository: repository, reader: accessReader, membershipId: member.id,
                            authority: model.authority, sessionStore: sessionStore)
                    }
                    if let scoped = repository as? any AdminScopedRoleGrantRepository, AdminScopePolicy.canRead(model.authority) {
                        NavigationLink("Gestionar ámbitos") {
                            AdminScopeGrantView(repository: scoped, reader: accessReader, membershipId: member.id,
                                authority: model.authority, sessionStore: sessionStore)
                        }
                    }
                }
            }
            Section("Asignaciones de roles") {
                if member.roles.isEmpty { Text("Sin asignaciones de roles.") }
                ForEach(member.roles) { role in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(role.label)
                        Text(role.code).font(.caption.monospaced())
                        Text("Asignado: \(reviewDate(role.assignedAt))").font(.caption)
                        if let revoked = role.revokedAt { Text("Revocación: \(reviewDate(revoked))").font(.caption) }
                    }
                }
            }
            Section("Sesiones registradas sin vencer") {
                let sessions = snapshot.sessions.filter { $0.membershipId == member.id }
                if sessions.isEmpty { Text("Sin sesiones registradas sin vencer.") }
                ForEach(sessions) { session in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(session.usable ? "Activa al consultar" : "Acceso bloqueado por estado o vigencia")
                        Text("Vence: \(reviewDate(session.expiresAt))").font(.caption)
                        Text("Última actividad: \(reviewDate(session.lastSeenAt))").font(.caption)
                    }
                }
            }
            Section("Alcances registrados del usuario") {
                let assignments = snapshot.assignments.filter { $0.userId == member.userId }
                if assignments.isEmpty { Text("Sin alcances adicionales registrados.") }
                ForEach(assignments) { assignment in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(assignment.permissionCode).font(.caption.monospaced())
                        Text("\(reviewStatus(assignment.effect)) · \(reviewStatus(assignment.scopeType))")
                        Text(assignment.scopeReference).font(.caption)
                        Text("Desde: \(reviewDate(assignment.startsAt))").font(.caption)
                        if let end = assignment.endsAt { Text("Hasta: \(reviewDate(end))").font(.caption) }
                        if let revoked = assignment.revokedAt { Text("Revocación: \(reviewDate(revoked))").font(.caption) }
                    }
                }
            }
    }
}
