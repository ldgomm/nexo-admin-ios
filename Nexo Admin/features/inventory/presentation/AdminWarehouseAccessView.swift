import SwiftUI

struct AdminWarehouseAccessDirectoryView: View {
    @ObservedObject var inventory: AdminInventoryViewModel
    let branchId, branchName: String
    let client: AdminWarehouseAccessClient
    let origin: APICommandContext
    @Environment(\.scenePhase) private var scene
    @State private var search = ""

    private var authorized: Bool {
        scene == .active && inventory.selectedBranchId == branchId && inventory.warehouseRegistration != nil &&
            (try? client.context()) == origin
    }

    var body: some View {
        List {
            if authorized {
                Section(branchName) {
                    switch inventory.warehouseDirectory {
                    case .loading: ProgressView("Cargando bodegas…")
                    case .failed(let message):
                        Text(message)
                        Button("Reintentar") { Task { await inventory.loadWarehouses() } }
                    case .ready(let rows):
                        let visible = rows.filter { $0.branchId == branchId &&
                            (search.isEmpty || $0.name.localizedStandardContains(search) || $0.code.localizedStandardContains(search)) }
                        if visible.isEmpty {
                            Text(search.isEmpty ? "Esta sucursal no tiene bodegas activas." : "Ninguna bodega coincide con la búsqueda.")
                        }
                        ForEach(visible) { row in
                            NavigationLink(row.name + " · " + row.code) {
                                AdminWarehouseAccessDetail(inventory: inventory, selection: .init(branchId: branchId, warehouseId: row.id),
                                                           client: client, origin: origin)
                                    .id([branchId,row.id,origin.organizationId,origin.userId,origin.sessionId])
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Permisos operativos")
        .searchable(text: $search, prompt: "Nombre o código de bodega")
        .task(id: authorized) { if authorized { await inventory.loadWarehouses() } }
        .refreshable { if authorized { await inventory.loadWarehouses() } }
        .privacySensitive()
    }
}

private struct AdminWarehouseAccessDetail: View {
    @ObservedObject var inventory: AdminInventoryViewModel
    let selection: WarehouseDefaultSelection
    let client: AdminWarehouseAccessClient
    let origin: APICommandContext
    @StateObject private var model = AdminWarehouseAccessModel()
    @Environment(\.scenePhase) private var scene

    private var authorized: Bool {
        scene == .active && inventory.selectedBranchId == selection.branchId && inventory.warehouseRegistration != nil &&
            (try? client.context()) == origin
    }

    private func refresh() async {
        if authorized { await model.load(selection, client: client, origin: origin) }
        else { model.clear() }
    }

    var body: some View {
        List {
            if authorized {
                NavigationLink("Administrar permisos de colaboradores") {
                    AdminWarehouseHandlingView(inventory: inventory, selection: selection,
                        client: AdminWarehouseHandlingClient(apiClient: client.apiClient), origin: origin)
                }
                switch model.state {
                case .loading: ProgressView("Consultando permisos…")
                case .failed(let message):
                    Text(message)
                    Button("Reintentar") { Task { await refresh() } }
                case .ready(let report):
                    Section {
                        LabeledContent("Bodega", value: report.warehouseName + " · " + report.warehouseCode)
                        if let date = report.evaluatedAt { LabeledContent("Consultado", value: date.formatted(date: .abbreviated, time: .shortened)) }
                        if report.operations.allSatisfy({ $0.operators == 0 }) {
                            Text("Esta bodega no tiene asignaciones operativas vigentes.")
                        }
                    } footer: { Text("Una persona puede tener permisos para toda la bodega y también para ubicaciones específicas.") }
                    ForEach(report.operations) { row in
                        Section(row.operation.title) {
                            if row.operators == 0 { Text("Sin asignaciones").foregroundStyle(.secondary) }
                            else {
                                LabeledContent("Personas distintas", value: String(row.operators))
                                LabeledContent("Con acceso a toda la bodega", value: String(row.warehouseOperators))
                                LabeledContent("Con acceso por ubicación", value: String(row.locationOperators))
                                LabeledContent("Ubicaciones con asignación específica", value: String(row.locations))
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Cobertura de permisos")
        .task(id: authorized) { await refresh() }
        .onDisappear { model.clear() }
        .refreshable { await refresh() }
        .privacySensitive()
    }
}
