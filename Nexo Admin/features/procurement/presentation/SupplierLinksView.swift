import SwiftUI
import Combine

struct SupplierLinkComparison: View {
    let plan: SupplierLinkPreview

    var body: some View {
        Group {
            Text("Cada documento se conserva con su proveedor de origen. Los saldos y las condiciones de pago quedan separados.")
            Text("La ficha inactiva quedará disponible solo para consulta. Elige el proveedor principal para pedidos nuevos.")
            LabeledContent("Ficha inactiva", value: plan.source.id)
            LabeledContent("Principal", value: plan.primary.id)
            LabeledContent("Vínculos anteriores del principal", value: String(plan.previousLinks))
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                GridRow { Text("Referencias"); Text("Inactiva"); Text("Principal") }.bold()
                count("Pedidos", \.orders)
                count("Recepciones", \.receipts)
                count("Documentos", \.documents)
                count("Cuentas por pagar", \.payables)
                count("Pagos", \.payments)
                count("Importaciones", \.imports)
                count("Registros de origen", \.provenance)
            }
            .font(.footnote)
            .monospacedDigit()
        }
    }

    private func count(_ caption: String, _ path: KeyPath<SupplierReferenceCounts, Int>) -> some View {
        GridRow {
            Text(caption)
            Text(String(plan.sourceReferences[keyPath: path]))
            Text(String(plan.primaryReferences[keyPath: path]))
        }
    }
}

@MainActor
final class SupplierLinkDirectory: ObservableObject {
    let session: SupplierMatchSession
    @Published private(set) var primary: SupplierMatchSummary?
    @Published private(set) var aliases: [SupplierMatchSummary] = []
    @Published private(set) var nextCursor: String?
    @Published private(set) var errorMessage: String?
    @Published private(set) var busy = false
    private var generation = 0

    init(session: SupplierMatchSession) { self.session = session }
    var isAlias: Bool { primary.map { $0.id != session.row.id } ?? false }

    func clear() {
        generation += 1
        primary = nil
        aliases = []
        nextCursor = nil
        errorMessage = nil
        busy = false
    }

    func load(more: Bool = false) async {
        guard !busy, !more || nextCursor != nil else { return }
        if !more { clear() }
        let turn = generation
        let cursor = nextCursor
        busy = true
        errorMessage = nil
        defer { if generation == turn { busy = false } }
        do {
            let origin = try session.context()
            let page = try await session.repository.supplierLinks(id: session.row.id, cursor: cursor, origin: origin)
            guard turn == generation else { return }
            guard try session.context() == origin else { throw APICommandError.contextChanged }
            try page.verify(id: session.row.id, cursor: cursor)
            guard page.source.matches(session.row), !more || primary == page.primary else { throw SupplierMatchFailure.changed }
            primary = page.primary
            aliases += page.aliases
            nextCursor = page.nextCursor
            if page.isAlias && nextCursor == nil && !aliases.contains(page.source) { throw SupplierMatchFailure.invalid }
        } catch {
            guard turn == generation else { return }
            clear()
            errorMessage = error.userFriendlyMessage
        }
    }
}

struct SupplierLinkSection: View {
    let supplier: AdminSupplier
    @Binding var linkedSupplier: String?
    @StateObject private var directory: SupplierLinkDirectory

    init(viewModel: AdminSupplierViewModel, supplier: AdminSupplier, linkedSupplier: Binding<String?>) {
        self.supplier = supplier
        _linkedSupplier = linkedSupplier
        _directory = StateObject(wrappedValue: SupplierLinkDirectory(session: viewModel.matchSession(supplier)))
    }

    var body: some View {
        Section("Fichas vinculadas") {
            if directory.busy { ProgressView("Consultando vínculos…") }
            if let message = directory.errorMessage {
                Text(message)
                Button("Reintentar") { Task { await reload() } }
            } else if let primary = directory.primary {
                if directory.isAlias {
                    Text("Ficha de consulta. Para pedidos nuevos, busca la ficha principal.")
                    LabeledContent("Principal", value: primary.name)
                    Text(primary.id).textSelection(.enabled)
                } else if directory.aliases.isEmpty {
                    Text("Sin vínculos registrados.").foregroundStyle(.secondary)
                } else {
                    Text("Este es el proveedor principal.")
                }
                ForEach(directory.aliases) { alias in
                    LabeledContent(alias.name, value: alias.id)
                }
                if directory.nextCursor != nil {
                    Button("Ver más fichas") { Task { await directory.load(more: true) } }.disabled(directory.busy)
                }
            }
        }
        .task { await reload() }
        .onDisappear { directory.clear() }
    }
    private func reload() async {
        await directory.load()
        if directory.primary != nil { linkedSupplier = directory.isAlias ? supplier.id : nil }
    }
}
