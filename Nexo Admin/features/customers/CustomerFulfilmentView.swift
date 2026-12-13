import SwiftUI

struct CustomerFulfilmentView: View {
    let reference: String
    let order: CustomerSalesOrder
    let line: CustomerSalesLine
    let origin: APICommandContext
    let client: AdminCustomerDirectoryClient
    var shipment=false
    @Environment(\.scenePhase) private var phase
    @StateObject private var model=SalesDeliveryModel()
    @State private var cursors=[UUID]()
    @State private var chosen: SalesOrderProof?
    @State private var quantity=""
    @State private var reason=""
    @State private var ask=false

    private var title: String {
        if shipment { return "Envío ya entregado" }
        return line.kind == .product ? "Retiro del cliente" : "Servicio realizado"
    }
    private var unit: String { line.baseUnit.map { " "+$0 } ?? "" }
    private var entry: String { reason.trimmingCharacters(in:.whitespacesAndNewlines) }
    private var selection: SalesDeliverySelection? {
        guard let chosen,(chosen.shipment != nil)==shipment,let q=CountWire.normalized(quantity,scale:12) else { return nil }
        let value=SalesDeliverySelection(customer:reference,order:order,line:line,proof:chosen,quantity:q)
        return value.eligible ? value : nil
    }
    var body: some View {
        Form {
            if phase == .active {
                Section("Pedido") {
                    Text(verbatim:order.label)
                    Text(verbatim:line.description).font(.headline)
                    LabeledContent("Línea",value:String(line.number))
                }
                if let result=model.receipt {
                    Section("Registro confirmado") {
                        if let verified=result.impact.proposal.proof.shipment { shipmentDetails(verified) }
                        LabeledContent("Cantidad",value:result.impact.proposal.quantity+unit)
                        LabeledContent("Pendiente",value:result.result.backordered+unit)
                        LabeledContent("Estado del pedido",value:result.result.order.status.title)
                        Text(verbatim:result.result.fulfilment.uuidString.lowercased()).textSelection(.enabled)
                        Text("Vuelve a la lista y actualiza el pedido para comprobar su historial.")
                    }
                } else if let review=model.review { reviewSection(review) }
                else if let page=model.page { form(page).disabled(model.busy) }
                if model.busy { ProgressView("Consultando…") }
                if let message=model.message { Text(message).foregroundStyle(.orange) }
                if !model.busy && model.pending==nil && model.receipt==nil {
                    Button(model.review==nil ? "Actualizar documentos" : "Cambiar selección") { reload(reset:true) }
                }
            }
        }
        .navigationTitle(title)
        .privacySensitive()
        .task(id:phase) {
            if phase == .active { await model.load(reference,order,cursors.last,origin,client,shipment:shipment ? line : nil) }
            else { ask=false; reason=""; chosen=nil; quantity=""; model.clear() }
        }
        .confirmationDialog("¿Registrar este cumplimiento?",isPresented:$ask,titleVisibility:.visible) {
            Button("Registrar") { submit(entry) }
            Button("Cancelar",role:.cancel) {}
        } message: {
            if let value=model.selection { Text(verbatim:title+" · "+value.quantity+unit+" · "+order.label) }
        }
    }

    @ViewBuilder private func form(_ page: SalesProofPage) -> some View {
        Section("Cantidad en unidad base") {
            LabeledContent("Pendiente",value:line.remaining+unit)
            TextField("Cantidad realizada",text:$quantity).keyboardType(.decimalPad)
            if !quantity.isEmpty && chosen != nil && selection==nil {
                Text("Usa una cantidad positiva que no supere lo pendiente.").foregroundStyle(.orange)
            }
        }
        Section("Comprobante del pedido") {
            if shipment {
                Text("Usa la cantidad que figura en la constancia de entrega. Cada comprobante se puede registrar una sola vez.")
            } else { Text("Selecciona el documento de esta operación. Verifica su huella antes de confirmar.") }
            if page.proofs.isEmpty {
                if shipment { Text("No hay constancias de entrega aptas para esta línea. Revisa el envío en Logística.") }
                else { Text("No hay documentos disponibles. El pedido necesita un adjunto verificado, inmutable y aún sin utilizar.") }
            }
            ForEach(page.proofs) { proof in
                Button { chosen=proof } label: {
                    HStack {
                        Image(systemName:chosen==proof ? "checkmark.circle.fill" : "circle")
                        VStack(alignment:.leading) {
                            if let verified=proof.shipment { shipmentDetails(verified) }
                            Text(proof.media+" · "+String(proof.size)+" bytes")
                            if let date=creditHistoryDate(proof.attachedAt) { Text(date,format:.dateTime.day().month().year().hour().minute()) }
                            Text(verbatim:proof.checksum).font(.caption.monospaced()).multilineTextAlignment(.leading)
                        }
                    }
                }
            }
            if let after=page.nextCursor { Button("Más documentos") { cursors.append(after); reload() } }
            if !cursors.isEmpty { Button("Documentos anteriores") { cursors.removeLast(); reload() } }
        }
        Button("Revisar cantidades y comprobante") {
            if let selection { Task { await model.preview(selection,origin,client) } }
        }.disabled(selection==nil)
    }

    @ViewBuilder private func shipmentDetails(_ proof: VerifiedShipmentProof) -> some View {
        Text(verbatim:proof.shipment+" · "+proof.delivery).font(.headline)
        if let date=creditHistoryDate(proof.deliveredAt) {
            LabeledContent("Entrega comprobada") { Text(date,format:.dateTime.day().month().year().hour().minute()) }
        }
    }

    @ViewBuilder private func reviewSection(_ review: SalesDeliveryReview) -> some View {
        let value=review.impact.proposal
        Section("Resultado previsto") {
            if let verified=value.proof.shipment {
                shipmentDetails(verified)
                Text("Se registrará el cumplimiento comercial. La solicitud de enlace quedará pendiente. Se conserva la entrega de Logística.")
            }
            LabeledContent("Pendiente actual",value:value.before+unit)
            LabeledContent("Cantidad a registrar",value:value.quantity+unit)
            LabeledContent("Pendiente posterior",value:value.remaining+unit)
            LabeledContent("Estado posterior",value:value.statusAfter.title)
            Text(verbatim:value.proof.checksum).font(.caption.monospaced()).textSelection(.enabled)
            Text("El registro conserva la evidencia. No crea movimientos de inventario, ventas ni cobros.")
        }
        if review.canConfirm {
            Section("Declaración del responsable") {
                if let pending=model.pending {
                    Text(verbatim:pending.reason)
                    if !model.busy {
                        Text(verbatim:pending.key.uuidString.lowercased()).font(.caption).textSelection(.enabled)
                        Button("Reintentar la misma solicitud") { submit(pending.reason) }
                    }
                } else {
                    Text("Confirma únicamente lo que ya se realizó y consta en el comprobante.")
                    TextField("Motivo, de 3 a 500 caracteres",text:$reason,axis:.vertical)
                    Button("Confirmar registro…") { ask=true }.disabled(!SalesActionWire.reason(entry) || model.busy)
                }
            }
        } else {
            Section("Pendiente de revisión") { ForEach(review.impact.issues,id:\.rawValue) { Text($0.title) } }
        }
    }

    private func reload(reset: Bool=false) {
        guard model.pending==nil else { return }
        if reset { cursors=[] }
        let after=cursors.last
        chosen=nil; reason=""
        Task { await model.load(reference,order,after,origin,client,shipment:shipment ? line : nil) }
    }

    private func submit(_ reason: String) {
        guard phase == .active else { return }
        Task { await model.confirm(reason,origin,client) }
    }
}
