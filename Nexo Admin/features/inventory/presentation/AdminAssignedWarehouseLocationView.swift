import SwiftUI

struct AdminAssignedWarehouseLocationView: View {
    @ObservedObject var inventory: AdminInventoryViewModel
    let selection: WarehouseDefaultSelection
    let reader: WarehousePhysicalReader
    let origin: APICommandContext
    var requiresSelectedWarehouse = true
    @StateObject private var model = AdminAssignedWarehouseLocationModel()
    @Environment(\.scenePhase) private var scene

    private var authorized: Bool {
        scene == .active && inventory.selectedBranchId == selection.branchId && (!requiresSelectedWarehouse || inventory.selectedWarehouse?.id == selection.warehouseId) &&
            inventory.personalWarehouseReader != nil &&
            (try? reader.context()) == origin
    }
    private func refresh() async {
        if authorized { await model.load(selection, reader: reader, origin: origin) }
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
        .navigationTitle("Ubicación de bodega")
        .privacySensitive()
        .task(id: authorized) { await refresh() }
        .refreshable { await refresh() }
        .onDisappear { model.clear() }
    }
}
