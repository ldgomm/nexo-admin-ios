import SwiftUI

struct AdminWarehousePhysicalLocationView: View {
    @ObservedObject var inventory: AdminInventoryViewModel
    let branchId, branchName: String
    let client: AdminWarehousePhysicalClient
    let origin: APICommandContext
    @StateObject private var model = AdminWarehousePhysicalModel()
    @Environment(\.scenePhase) private var scene
    @Environment(\.dismiss) private var dismiss
    @State private var selected: WarehouseDefaultSelection?
    @State private var snapshot: WarehousePhysicalSnapshot?
    @State private var issue: String?
    @State private var aisle = ""
    @State private var bin = ""
    @State private var query = ""
    @State private var request = UUID()

    private var authorized: Bool {
        scene == .active && inventory.selectedBranchId == branchId && inventory.warehouseRegistration != nil && (try? client.context()) == origin
    }
    private var proposed: WarehousePhysicalAddress {
        .init(aisle: aisle.trimmingCharacters(in:.whitespacesAndNewlines), bin: bin.trimmingCharacters(in:.whitespacesAndNewlines))
    }
    private func reset() {
        request = UUID()
        selected = nil; snapshot = nil; issue = nil; aisle = ""; bin = ""
    }
    @MainActor private func read(_ choice: WarehouseDefaultSelection) async {
        reset(); selected = choice
        let ticket = request
        do {
            let current = try await client.read(choice, origin: origin)
            guard authorized, ticket == request, !Task.isCancelled else { return }
            snapshot = current; aisle = current.address.aisle; bin = current.address.bin
        } catch {
            guard authorized, ticket == request, !Task.isCancelled else { return }
            issue = error as? AppError == .notFound ? "La bodega ya no está disponible." : "No se pudo consultar la ubicación."
        }
    }
    private func addressRows(_ value: WarehousePhysicalAddress) -> some View {
        Group {
            LabeledContent("Pasillo", value: value.aisle.isEmpty ? "Sin registrar" : value.aisle)
            LabeledContent("Casillero", value: value.bin.isEmpty ? "Sin registrar" : value.bin)
        }
    }

    var body: some View {
        List {
            if authorized {
                if let review = model.review {
                    Section(branchName) { Text(review.current.warehouseName + " · " + review.current.warehouseCode) }
                    if let receipt = model.receipt {
                        Section("Ubicación guardada") { addressRows(receipt.applied) }
                        Button("Listo") { dismiss() }
                    } else {
                        Section(model.uncertain ? "Ubicación al revisar" : "Ubicación registrada") { addressRows(review.current.address) }
                        Section("Ubicación propuesta") { addressRows(review.proposed) }
                        if review.reviewToken != nil {
                            Button(model.uncertain ? "Reintentar confirmación" : "Confirmar ubicación") {
                                Task {
                                    await model.confirm(client: client, origin: origin)
                                    if authorized, model.review == nil, model.receipt == nil {
                                        await read(review.current.selection)
                                    }
                                }
                            }.disabled(model.busy)
                        } else {
                            Text(review.current.state == .unavailable ? "La ficha no admite cambios." : "La ubicación ya coincide con la propuesta.")
                        }
                        if !model.uncertain {
                            Button("Volver a la ficha") {
                                model.editReview()
                                Task { await read(review.current.selection) }
                            }.disabled(model.busy)
                        }
                    }
                } else if let choice = selected {
                    if let snapshot {
                        Section(branchName) {
                            LabeledContent("Bodega", value: snapshot.warehouseName + " · " + snapshot.warehouseCode)
                            if snapshot.state == .unavailable { Text("La ficha de esta bodega no está disponible para edición.") }
                            else if snapshot.address == .empty { Text("Todavía no se ha registrado un pasillo ni un casillero.") }
                        }
                        if snapshot.state != .unavailable {
                            Section {
                                TextField("Pasillo", text: $aisle)
                                TextField("Casillero", text: $bin)
                            } footer: { Text("Completa al menos un campo. Cada uno admite hasta 64 caracteres.") }
                            Button("Revisar ubicación") { Task { await model.propose(choice,address:proposed,client:client,origin:origin) } }
                                .disabled(!proposed.canPropose || proposed == snapshot.address || model.busy)
                        }
                    } else if let issue {
                        Text(issue)
                        Button("Reintentar") { Task { await read(choice) } }
                    } else { ProgressView("Consultando ubicación…") }
                    Button("Elegir otra bodega") { reset() }.disabled(model.busy)
                } else {
                    Section(branchName) {
                        switch inventory.warehouseDirectory {
                        case .loading: ProgressView("Cargando bodegas…")
                        case .failed(let message):
                            Text(message)
                            Button("Reintentar") { Task { await inventory.loadWarehouses() } }
                        case .ready(let rows):
                            TextField("Buscar por nombre o código", text: $query)
                            let choices = rows.filter { $0.branchId == branchId && (query.isEmpty || $0.name.localizedStandardContains(query) || $0.code.localizedStandardContains(query)) }
                            if choices.isEmpty { Text(query.isEmpty ? "No hay bodegas activas." : "No se encontraron bodegas.") }
                            ForEach(choices) { row in
                                Button(row.name + " · " + row.code) { Task { await read(.init(branchId: branchId, warehouseId: row.id)) } }
                            }
                        }
                    }
                }
                if model.busy { ProgressView() }
                if let message = model.message { Text(message) }
            }
        }
        .navigationTitle("Ubicación física")
        .privacySensitive()
        .task(id: authorized) {
            if authorized {
                model.restore(branchId,client:client,origin:origin)
                if model.review == nil && selected == nil { await inventory.loadWarehouses() }
            } else { reset() }
        }
        .onDisappear { reset() }
    }
}
