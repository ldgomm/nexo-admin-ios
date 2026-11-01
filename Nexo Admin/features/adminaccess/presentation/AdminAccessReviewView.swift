//
//  AdminAccessReviewView.swift
//  Nexo Admin
//
//  Created by José Ruiz on 8/9/26.
//

import Foundation
import SwiftUI

struct AdminAccessReviewView: View {
    @ObservedObject private var sessionStore: AuthSessionStore
    private let repository: any AdminAccessRepository
    @StateObject private var viewModel: AdminAccessReviewViewModel
    @State private var selection = AccessReviewSection.users
    @Environment(\.adminOnboardingRepository) private var onboardingRepository
    @State private var showInvitation = false

    init(repository: any AdminAccessRepository, organizationId: String, permissions: Set<String>, sessionStore: AuthSessionStore) {
        self.repository = repository
        self.sessionStore = sessionStore
        _viewModel = StateObject(wrappedValue: AdminAccessReviewViewModel(
            repository: repository, organizationId: organizationId, permissions: permissions
        ))
    }

    var body: some View {
        List {
            switch viewModel.state {
            case .idle, .loading:
                ProgressView("Consultando accesos…")
            case .forbidden:
                Label("Tu sesión no tiene permiso para consultar accesos.", systemImage: "lock")
            case .failed(let message):
                Section {
                    Label(message, systemImage: "exclamationmark.triangle")
                    Button("Reintentar") { Task { await viewModel.refresh() } }
                }
            case .loaded(let snapshot):
                Section {
                    LabeledContent("Organización", value: snapshot.organizationId)
                    LabeledContent("Consultado", value: reviewDate(snapshot.generatedAt))
                    Text("Consulta los accesos registrados. Las acciones sobre una membresía se muestran según los permisos de tu sesión.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section {
                    NavigationLink("Revisiones de acceso y exportación") {
                        if let authority = sessionStore.membershipCommandAuthority {
                            AdminPeriodicReviewView(repository: repository, authority: authority, sessionStore: sessionStore)
                                .id(authority.actor.organizationId + "|" + authority.actor.membershipId + "|" + authority.sessionId)
                        } else { Text("Actualiza la sesión para continuar.") }
                    }
                }
                Picker("Contenido", selection: $selection) {
                    ForEach(AccessReviewSection.allCases) { item in Text(item.rawValue).tag(item) }
                }
                .pickerStyle(.segmented)

                switch selection {
                case .users:
                    Section("Membresías (\(snapshot.memberships.count))") {
                        if snapshot.memberships.isEmpty { Text("No hay membresías registradas.") }
                        ForEach(snapshot.memberships) { membership in
                            NavigationLink {
                                if let authority = sessionStore.membershipCommandAuthority {
                                    AdminMembershipDetailView(repository: repository, membershipId: membership.id,
                                                              sessionStore: sessionStore, authority: authority)
                                        .id(authority.actor.organizationId + "|" + authority.actor.userId + "|" + authority.sessionId)
                                } else {
                                    Text("Actualiza el contexto de la sesión para consultar el detalle.")
                                }
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(membership.userId).font(.headline)
                                    Text("Membresía: \(reviewStatus(membership.status))")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                case .roles:
                    Section("Roles registrados (\(snapshot.roles.count))") {
                        if snapshot.roles.isEmpty { Text("No hay roles registrados.") }
                        ForEach(snapshot.roles) { role in
                            NavigationLink {
                                roleDetail(role)
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(role.label).font(.headline)
                                    Text("\(role.code) · \(reviewStatus(role.status))")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                case .permissions:
                    Section("Catálogo de permisos (\(snapshot.permissions.count))") {
                        if snapshot.permissions.isEmpty { Text("No hay permisos publicados.") }
                        ForEach(snapshot.permissions) { permission in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(permission.label)
                                Text(permission.code).font(.caption.monospaced())
                                Text(reviewStatus(permission.status)).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                case .reviews:
                    Section("Revisiones periódicas") {
                        if snapshot.reviews.isEmpty { Text("No hay revisiones registradas.") }
                        ForEach(snapshot.reviews) { review in
                            VStack(alignment: .leading, spacing: 5) {
                                Text(review.code).font(.headline)
                                Text(reviewStatus(review.status))
                                Text("Vence: \(reviewDate(review.dueAt))")
                                Text("Revisor: \(review.reviewerId)")
                                Text("\(review.decisionCount) decisiones de alcance registradas")
                            }
                        }
                    }
                    Section("Reglas de segregación") {
                        if snapshot.segregationRules.isEmpty { Text("No hay reglas registradas.") }
                        ForEach(snapshot.segregationRules) { rule in
                            VStack(alignment: .leading, spacing: 5) {
                                Text(rule.code).font(.headline)
                                Text(rule.leftPermission).font(.caption.monospaced())
                                Text(rule.rightPermission).font(.caption.monospaced())
                                Text("\(reviewStatus(rule.severity)) · \(reviewStatus(rule.status))")
                            }
                        }
                    }
                    Section {
                        Text("Las listas muestran registros existentes. Una lista vacía no acredita que los accesos estén revisados.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("Usuarios y accesos")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showInvitation, onDismiss: { Task { await viewModel.refresh() } }) {
            if let repository = onboardingRepository, let authority = sessionStore.membershipCommandAuthority,
               AdminOnboardingContract.permits(authority) {
                AdminInvitationIssueView(repository: repository, sessionStore: sessionStore, authority: authority)
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if onboardingRepository != nil, AdminOnboardingContract.permits(sessionStore.membershipCommandAuthority) {
                    Button("Invitar usuario", systemImage: "person.badge.plus") { showInvitation = true }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { Task { await viewModel.refresh() } } label: {
                    Label("Actualizar", systemImage: "arrow.clockwise")
                }
                .disabled(viewModel.state == .loading)
            }
        }
        .task { await viewModel.loadIfNeeded() }
        .refreshable { await viewModel.refresh() }
    }

    private func roleDetail(_ role: AdminAccessReviewRole) -> some View {
        List {
            Section(role.label) {
                Text(role.code).font(.caption.monospaced())
                LabeledContent("Estado", value: reviewStatus(role.status))
                LabeledContent("Rol del sistema", value: role.systemRole ? "Sí" : "No")
                LabeledContent("Desde", value: reviewDate(role.validFrom))
                if let end = role.validTo { LabeledContent("Hasta", value: reviewDate(end)) }
            }
            Section("Permisos asignados al rol") {
                if role.permissions.isEmpty { Text("Sin permisos asignados.") }
                ForEach(role.permissions) { permission in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(permission.label)
                        Text(permission.code).font(.caption.monospaced())
                        Text(reviewStatus(permission.status)).font(.caption)
                        Text("Concedido: \(reviewDate(permission.grantedAt))").font(.caption)
                        if let revoked = permission.revokedAt { Text("Revocación: \(reviewDate(revoked))").font(.caption) }
                    }
                }
            }
            Section {
                Text("Los permisos del rol deben evaluarse junto con la vigencia y los alcances de cada usuario.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Rol")
    }
}

private enum AccessReviewSection: String, CaseIterable, Identifiable {
    case users = "Usuarios", roles = "Roles", permissions = "Permisos", reviews = "Revisión"
    var id: String { rawValue }
}

func reviewStatus(_ raw: String) -> String {
    let labels = ["ACTIVE": "Activo", "INACTIVE": "Inactivo", "PENDING": "Pendiente", "INVITED": "Invitado",
                  "LOCKED": "Bloqueado", "DISABLED": "Deshabilitado", "SUSPENDED": "Suspendido",
                  "REVOKED": "Revocado", "RETIRED": "Retirado", "DRAFT": "Borrador", "OPEN": "Abierta",
                  "CLOSED": "Cerrada", "CANCELLED": "Cancelada", "BLOCKING": "Bloqueante", "WARNING": "Advertencia",
                  "ALLOW": "Permitir", "DENY": "Denegar", "ORGANIZATION": "Organización", "BRANCH": "Sucursal",
                  "LEGAL_ENTITY": "Entidad legal", "WAREHOUSE": "Bodega", "CASH_POINT": "Punto de caja",
                  "MODULE": "Módulo", "FOUNDATION": "Base compartida"]
    return labels[raw] ?? raw
}

func reviewDate(_ raw: String) -> String {
    let iso = ISO8601DateFormatter()
    iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let date = iso.date(from: raw) { return date.formatted(date: .abbreviated, time: .shortened) }
    iso.formatOptions = [.withInternetDateTime]
    if let date = iso.date(from: raw) { return date.formatted(date: .abbreviated, time: .shortened) }
    let day = DateFormatter()
    day.locale = Locale(identifier: "en_US_POSIX")
    day.timeZone = TimeZone(secondsFromGMT: 0)
    day.dateFormat = "yyyy-MM-dd"
    if let date = day.date(from: raw) {
        let output = DateFormatter()
        output.locale = .autoupdatingCurrent
        output.timeZone = TimeZone(secondsFromGMT: 0)
        output.dateStyle = .medium
        return output.string(from: date)
    }
    return raw
}

import SwiftUI
import UniformTypeIdentifiers
import Combine
import CryptoKit

@MainActor
final class AdminPeriodicReviewViewModel: ObservableObject {
    @Published private(set) var workspace: AdminPeriodicWorkspace?
    @Published private(set) var pending: AdminPeriodicCommand?
    @Published private(set) var busy = false
    @Published private(set) var journalBlocked = false
    @Published private(set) var message: String?
    @Published private(set) var exportedData: Data?
    private let repository: any AdminPeriodicReviewRepository
    let authority: AdminMembershipAuthority
    private let journalURL: URL
    init(repository: any AdminPeriodicReviewRepository, authority: AdminMembershipAuthority, journalDirectory: URL? = nil) {
        self.repository = repository; self.authority = authority
        let root = journalDirectory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("PeriodicAccessReview", isDirectory: true)
        let key = SHA256.hash(data: Data((authority.actor.organizationId + "|" + authority.actor.membershipId + "|" + authority.sessionId).utf8)).map { String(format: "%02x", $0) }.joined()
        journalURL = root.appendingPathComponent(key + ".json")
        if let data = try? Data(contentsOf: journalURL), let saved = try? JSONDecoder().decode(AdminPeriodicCommand.self, from: data),
           saved.actor == authority.actor, saved.sessionId == authority.sessionId { pending = saved }
        else if FileManager.default.fileExists(atPath: journalURL.path) { journalBlocked = true; message = "No se pudo leer el intento guardado. Consulta el estado antes de descartarlo." }
    }
    func refresh(current: @MainActor () -> AdminMembershipAuthority?) async {
        guard !busy, current() == authority else { invalidate(); return }
        busy = true; workspace = nil; exportedData = nil
        defer { busy = false }
        do {
            let value = try await repository.periodicReviewWorkspace()
            try value.validate(organization: authority.actor.organizationId, actorMembership: authority.actor.membershipId)
            guard current() == authority, !Task.isCancelled else { invalidate(); return }
            workspace = value
        } catch { message = "No se pudo consultar la revisión. Actualiza la sesión y vuelve a intentarlo." }
    }
    func run(action: String, headers: [String: String], current: @MainActor () -> AdminMembershipAuthority?) async {
        guard !busy, !journalBlocked, pending == nil, current() == authority, workspace?.availableActions.contains(action) == true else { return }
        let command = AdminPeriodicCommand(id: UUID().uuidString.lowercased(), actor: authority.actor, sessionId: authority.sessionId, action: action, headers: headers)
        do {
            _ = try command.endpoint(context: authority.transport)
            try FileManager.default.createDirectory(at: journalURL.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try JSONEncoder().encode(command).write(to: journalURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            pending = command
        } catch { message = "No se pudo guardar el intento. La operación no se envió."; return }
        await retry(current: current)
    }
    func retry(current: @MainActor () -> AdminMembershipAuthority?) async {
        guard !busy, let command = pending, current() == authority else { invalidate(); return }
        busy = true; exportedData = nil; message = nil
        defer { busy = false }
        do {
            let receipt = try await repository.executePeriodicReview(command, context: authority.transport)
            try receipt.validate(command)
            guard current() == authority, !Task.isCancelled else { invalidate(); return }
            if command.action == "EXPORT" { exportedData = try receipt.exportData() }
            try FileManager.default.removeItem(at: journalURL)
            pending = nil
            message = command.action == "EXPORT" ? "Exportación verificada y registrada." : "Operación confirmada. Recibo: \(receipt.auditId)"
            let value = try await repository.periodicReviewWorkspace()
            try value.validate(organization: authority.actor.organizationId, actorMembership: authority.actor.membershipId)
            guard current() == authority, !Task.isCancelled else { invalidate(); return }
            workspace = value
        } catch {
            workspace = nil; exportedData = nil
            message = "No se confirmó el resultado. Actualiza para consultar el estado o reintenta el mismo intento guardado."
        }
    }
    func discardPending() {
        do {
            if FileManager.default.fileExists(atPath: journalURL.path) { try FileManager.default.removeItem(at: journalURL) }
            pending = nil; journalBlocked = false; workspace = nil; exportedData = nil
            message = "Se dejó de reintentar. Esto no revierte una operación que el servidor ya haya confirmado. Actualiza antes de continuar."
        } catch { message = "No se pudo retirar el intento guardado." }
    }
    func invalidate() { workspace = nil; exportedData = nil; message = "La sesión cambió. Vuelve a abrir la revisión." }
    func clearExport() { exportedData = nil }
}

struct AdminPeriodicJSONDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { guard let value = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }; data = value }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

struct AdminPeriodicReviewView: View {
    @ObservedObject private var sessionStore: AuthSessionStore
    @StateObject private var model: AdminPeriodicReviewViewModel
    @State private var subject = ""
    @State private var reviewer = ""
    @State private var dueAt = Date().addingTimeInterval(7 * 86400)
    @State private var proposed: ProposedReviewAction?
    @State private var exporting = false
    @State private var discard = false
    private struct ProposedReviewAction: Identifiable {
        let id = UUID()
        let action: String
        let headers: [String: String]
        let explanation: String
    }
    init(repository: any AdminPeriodicReviewRepository, authority: AdminMembershipAuthority, sessionStore: AuthSessionStore) {
        self.sessionStore = sessionStore
        _model = StateObject(wrappedValue: AdminPeriodicReviewViewModel(repository: repository, authority: authority))
    }
    var body: some View {
        List {
            if model.busy { ProgressView("Consultando…") }
            if let message = model.message { Text(message).font(.footnote).textSelection(.enabled) }
            if model.pending != nil || model.journalBlocked {
                Section("Intento pendiente") {
                    Text(model.pending.map { "\($0.action) · \($0.id)" } ?? "Intento guardado ilegible").font(.caption)
                    Button("Reintentar el mismo intento") { Task { await model.retry(current: { sessionStore.membershipCommandAuthority }) } }.disabled(model.pending == nil)
                    Button("Dejar de reintentar", role: .destructive) { discard = true }
                }
            }
            if let workspace = model.workspace {
                if workspace.availableActions.contains("CREATE") {
                    Section("Nueva revisión") {
                        Text("Elige la membresía y otra persona para revisarla. Esa persona necesitará permisos vigentes al decidir.").font(.footnote)
                        Picker("Membresía", selection: $subject) {
                            Text("Seleccionar").tag("")
                            ForEach(workspace.memberships.filter { $0.userId != model.authority.actor.userId }) { Text($0.userId).tag($0.id) }
                        }
                        Picker("Persona revisora", selection: $reviewer) {
                            Text("Seleccionar").tag("")
                            ForEach(workspace.memberships.filter { $0.reviewerCandidate && $0.id != subject && $0.userId != model.authority.actor.userId }) { Text($0.userId).tag($0.id) }
                        }
                        DatePicker("Fecha límite", selection: $dueAt, in: Date()...Date().addingTimeInterval(89 * 86400), displayedComponents: .date)
                        Button("Crear revisión") {
                            proposed = .init(action: "CREATE", headers: ["X-Review-Membership-Id": subject, "X-Review-Reviewer-Membership-Id": reviewer, "X-Review-Due-At": ISO8601DateFormatter().string(from: dueAt)], explanation: "Se revisarán todos los roles asignados a \(subject). La persona revisora será \(reviewer).")
                        }.disabled(subject.isEmpty || reviewer.isEmpty || subject == reviewer || model.pending != nil || model.journalBlocked)
                    }
                } else { Text("Tu sesión permite consultar. Crear y decidir requieren el permiso de gestión de revisiones.").font(.footnote) }
                if workspace.campaigns.isEmpty { Text("No hay revisiones registradas en este flujo.") }
                ForEach(workspace.campaigns) { campaign in
                    campaignSection(campaign, workspace)
                }
            }
            Button("Actualizar") { Task { await model.refresh(current: { sessionStore.membershipCommandAuthority }) } }.disabled(model.busy)
        }
        .navigationTitle("Revisiones de acceso")
        .task { await model.refresh(current: { sessionStore.membershipCommandAuthority }) }
        .onChange(of: sessionStore.membershipCommandAuthority) { _, value in if value != model.authority { model.invalidate(); exporting = false; proposed = nil } }
        .onDisappear { model.clearExport() }
        .sheet(item: $proposed) { item in
            NavigationStack {
                Form {
                    Text(item.explanation)
                    Button("Confirmar", role: item.headers["X-Review-Decision"] == "REVOKE" ? .destructive : nil) {
                        proposed = nil
                        Task { await model.run(action: item.action, headers: item.headers, current: { sessionStore.membershipCommandAuthority }) }
                    }
                    Button("Volver", role: .cancel) { proposed = nil }
                }.navigationTitle("Confirmar revisión")
            }
        }
        .confirmationDialog("Dejar de reintentar no revierte una operación ya confirmada. Consulta el estado antes de crear otro intento.", isPresented: $discard, titleVisibility: .visible) {
            Button("Dejar de reintentar", role: .destructive) { model.discardPending() }
        }
        .fileExporter(isPresented: $exporting, document: model.exportedData.map { AdminPeriodicJSONDocument(data: $0) }, contentType: .json, defaultFilename: "revision-de-accesos") { _ in model.clearExport() }
    }
    @ViewBuilder
    private func campaignSection(_ campaign: AdminPeriodicCampaign, _ workspace: AdminPeriodicWorkspace) -> some View {
    Section {
        Text(campaign.membershipId).font(.headline).textSelection(.enabled)
        Text("Estado: \(status(campaign.status)) · Límite: \(campaign.dueAt)").font(.caption)
        Text("Persona revisora: \(campaign.reviewerMembershipId)").font(.caption)
        ForEach(campaign.targets) { target in
            VStack(alignment: .leading, spacing: 7) {
                Text(target.assignment.roleCode).font(.headline)
                Text("Rol: \(target.assignment.roleStatus) · Desde \(target.assignment.roleValidFrom)").font(.caption)
                Text("Asignación: \(target.assignment.assignedAt)").font(.caption)
                if let end = target.assignment.roleValidTo { Text("Fin del rol: \(end)").font(.caption) }
                ForEach(Array(target.assignment.permissions.enumerated()), id: \.offset) { _, permission in
                    Text("\(permission.code) · \(permission.status)\(permission.revokedAt.map { " · Fin: \($0)" } ?? "")").font(.caption)
                }
                if target.assignment.policy.isEmpty { Text("Asignación sin alcance adjunto").font(.caption) }
                ForEach(Array(target.assignment.policy.enumerated()), id: \.offset) { _, scope in Text("\(scope.type): \(scope.reference)").font(.caption) }
                if let end = target.assignment.validUntil { Text("Vigencia: \(end)").font(.caption) }
                if let decision = target.decision { Text(decision == "RETAIN" ? "Conservado" : "Revocado") }
                else if canDecide(campaign, workspace) {
                    HStack {
                        Button("Conservar") { decide(campaign, target, "RETAIN") }
                        Button("Revocar", role: .destructive) { decide(campaign, target, "REVOKE") }
                    }.buttonStyle(.bordered)
                }
            }.padding(.vertical, 4)
        }
        if canDecide(campaign, workspace) {
            Button("Cerrar revisión") { propose("CLOSE", campaign, "Se guardará la revisión completa. Conservar un rol no amplía sus permisos ni renueva su vigencia.") }
                .disabled(campaign.targets.contains { $0.decision == nil })
        }
        if campaign.status == "OPEN", workspace.availableActions.contains("CANCEL"), campaign.createdBy == model.authority.actor.userId || campaign.reviewerMembershipId == workspace.actorMembershipId {
            Button("Cancelar revisión", role: .destructive) { propose("CANCEL", campaign, "Se conservará la evidencia y no se tomarán más decisiones. Las revocaciones anteriores seguirán vigentes.") }
        }
        if campaign.status == "CLOSED", workspace.availableActions.contains("EXPORT") {
            Button("Exportar revisión") {
                Task { await model.run(action: "EXPORT", headers: ["X-Review-Campaign-Id": campaign.campaignId], current: { sessionStore.membershipCommandAuthority }); exporting = model.exportedData != nil }
            }
        }
    } header: { Text("Revisión \(campaign.campaignId.prefix(8))") }
    .disabled(model.pending != nil || model.journalBlocked || model.busy)
    }
    private func canDecide(_ campaign: AdminPeriodicCampaign, _ workspace: AdminPeriodicWorkspace) -> Bool {
        campaign.status == "OPEN" && campaign.reviewerMembershipId == workspace.actorMembershipId && workspace.availableActions.contains("DECIDE")
    }
    private func propose(_ action: String, _ campaign: AdminPeriodicCampaign, _ explanation: String) {
        proposed = .init(action: action, headers: ["X-Review-Campaign-Id": campaign.campaignId, "If-Match": "\"\(campaign.version)\""], explanation: explanation)
    }
    private func decide(_ campaign: AdminPeriodicCampaign, _ target: AdminPeriodicTarget, _ decision: String) {
        let headers = ["X-Review-Campaign-Id": campaign.campaignId, "X-Review-Target-Id": target.id, "X-Review-Decision": decision, "If-Match": "\"\(campaign.version)\""]
        proposed = .init(action: "DECIDE", headers: headers, explanation: decision == "REVOKE" ? "Se revocará \(target.assignment.roleCode) y se cerrarán las sesiones de \(campaign.membershipId)." : "Se registrará que revisaste \(target.assignment.roleCode). Sus permisos y vigencia no se ampliarán.")
    }
    private func status(_ value: String) -> String { ["OPEN": "Abierta", "CLOSED": "Cerrada", "CANCELLED": "Cancelada"][value] ?? value }
}
