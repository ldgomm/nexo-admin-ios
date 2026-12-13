import SwiftUI

struct AdminSalesConfirmationView: View {
    let reference: String
    let order: CustomerSalesOrder
    let origin: APICommandContext
    let client: AdminCustomerDirectoryClient

    @Environment(\.scenePhase) private var phase
    @StateObject private var model=SalesConfirmationModel()
    @State private var reason=""
    @State private var ask=false

    private var entry: String { reason.trimmingCharacters(in:.whitespacesAndNewlines) }
    var body: some View {
        Form {
            if phase == .active {
                if let receipt=model.receipt {
                    Section("Pedido confirmado") {
                        Text(verbatim:receipt.order.label).font(.headline)
                        LabeledContent("Versión",value:String(receipt.result.order.version))
                        Text(verbatim:receipt.reason)
                        Text(verbatim:receipt.auditId.uuidString.lowercased()).font(.caption).textSelection(.enabled)
                        Text("Vuelve a la lista y actualiza los pedidos para ver el nuevo estado.")
                    }
                } else if let review=model.review {
                    Section("Antes de confirmar") {
                        Text(verbatim:review.order.label).font(.headline)
                        LabeledContent("Total",value:order.currency+" "+order.amount)
                        LabeledContent("Condición",value:order.terms+" · "+String(order.days)+" días")
                        LabeledContent("Aprobación",value:order.approvalTitle)
                        LabeledContent("Crédito",value:order.creditTitle)
                        LabeledContent("Líneas pendientes",value:String(review.impact.openLines))
                        LabeledContent("Líneas de producto",value:String(review.impact.products))
                        LabeledContent("Conversiones verificadas",value:String(review.impact.converted))
                    }
                    if review.canConfirm {
                        Section("Confirmar el pedido completo") {
                            Text("La confirmación conserva las reservas. Las entregas, los cobros y los movimientos de stock se registran por separado.")
                            if let pending=model.pending {
                                Text(verbatim:pending.reason)
                                if !model.busy {
                                    Text(verbatim:pending.key.uuidString.lowercased()).font(.caption).textSelection(.enabled)
                                    Button("Reintentar la misma confirmación") { submit(pending.reason) }
                                }
                            } else {
                                TextField("Motivo de la confirmación",text:$reason,axis:.vertical).lineLimit(2...5)
                                Text("Usa entre 3 y 500 caracteres en una sola línea.").font(.caption)
                                Button("Confirmar pedido…") { ask=true }
                                    .disabled(!SalesActionWire.reason(entry) || model.busy)
                            }
                        }
                    } else {
                        Section("Pendiente de revisión") {
                            ForEach(review.impact.issues,id:\.rawValue) { Text($0.title) }
                            Button("Revisar de nuevo") { load() }.disabled(model.busy)
                        }
                    }
                }
                if model.busy { ProgressView(model.pending==nil ? "Revisando pedido…" : "Comprobando resultado…") }
                if let message=model.message {
                    Section {
                        Text(message)
                        if model.pending==nil { Button("Actualizar revisión") { load() }.disabled(model.busy) }
                    }
                }
            }
        }
        .navigationTitle("Confirmar pedido")
        .privacySensitive()
        .task(id:phase) {
            if phase == .active { await model.load(reference,order,origin,client) }
            else { ask=false; reason=""; model.resetReview() }
        }
        .confirmationDialog("¿Confirmar el pedido completo?",isPresented:$ask,titleVisibility:.visible) {
            Button("Confirmar pedido") { submit(entry) }
            Button("Cancelar",role:.cancel) {}
        } message: { Text(verbatim:order.label+" · "+order.currency+" "+order.amount) }
    }

    private func load() { Task { await model.load(reference,order,origin,client) } }
    private func submit(_ value: String) {
        guard phase == .active else { return }
        Task { await model.confirm(reason:value,origin:origin,client:client) }
    }
}
