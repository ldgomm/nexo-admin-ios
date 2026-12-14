import SwiftUI

struct AdminAssignedWarehouseLocationView: View {
    @ObservedObject var inventory: AdminInventoryViewModel
    let selection: WarehouseDefaultSelection
    let reader: WarehousePhysicalReader
    let origin: APICommandContext
    var requiresSelectedWarehouse = true
    @StateObject private var model = AdminAssignedWarehouseLocationModel()
    @Environment(\.scenePhase) private var scene

    private struct RefreshKey: Equatable {
        let active: Bool
        let selection: WarehouseDefaultSelection
        let origin: APICommandContext
    }

    private var authorized: Bool {
        scene == .active && inventory.selectedBranchId == selection.branchId && (!requiresSelectedWarehouse || inventory.selectedWarehouse?.id == selection.warehouseId) &&
            inventory.personalWarehouseReader != nil &&
            (try? reader.context()) == origin
    }
    private func refresh() async {
        if authorized { await model.load(selection, reader: reader, origin: origin, includeOperations: true) }
        else { model.clear() }
    }

    var body: some View {
        List {
            if authorized {
                switch model.state {
                case .loading: ProgressView("Consultando ubicación…")
                case .denied: Text("No tienes acceso a la ubicación de esta bodega.")
                case .failed:
                    Text("No se pudo consultar la ubicación.")
                    Button("Reintentar") { Task { await refresh() } }
                case .ready(let row):
                    if row.selection == selection {
                        Section {
                            ForEach(model.operations) { term in
                                VStack(alignment:.leading, spacing:4) {
                                    Text(term.operation.title)
                                    if let end = term.validUntil {
                                        Text("Hasta " + end.formatted(date:.abbreviated,time:.standard))
                                            .font(.footnote).foregroundStyle(.secondary)
                                    } else {
                                        Text("Sin fecha de fin").font(.footnote).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        } header: {
                            Text("Mis operaciones vigentes")
                        } footer: {
                            Text("Solo se muestran asignaciones para toda la bodega. La consulta se actualiza al vencer una asignación o cada minuto.")
                        }
                        Section(row.warehouseName + " · " + row.warehouseCode) {
                            switch row.state {
                            case .absent: Text("Esta bodega todavía no tiene una ubicación registrada.")
                            case .unavailable: Text("La ficha de ubicación no está disponible.")
                            case .active:
                                LabeledContent("Pasillo", value: row.address.aisle.isEmpty ? "Sin registrar" : row.address.aisle)
                                LabeledContent("Casillero", value: row.address.bin.isEmpty ? "Sin registrar" : row.address.bin)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Ubicación de bodega")
        .privacySensitive()
        .task(id: RefreshKey(active:authorized, selection:selection, origin:origin)) { await refresh() }
        .refreshable { await refresh() }
        .onDisappear { model.clear() }
    }
}
