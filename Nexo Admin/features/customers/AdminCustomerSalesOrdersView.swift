import SwiftUI

struct AdminCustomerSalesOrdersView: View {
    let reference: String
    let client: AdminCustomerDirectoryClient
    let origin: APICommandContext
    let allowed: Bool

    @Environment(\.scenePhase) private var phase
    @State private var cursors=[UUID]()
    @State private var result: SalesOrderPage?
    @State private var error=false
    @State private var refresh=0

    private struct Query: Equatable {
        let ref: String
        let account: APICommandContext
        let before: UUID?
        let active: Bool
        let refresh: Int
    }
    var body: some View {
        let query=Query(ref:reference,account:origin,before:cursors.last,active:phase == .active && allowed,refresh:refresh)
        List {
            if query.active {
                if let result,result.cursor==query.before,result.customer==reference {
                    if result.orders.isEmpty { Text("Este cliente no tiene pedidos registrados.") }
                    ForEach(result.orders) { order in
                        NavigationLink {
                            CustomerOrderLinesView(reference:reference,client:client,origin:origin,order:order)
                                .id(order.id)
                        } label: {
                            VStack(alignment:.leading,spacing:6) {
                                Text(verbatim:order.label).font(.headline)
                                Text(order.status.title+" · "+order.currency+" "+order.amount)
                                if let date=creditHistoryDate(order.createdAt) {
                                    Text(date,format:.dateTime.day().month().year().hour().minute()).font(.caption)
                                }
                            }
                        }
                    }
                    if let next=result.nextCursor { Button("Pedidos anteriores") { cursors.append(next) } }
                } else if error { Text("No se pudieron consultar los pedidos. Revisa tu acceso y vuelve a intentar.") }
                else { ProgressView("Consultando pedidos…") }
                if !cursors.isEmpty { Button("Pedidos más recientes") { cursors.removeLast() } }
                Button("Actualizar pedidos") { cursors=[]; refresh+=1 }
            } else if !allowed { Text("La consulta requiere acceso completo al negocio.") }
        }
        .navigationTitle("Pedidos y entregas")
        .privacySensitive()
        .task(id:query) {
            result=nil; error=false
            guard query.active else { return }
            do {
                let page=try await client.salesOrders(reference,before:query.before,origin:origin)
                guard !Task.isCancelled else { return }
                result=page
            } catch { if !Task.isCancelled { self.error=true } }
        }
    }
}

struct CustomerOrderLinesView: View {
    let reference: String
    let client: AdminCustomerDirectoryClient
    let origin: APICommandContext
    let order: CustomerSalesOrder

    @Environment(\.scenePhase) private var phase
    @State private var cursors=[UUID]()
    @State private var result: SalesLinesPage?
    @State private var error=false
    @State private var refresh=0

    private struct Query: Equatable {
        let ref: String
        let account: APICommandContext
        let order: CustomerSalesOrder
        let after: UUID?
        let active: Bool
        let refresh: Int
    }
    var body: some View {
        let query=Query(ref:reference,account:origin,order:order,after:cursors.last,active:phase == .active,refresh:refresh)
        List {
            if query.active {
                if let result,result.cursor==query.after,result.customer==reference,result.order==order {
                    orderSummary
                    if order.status == .approved && query.after==nil {
                        Section("Confirmación") {
                            NavigationLink("Revisar para confirmar") {
                                AdminSalesConfirmationView(reference:reference,order:order,origin:origin,client:client)
                                    .id([reference,origin.organizationId,origin.userId,origin.sessionId,order.id.uuidString,String(order.version)])
                            }
                        }
                    }
                    if order.lines==0 { Text("El pedido aún no tiene líneas.") }
                    ForEach(result.lines) { value in line(value) }
                    if let next=result.nextCursor { Button("Líneas siguientes") { cursors.append(next) } }
                } else if error {
                    Text("El pedido cambió o no está disponible. Actualiza la lista de pedidos o vuelve a consultar esta página.")
                    Button("Reintentar") { refresh+=1 }
                } else { ProgressView("Consultando líneas…") }
                if !cursors.isEmpty { Button("Líneas anteriores") { cursors.removeLast() } }
            }
        }
        .navigationTitle("Detalle del pedido")
        .privacySensitive()
        .task(id:query) {
            result=nil; error=false
            guard query.active else { return }
            do {
                let page=try await client.salesLines(reference,order:order,after:query.after,origin:origin)
                guard !Task.isCancelled else { return }
                result=page
            } catch { if !Task.isCancelled { self.error=true } }
        }
    }

