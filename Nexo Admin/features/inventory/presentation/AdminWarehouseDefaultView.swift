import SwiftUI

struct AdminWarehouseDefaultView: View {
    @ObservedObject var inventory: AdminInventoryViewModel
    let branchId, branchName: String
    let client: AdminWarehouseDefaultClient
    let origin: APICommandContext
    @StateObject private var model = AdminWarehouseDefaultModel()
    @Environment(\.scenePhase) private var scene

    private func label(_ row: WarehouseDefaultChoice) -> String { row.name + " · " + row.code }

    var body: some View {
        List {
            if scene == .active {
                if let review = model.review {
                    Section {
                        LabeledContent("Sucursal",value:review.result.branchName)
                        if model.receipt != nil {
                            LabeledContent("Bodega confirmada",value:label(review.result.proposed))
                        } else if review.result.reviewToken == nil {
                            Text(label(review.result.proposed) + " ya es la bodega predeterminada.")
                        } else {
                            LabeledContent(model.uncertain ? "Predeterminada al revisar" : "Actual",value:review.result.current.map(label) ?? "Sin asignar")
                            LabeledContent("Propuesta",value:label(review.result.proposed))
                            Button(model.uncertain ? "Reintentar cambio" : "Confirmar cambio") {
                                Task {
                                    await model.confirm(client:client,origin:origin)
                                    if model.receipt != nil { await inventory.loadWarehouses() }
                                }
                            }.disabled(model.busy)
                        }
                        if model.receipt == nil && !model.uncertain {
                            Button("Volver a elegir") { model.chooseAgain() }.disabled(model.busy)
                        }
                    } header: { Text(model.receipt == nil ? "Revisión" : "Cambio registrado") }
                } else {
                    Section {
                        switch inventory.warehouseDirectory {
                        case .loading: ProgressView("Cargando bodegas…")
                        case .failed(let message):
                            Text(message)
                            Button("Reintentar") { Task { await inventory.loadWarehouses() } }
                        case .ready(let rows):
                            if rows.isEmpty { Text("Esta sucursal aún no tiene bodegas activas.") }
                            ForEach(rows) { row in
                                Button {
                                    Task { await model.select(.init(branchId:branchId,warehouseId:row.id),client:client,origin:origin) }
                                } label: {
                                    HStack {
                                        Text(row.name + " · " + row.code)
                                        Spacer()
                                        if row.isDefault { Text("Predeterminada").font(.caption) }
                                    }
                                }.disabled(model.busy)
                            }
                        }
                    } header: { Text(branchName) } footer: {
                        Text("Elige la bodega que se mostrará como predeterminada en esta sucursal. Cada producto conserva su bodega asignada.")
                    }
                }
                if model.busy { ProgressView() }
                if let message = model.message { Text(message) }
            }
        }
        .refreshable { if model.review == nil && !model.busy { await inventory.loadWarehouses() } }
        .onAppear { model.restore(branchId: branchId, client: client, origin: origin) }
        .navigationTitle("Bodega predeterminada")
        .privacySensitive()
    }
}
