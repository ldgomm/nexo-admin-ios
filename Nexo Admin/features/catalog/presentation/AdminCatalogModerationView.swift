import SwiftUI
import Combine

@MainActor
final class CatalogModerationAttempts {
    struct Attempt {
        let preview: CatalogModerationPreview
        let key: String
    }
    static let shared = CatalogModerationAttempts()
    var pending: [String: Attempt] = [:]
}

@MainActor
final class AdminCatalogModerationModel: ObservableObject {
    enum Phase: Equatable { case loading, editing, preparing, review, saving, uncertain, done, blocked }
    @Published private(set) var phase: Phase = .loading
    @Published private(set) var state: CatalogModerationState?
    @Published private(set) var preview: CatalogModerationPreview?
    @Published private(set) var receipt: CatalogModerationReceipt?
    @Published private(set) var message: String?
    private let repository: any AdminCatalogModerationRepository
    private let attempts: CatalogModerationAttempts
    private let org: String
    private let item: AdminCatalogControlItem
    private var context: String?
    private var key: String?
    private var generation = 0
    var busy: Bool { phase == .preparing || phase == .saving }
    private func index(_ value: String) -> String { value + "|" + item.id }

    init(repository: any AdminCatalogModerationRepository, org: String, item: AdminCatalogControlItem,
         attempts: CatalogModerationAttempts? = nil) {
        self.repository = repository
        self.org = org
        self.item = item
        self.attempts = attempts ?? .shared
    }

    private func ensure(_ value: String) throws {
        guard !Task.isCancelled, try repository.submissionContext(organizationId: org) == value else {
            throw AdminCatalogSubmissionError.contextChanged
        }
    }

    func invalidate() {
        generation += 1
        state = nil
        context = nil
        preview = nil
        receipt = nil
        key = nil
        phase = .blocked
        message = "Actualiza el producto para volver a comprobar la solicitud y tu acceso."
    }

    func refreshSession() {
        guard let context else { return }
        do { try ensure(context) } catch { invalidate() }
    }

    func load() async {
        guard phase == .loading else { return }
        generation += 1
        let ticket = generation
        do {
            let identity = try repository.submissionContext(organizationId: org)
            context = identity
            if let pending = attempts.pending[index(identity)] {
                preview = pending.preview
                key = pending.key
                phase = .uncertain
                return
            }
            let response = try await repository.moderation(org: org, item: item)
            guard generation == ticket else { return }
            try ensure(identity)
            try response.validate(org: org, item: item)
            state = response
            phase = .editing
        } catch {
            if generation == ticket { invalidate() }
        }
    }

    func prepare(_ choice: CatalogModerationChoice, reason: String) async {
        guard phase == .editing, let state, state.canModerate, let context,
              let submissionId = state.submissionId else { return }
        let proposal = CatalogModerationProposal(expectedVersion: item.version, submissionId: submissionId,
            decision: choice, reason: reason.trimmingCharacters(in: .whitespacesAndNewlines))
        generation += 1
        let ticket = generation
        phase = .preparing
        do {
            try ensure(context)
            try proposal.validate(state: state)
            let response = try await repository.previewDecision(org: org, item: item, state: state, proposal: proposal)
            guard generation == ticket else { return }
            try ensure(context)
            try response.validate(org: org, item: item, state: state, proposal: proposal)
            preview = response
            key = UUID().uuidString.lowercased()
            message = nil
            phase = .review
        } catch {
            if generation == ticket { invalidate() }
        }
    }

    func edit() {
        guard phase == .review else { return }
        preview = nil
        key = nil
        phase = .editing
    }

    func confirm() async {
        guard phase == .review || phase == .uncertain, let preview, let context, let key else { return }
        if phase == .review && (AdminCatalogControlWire.timestamp(preview.expiresAt).map { $0 <= Date() } ?? true) {
            edit()
            message = "La vista previa venció. Vuelve a revisar la decisión."
            return
        }
        do { try ensure(context) } catch { invalidate(); return }
        guard preview.organizationId == org, preview.candidate.itemId == item.id else { invalidate(); return }
        let slot = index(context)
        if let previous = attempts.pending[slot], previous.key != key { invalidate(); return }
        attempts.pending[slot] = .init(preview: preview, key: key)
        generation += 1
        let ticket = generation
        phase = .saving
        do {
            let response = try await repository.confirmDecision(org: org, preview: preview, key: key)
            guard generation == ticket else { return }
            try ensure(context)
            try response.validate(org: org, preview: preview, key: key)
            receipt = response
            attempts.pending.removeValue(forKey: slot)
            message = nil
            phase = .done
        } catch {
            guard generation == ticket else { return }
            if let failure = error as? AdminCatalogSubmissionError, failure.knownRejection {
                attempts.pending.removeValue(forKey: slot)
                invalidate()
            } else if case AdminCatalogSubmissionError.contextChanged = error {
                invalidate()
            } else {
                phase = .uncertain
            }
        }
    }
}

@MainActor
struct AdminCatalogModerationLink: View {
    let repository: any AdminCatalogModerationRepository
    let org: String
    let item: AdminCatalogControlItem
    let reload: () -> Void
    @State private var presented = false
    @State private var checking = true
    @State private var showFeedback = false
    @State private var failed = false
    @Environment(\.scenePhase) private var scene