    @ViewBuilder private var orderSummary: some View {
        Section("Pedido") {
            Text(verbatim:order.label).textSelection(.enabled)
            LabeledContent("Estado",value:order.status.title)
            LabeledContent("Origen",value:order.sourceTitle)
            LabeledContent("Aprobación",value:order.approvalTitle)
            LabeledContent("Crédito",value:order.creditTitle)
            LabeledContent("Condición pactada",value:order.terms+" · "+String(order.days)+" días")
            LabeledContent("Total del pedido",value:order.currency+" "+order.amount)
            if let date=order.requestedDate { LabeledContent("Fecha solicitada",value:date) }
            LabeledContent("Versión",value:String(order.version))
        }
    }

    @ViewBuilder private func line(_ value: CustomerSalesLine) -> some View {
        Section(String(value.number)+" · "+value.kind.title) {
            Text(verbatim:value.description).font(.headline)
            LabeledContent("Cantidad original",value:value.source+" "+(value.sourceUnit ?? ""))
            if let date=value.requestedDate { LabeledContent("Fecha solicitada",value:date) }
            if let unit=value.baseUnit { LabeledContent("Unidad base",value:unit+" · v"+String(value.baseVersion)) }
            if value.conversion == .snapshot {
                LabeledContent("Regla de conversión",value:"v"+String(value.ruleVersion))
                if let id=value.snapshotId { Text(verbatim:id.uuidString.lowercased()).font(.caption).textSelection(.enabled) }
            } else if value.conversion == .unverified { Text("La conversión no se pudo verificar.").foregroundStyle(.orange) }
            else if value.conversion == .unspecified { Text("Sin unidad registrada.").font(.caption) }
            LabeledContent("Pedido en unidades base",value:value.ordered)
            LabeledContent("Cumplido",value:value.fulfilled)
            LabeledContent("Cancelado",value:value.cancelled)
            LabeledContent("Pendiente",value:value.remaining)
            if value.backordered != "0" { LabeledContent("Pendiente registrado en cartera de pedidos",value:value.backordered) }
            if value.kind == .product {
                LabeledContent("Reserva registrada",value:value.reserved)
                LabeledContent("Reserva vigente",value:value.liveReservation)
                if value.missingReservation { Text("La reserva vigente no cubre la cantidad pendiente.").foregroundStyle(.orange) }
            }
            if value.fulfilled != value.documented {
                LabeledContent("Cumplimiento documentado",value:value.documented)
                Text("Revisa la diferencia con los comprobantes.").foregroundStyle(.orange)
            }
            if value.kind == .product {
                NavigationLink("Envíos y comprobantes") {
                    SalesShipmentsView(reference:reference,order:order,line:value,origin:origin,client:client)
                        .id([origin.organizationId,origin.userId,origin.sessionId,order.id.uuidString,value.id.uuidString,
                             String(order.version),String(value.version)])
                }
            }
            if value.shipmentsPending>0 { LabeledContent("Envíos sin entrega confirmada",value:String(value.shipmentsPending)) }
            if value.shipmentsDelivered>0 { LabeledContent("Envíos entregados",value:String(value.shipmentsDelivered)) }
            if value.pickups>0 { LabeledContent("Retiros",value:String(value.pickups)) }
            if value.services>0 { LabeledContent("Servicios realizados",value:String(value.services)) }
            if value.handoffIssues>0 { LabeledContent("Entregas por revisar",value:String(value.handoffIssues)).foregroundStyle(.orange) }
            if [.confirmed,.partial].contains(order.status), value.remaining != "0", value.kind != .fee {
                if value.kind == .product {
                    NavigationLink("Registrar envío ya entregado") {
                        CustomerFulfilmentView(reference:reference,order:order,line:value,origin:origin,client:client,shipment:true)
                            .id([origin.organizationId,origin.userId,origin.sessionId,order.id.uuidString,value.id.uuidString,
                                 String(order.version),String(value.version),"shipment"])
                    }
                }
                NavigationLink(value.kind == .product ? "Registrar retiro" : "Registrar servicio realizado") {
                    CustomerFulfilmentView(reference:reference,order:order,line:value,origin:origin,client:client)
                        .id([origin.organizationId,origin.userId,origin.sessionId,order.id.uuidString,value.id.uuidString,
                             String(order.version),String(value.version)])
                }
            }
        }
    }
}
