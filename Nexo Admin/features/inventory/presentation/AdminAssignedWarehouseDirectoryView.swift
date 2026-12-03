import SwiftUI

struct AdminAssignedWarehouseDirectoryView: View {
    @ObservedObject var inventory: AdminInventoryViewModel
    let branchId, branchName: String
    let reader: WarehousePhysicalReader
    let origin: APICommandContext
    @Environment(\.scenePhase) private var scene
    @StateObject private var model = AdminAssignedWarehouseDirectoryModel()
    @State private var search = ""

    private var authorized: Bool {
        scene == .active && inventory.selectedBranchId == branchId && inventory.personalWarehouseReader != nil &&
            (try? reader.context()) == origin
    }

    private func refresh() async {
        if authorized { await model.load(branch: branchId, client: .init(apiClient: reader.apiClient), origin: origin) }
        else { model.clear() }
    }

    var body: some View {
        List {
            if authorized {
                Section(branchName) {
                    switch model.state {
                    case .loading: ProgressView("Cargando bodegas…")
                    case .denied: Text("No tienes acceso al inventario de esta sucursal.")
                    case .failed:
                        Text("No se pudieron cargar tus bodegas.")
                        Button("Reintentar") { Task { await refresh() } }
                    case .ready(let rows):
                        let visible = rows.filter { search.isEmpty || $0.name.localizedStandardContains(search) || $0.code.localizedStandardContains(search) }
                        if rows.isEmpty {
                            Text("No tienes bodegas asignadas en esta sucursal.")
                        } else if visible.isEmpty {
                            Text("Ninguna bodega coincide con la búsqueda.")
                        }
                        ForEach(visible) { row in
                            NavigationLink(row.name + " · " + row.code) {
                                AdminAssignedWarehouseLocationView(inventory: inventory,
                                    selection: .init(branchId: branchId, warehouseId: row.id),
                                    reader: reader, origin: origin, requiresSelectedWarehouse: false)
                                    .id([branchId,row.id,origin.organizationId,origin.userId,origin.sessionId])
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Mis bodegas asignadas")
        .searchable(text: $search, prompt: "Nombre o código de bodega")
        .privacySensitive()
        .task(id: authorized) { await refresh() }
        .refreshable { await refresh() }
    }
}