    var body: some View {
        Group {
            if item.visibility == "PUBLIC_PENDING_REVIEW" || showFeedback || failed {
                Button {
                    presented = true
                } label: {
                    Label(showFeedback ? "Ver motivo de devolución" : "Ver revisión externa", systemImage: "text.bubble")
                }
                .buttonStyle(.borderless)
            } else if checking {
                ProgressView("Consultando el estado de revisión…")
            }
        }
        .task(id: scene) {
            guard item.visibility == "PRIVATE" else { return }
            checking = true
            showFeedback = false
            failed = false
            guard scene == .active else { return }
            defer { if !Task.isCancelled { checking = false } }
            do {
                let state = try await repository.moderation(org: org, item: item)
                if !Task.isCancelled { showFeedback = state.stage == .rejected }
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
        .sheet(isPresented: $presented, onDismiss: reload) {
            AdminCatalogModerationSheet(repository: repository, org: org, item: item)
        }
    }
}

@MainActor
private struct AdminCatalogModerationSheet: View {
    let item: AdminCatalogControlItem
    @StateObject private var model: AdminCatalogModerationModel
    @State private var choice: CatalogModerationChoice?
    @State private var reason = ""
    @Environment(\.scenePhase) private var scene
    @Environment(\.dismiss) private var dismiss

    init(repository: any AdminCatalogModerationRepository, org: String, item: AdminCatalogControlItem) {
        self.item = item
        _model = StateObject(wrappedValue: AdminCatalogModerationModel(repository: repository, org: org, item: item))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Label(item.name, systemImage: "shippingbox")
                        .font(.headline)
                    LabeledContent("Precio", value: item.priceText)
                    LabeledContent("Sucursal", value: item.branchName ?? "Todas las de la actividad")
                    LabeledContent("Estado en el negocio", value: item.statusTitle)
                }
                if model.phase == .loading { ProgressView("Consultando solicitud…") }
                if let state = model.state, model.phase == .editing || model.phase == .preparing {
                    Section("Revisión externa") {
                        Text(state.stage.title).font(.headline)
                        if let note = state.requestReason { Text(note) }
                        if let feedback = state.feedback { Text(feedback) }
                        if state.stage == .changed { Text("Para aprobar la versión actual, el negocio debe enviar una solicitud nueva.") }
                        if state.stage == .approved { Text("El producto sigue oculto hasta que se autorice su publicación.") }
                        if !state.canModerate, state.stage == .pending || state.stage == .changed {
                            Label("Solo consulta", systemImage: "lock")
                        }
                    }
                    if state.canModerate { decisionForm(state) }
                }
                if let preview = model.preview, model.phase == .review || model.phase == .saving || model.phase == .uncertain {
                    Section("Confirmación") {
                        Text(preview.candidate.decision.label).font(.headline)
                        Text(preview.candidate.reason)
                        if model.phase == .uncertain {
                            Text("Falta comprobar si la decisión se guardó. Se usará la misma solicitud.")
                            Button("Comprobar la decisión") { Task { await model.confirm() } }
                        } else {
                            Text("El producto seguirá oculto y conservará su estado de venta.")
                            Button("Confirmar decisión") { Task { await model.confirm() } }.buttonStyle(.borderedProminent)
                            Button("Editar") { model.edit() }.buttonStyle(.borderless)
                        }
                    }.disabled(model.busy)
                }
                if model.busy { ProgressView("Comprobando la decisión…") }
                if let receipt = model.receipt {
                    Section {
                        Label(receipt.candidate.decision == .approve ? "Aprobado, pendiente de publicación" : "Devuelto al negocio",
                              systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        Text(receipt.candidate.reason)
                        Text(receipt.decisionId).font(.caption.monospaced()).textSelection(.enabled)
                    }
                }
                if let message = model.message { Text(message).foregroundStyle(.secondary) }
            }
            .navigationTitle("Revisión externa")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cerrar") { dismiss() }.disabled(model.busy)
                }
            }
        }
        .interactiveDismissDisabled(model.busy)
        .task { await model.load() }
        .onChange(of: scene) { _, value in
            if value == .active { model.refreshSession() }
        }
    }

    private func decisionForm(_ state: CatalogModerationState) -> some View {
        Section {
            Picker("Decisión", selection: $choice) {
                Text("Elegir").tag(Optional<CatalogModerationChoice>.none)
                if state.canApprove { Text("Aprobar sin publicar").tag(Optional(CatalogModerationChoice.approve)) }
                Text("Devolver al negocio").tag(Optional(CatalogModerationChoice.reject))
            }
            TextField("Motivo para el negocio", text: $reason, axis: .vertical).lineLimit(2...5)
            Button("Revisar decisión") {
                if let choice { Task { await model.prepare(choice, reason: reason) } }
            }
            .disabled(choice == nil || !CatalogModerationProposal.validReason(reason.trimmingCharacters(in: .whitespacesAndNewlines)))
        } header: {
            Text("Decisión de moderación")
        } footer: {
            Text("El negocio podrá leer este motivo. Usa entre 3 y 1024 caracteres en una sola línea y omite datos personales.")
        }
        .disabled(model.busy)
    }
}
