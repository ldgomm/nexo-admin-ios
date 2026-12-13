import SwiftUI
import Combine

@MainActor
final class CatalogVisibilityAttempts {
    struct Attempt {
        let preview: CatalogVisibilityPreview
        let key: String
    }
    static let shared = CatalogVisibilityAttempts()
    var pending: [String: Attempt] = [:]
}

@MainActor
final class AdminCatalogVisibilityModel: ObservableObject {
    enum Phase: Equatable { case loading, editing, preparing, review, saving, uncertain, done, blocked }
    @Published private(set) var phase: Phase = .loading
    @Published private(set) var state: CatalogVisibilityState?
    @Published private(set) var preview: CatalogVisibilityPreview?
    @Published private(set) var receipt: CatalogVisibilityReceipt?
    @Published private(set) var message: String?
    private let repository: any AdminCatalogVisibilityRepository
    private let attempts: CatalogVisibilityAttempts
    private let org: String
    private let item: AdminCatalogControlItem
    private var context: String?
    private var key: String?
    private var generation = 0
    var busy: Bool { phase == .preparing || phase == .saving }
    private func index(_ value: String) -> String { value + "|" + item.id }

    init(repository: any AdminCatalogVisibilityRepository, org: String, item: AdminCatalogControlItem,
         attempts: CatalogVisibilityAttempts? = nil) {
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
        message = "Actualiza el producto para volver a comprobar la versión y tu acceso."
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
            let response = try await repository.visibility(org: org, item: item)
            guard generation == ticket else { return }
            try ensure(identity)
            try response.validate(org: org, item: item)
            state = response
            phase = .editing
        } catch {
            if generation == ticket { invalidate() }
        }
    }

    func prepare(_ choice: CatalogVisibilityOperation, reason: String) async {
        guard phase == .editing, let state, state.operations.contains(choice), let context else { return }
        let proposal = CatalogVisibilityProposal(expectedVersion: item.version,
            approvalId: choice == .publish ? state.approvalId : nil,
            operation: choice, reason: reason.trimmingCharacters(in: .whitespacesAndNewlines))
        generation += 1
        let ticket = generation
        phase = .preparing
        do {
            try ensure(context)
            try proposal.validate(state: state)
            let response = try await repository.previewVisibility(org: org, item: item, state: state, proposal: proposal)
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
            message = "La vista previa venció. Vuelve a revisar la operación."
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
            let response = try await repository.confirmVisibility(org: org, preview: preview, key: key)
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
struct AdminCatalogVisibilityLink: View {
    let repository: any AdminCatalogVisibilityRepository
    let org: String
    let item: AdminCatalogControlItem
    let reload: () -> Void
    @State private var presented = false
    var body: some View {
        Button {
            presented = true
        } label: {
            Label("Visibilidad externa", systemImage: "eye")
        }
        .buttonStyle(.borderless)
        .sheet(isPresented: $presented, onDismiss: reload) {
            AdminCatalogVisibilitySheet(repository: repository, org: org, item: item)
        }
    }
}

@MainActor
private struct AdminCatalogVisibilitySheet: View {
    let item: AdminCatalogControlItem
    @StateObject private var model: AdminCatalogVisibilityModel
    @State private var choice: CatalogVisibilityOperation?
    @State private var reason = ""
    @Environment(\.scenePhase) private var scene
    @Environment(\.dismiss) private var dismiss

    init(repository: any AdminCatalogVisibilityRepository, org: String, item: AdminCatalogControlItem) {
        self.item = item
        _model = StateObject(wrappedValue: AdminCatalogVisibilityModel(repository: repository, org: org, item: item))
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
                if model.phase == .loading { ProgressView("Consultando visibilidad…") }
                if let state = model.state, model.phase == .editing || model.phase == .preparing {
                    Section("Estado de la ficha") {
                        Text(state.title).font(.headline)
                        if let card = state.card {
                            LabeledContent(card.name, value: card.currency + " " + card.amount)
                        }
                        if state.operations.isEmpty { Label("Solo consulta", systemImage: "lock") }
                    }
                    if !state.operations.isEmpty { operationForm(state) }
                }
                if let preview = model.preview, model.phase == .review || model.phase == .saving || model.phase == .uncertain {
                    Section("Confirmación") {
                        Text(preview.candidate.operation.label).font(.headline)
                        Text(preview.candidate.name).font(.headline)
                        LabeledContent("Precio revisado", value: preview.candidate.currency + " " + preview.candidate.amount)
                        Text(preview.candidate.reason)
                        Text(preview.candidate.operation.explanation).foregroundStyle(.secondary)
                        if model.phase == .uncertain {
                            Text("Se perdió la respuesta. Puedes volver a comprobar la operación con la misma clave.")
                            Button("Comprobar operación") { Task { await model.confirm() } }
                        } else {
                            Button(preview.candidate.operation.label) { Task { await model.confirm() } }
                                .buttonStyle(.borderedProminent)
                            Button("Editar") { model.edit() }.buttonStyle(.borderless)
                        }
                    }.disabled(model.busy)
                }
                if model.busy { ProgressView("Comprobando la operación…") }
                if let receipt = model.receipt {
                    Section {
                        Label("Cambio registrado", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        Text(receipt.candidate.operation.label)
                        LabeledContent("Resultado", value: AdminCatalogDiscoveryStatus(rawValue: receipt.candidate.visibility)?.title ?? "")
                        Text(receipt.candidate.reason)
                        Text(receipt.eventId).font(.caption.monospaced()).textSelection(.enabled)
                    }
                }
                if let message = model.message { Text(message).foregroundStyle(.secondary) }
            }
            .navigationTitle("Visibilidad externa")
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

    private func operationForm(_ state: CatalogVisibilityState) -> some View {
        Section {
            Picker("Acción", selection: $choice) {
                Text("Elegir").tag(Optional<CatalogVisibilityOperation>.none)
                ForEach(state.operations, id: \.self) { operation in
                    Text(operation.label).tag(Optional(operation))
                }
            }
            if let choice { Text(choice.explanation).font(.callout).foregroundStyle(.secondary) }
            TextField("Motivo del cambio", text: $reason, axis: .vertical).lineLimit(2...5)
            Button("Revisar cambio") {
                if let choice { Task { await model.prepare(choice, reason: reason) } }
            }
            .disabled(choice == nil || !CatalogVisibilityProposal.validReason(reason.trimmingCharacters(in: .whitespacesAndNewlines)))
        } header: {
            Text("Cambiar visibilidad")
        } footer: {
            Text("El motivo quedará en el historial. Usa entre 3 y 1024 caracteres en una línea y omite datos personales.")
        }
        .disabled(model.busy)
    }
}
