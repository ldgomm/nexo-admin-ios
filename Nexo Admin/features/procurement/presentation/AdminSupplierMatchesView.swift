import SwiftUI

struct AdminSupplierMatchesView: View {
    @ObservedObject var viewModel: AdminSupplierViewModel
    @StateObject private var session: SupplierMatchSession
    let supplier: AdminSupplier

    init(viewModel: AdminSupplierViewModel, supplier: AdminSupplier) {
        self.viewModel = viewModel
        self.supplier = supplier
        _session = StateObject(wrappedValue: viewModel.matchSession(supplier))
    }

    var body: some View {
        List {
            Section("Proveedor en revisión") {
                LabeledContent(supplier.legalName, value: supplier.id)
                if session.loaded {
                    Text(session.sensitiveVisible ? "Se comparan nombres, identificaciones y correos vigentes."
                                                 : "Con tu acceso se comparan únicamente los nombres.")
                    if !session.canDecide { Text("Consulta de solo lectura.").foregroundStyle(.secondary) }
                }
            }
            if let message = session.errorMessage {
                Section {
                    NexoAdminUXInlineMessage(title: "Revisa las coincidencias", message: message, tone: .danger)
                    if session.pending == nil && !session.linkPending {
                        Button("Volver a consultar") { Task { await session.load() } }.disabled(session.busy)
                    }
                }
            }
            if let receipt = session.linkReceipt {
                Section(receipt.idempotencyReplayed ? "Vínculo recuperado" : "Vínculo registrado") {
                    LabeledContent("Ficha conservada", value: receipt.source)
                    LabeledContent("Proveedor principal", value: receipt.candidate)
                    Text("Los pedidos, documentos, saldos y pagos siguen en sus fichas originales.")
                    Text(receipt.decisionId.uuidString).font(.caption).textSelection(.enabled)
                }
            }
            if let receipt = session.confirmation {
                Section(receipt.idempotencyReplayed ? "Decisión recuperada" : "Decisión registrada") {
                    Text("Se conservan las dos fichas y sus documentos por separado.")
                    LabeledContent("Proveedor comparado", value: receipt.candidate)
                    Text(receipt.decisionId.uuidString).font(.caption).textSelection(.enabled)
                }
            }
            if session.loaded && session.candidates.isEmpty {
                Section { Text("Sin coincidencias con los datos que puedes consultar.") }
            }
            ForEach(session.candidates) { candidate in
                Section {
                    LabeledContent(candidate.supplier.name, value: candidate.id)
                    if let status = AdminSupplierStatus(rawValue: candidate.supplier.status) {
                        Label(status.title, systemImage: status.systemImage)
                    }
                    ForEach(candidate.signals, id: \.rawValue) { signal in
                        Text(signal.title).foregroundStyle(.secondary)
                    }
                    actions(candidate)
                }
            }
            if session.busy { ProgressView("Comprobando…") }
            if session.nextCursor != nil {
                Button("Ver más coincidencias") { Task { await session.load(more: true) } }
                    .disabled(session.busy || session.selected != nil)
            }
        }
        .navigationTitle("Coincidencias")
        .task { if !session.loaded { await session.load() } }
        .onChange(of: viewModel.detail) { _, value in if value != supplier { session.reset() } }
        .onDisappear { session.reset() }
    }

    @ViewBuilder
    private func actions(_ candidate: SupplierMatchCandidate) -> some View {
        switch candidate.state {
        case .separate: Label("Revisados y separados", systemImage: "checkmark.circle")
        case .previous: Label("Revisión anterior", systemImage: "clock")
        case .pending:
            if session.selected == candidate, let plan = session.linkPlan {
                SupplierLinkComparison(plan: plan)
                Button(session.linkPending ? "Reintentar el vínculo" : "Es el mismo proveedor. Confirmar vínculo") {
                    Task { await session.confirmLink() }
                }
                .buttonStyle(.borderedProminent).disabled(session.busy)
                if !session.linkPending {
                    Button("Cancelar", role: .cancel) { session.cancelSelection() }.disabled(session.busy)
                } else if !session.busy {
                    Text("Reintenta para recuperar la respuesta de esta misma decisión.")
                }
            } else if session.selected == candidate {
                Text("Comprueba ambas fichas. Esta decisión conserva los documentos por separado e impide revertir una importación vinculada.")
                    .font(.footnote)
                if let pending = session.pending {
                    if !session.busy {
                        Text("La respuesta quedó pendiente. Reintenta la misma decisión para comprobar si quedó registrada.")
                        Button("Reintentar la decisión") { Task { await session.decide(reason: pending.reason) } }
                    }
                } else {
                    ForEach(candidate.reasons, id: \.rawValue) { reason in
                        Button(reason.title) { Task { await session.decide(reason: reason) } }
                            .buttonStyle(.borderedProminent).disabled(session.busy)
                    }
                    Button("Cancelar", role: .cancel) { session.cancelSelection() }.disabled(session.busy)
                }
            } else if session.canDecide {
                if supplier.status == .inactive && candidate.supplier.status == "ACTIVE" {
                    Button("Revisar como proveedor principal…") { Task { await session.reviewLink(candidate) } }
                        .disabled(session.busy || session.selected != nil)
                        .buttonStyle(.bordered)
                } else if supplier.status == .active && candidate.supplier.status == "ACTIVE" {
                    Text("Para vincular un duplicado, revisa su estado por separado y abre la ficha inactiva.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Button("Mantener separados…") { session.select(candidate) }
                    .disabled(session.busy || session.selected != nil)
            } else { Text("Pendiente de revisión") }
        }
    }
}
