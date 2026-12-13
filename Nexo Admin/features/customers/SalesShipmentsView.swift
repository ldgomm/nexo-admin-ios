import SwiftUI

struct OrderShipment: Decodable,Identifiable,Sendable {
    enum Status: String,Decodable,Sendable {
        case review="REVIEW",cancelled="CANCELLED",failed="FAILED",returned="RETURNED",delivered="DELIVERED"
        case unlinked="UNLINKED",inTransit="IN_TRANSIT",scheduled="SCHEDULED"
        var title: String {
            switch self {
            case .review:return "Datos por verificar"
            case .cancelled:return "Envío cancelado"
            case .failed:return "Entrega fallida"
            case .returned:return "Devuelto"
            case .delivered:return "Entrega comprobada"
            case .unlinked:return "Sin vínculo verificable"
            case .inTransit:return "En tránsito"
            case .scheduled:return "Entrega programada"
            }
        }
    }
    let id: UUID
    let quantity,recordedAt: String
    let status: Status
    let handoff,shipment,delivery,scheduledAt,deliveredAt: String?

    var handoffTitle: String {
        switch handoff {
        case "REQUESTED": return "Solicitado"
        case "ACCEPTED": return "Aceptado"
        case "IN_TRANSIT": return "En tránsito"
        case "DELIVERED": return "Registrado como entregado"
        case "FAILED": return "Fallido"
        case "CANCELLED": return "Cancelado"
        default: return "Sin registro"
        }
    }
    var valid: Bool {
        guard let amount=CountWire.unsigned(quantity),amount>0,creditHistoryDate(recordedAt) != nil,
              handoff.map({ ["REQUESTED","ACCEPTED","IN_TRANSIT","DELIVERED","FAILED","CANCELLED"].contains($0) }) ?? true,
              handoff != nil || status == .review,
              (shipment != nil)==(delivery != nil),(delivery != nil)==(scheduledAt != nil),
              (status == .delivered)==(deliveredAt != nil),
              [scheduledAt,deliveredAt].compactMap({$0}).allSatisfy({creditHistoryDate($0) != nil}),
              [shipment,delivery].compactMap({$0}).allSatisfy({ !$0.isEmpty && $0.rangeOfCharacter(from:.controlCharacters)==nil })
        else { return false }
        if status == .unlinked { return delivery==nil && handoff != "DELIVERED" }
        if [.delivered,.scheduled,.inTransit,.returned].contains(status) && delivery==nil { return false }
        if handoff=="DELIVERED" && [.scheduled,.inTransit].contains(status) { return false }
        if handoff=="CANCELLED" && status != .cancelled { return false }
        if handoff=="FAILED" && ![.failed,.cancelled].contains(status) { return false }
        return true
    }
}

struct SalesShipmentsPage: Decodable, Sendable {
    let readOnly: Bool
    let customer: String
    let order: CustomerSalesOrder
    let line: UUID
    let lineVersion: Int
    let cursor,nextCursor: UUID?
    let shipments: [OrderShipment]
    func valid(_ ref: String,_ expected: CustomerSalesOrder,_ row: CustomerSalesLine,_ after: UUID?) -> Bool {
        guard readOnly,customer==ref,expected==order,order.valid,row.kind == .product,row.valid,
              row.id==line,row.version==lineVersion,cursor==after,shipments.count<=20,
              nextCursor==nil || (shipments.count==20 && nextCursor==shipments.last?.id)
        else { return false }
        var previous=after?.uuidString
        for shipment in shipments {
            if !shipment.valid || (previous.map { $0>=shipment.id.uuidString } ?? false) { return false }
            previous=shipment.id.uuidString
        }
        return true
    }
}

extension AdminCustomerDirectoryClient {
    static let salesShipmentsPath=path+"/sales-order-shipments"
    func orderShipments(_ ref: String,_ order: CustomerSalesOrder,_ line: CustomerSalesLine,_ after: UUID?,
                        _ origin: APICommandContext) async throws -> SalesShipmentsPage {
        try matchContext(origin)
        guard Self.validRef(ref),order.valid,line.valid,line.kind == .product else { throw APICommandError.invalidRequest }
        var items=[URLQueryItem(name:"customer",value:ref),.init(name:"order",value:order.id.uuidString.lowercased()),
                   .init(name:"version",value:String(order.version)),.init(name:"line",value:line.id.uuidString.lowercased()),
                   .init(name:"lineVersion",value:String(line.version))]
        if let after { items.append(.init(name:"after",value:after.uuidString.lowercased())) }
        var endpoint=APIEndpoint(path:Self.salesShipmentsPath,method:.get,queryItems:items,requiresOrganization:true)
        endpoint.readContext=origin
        let page: SalesShipmentsPage=try await apiClient.send(endpoint)
        try matchContext(origin)
        guard page.valid(ref,order,line,after) else { throw AppError.decoding("La información de envíos no coincide con la línea.") }
        return page
    }
}

struct SalesShipmentsView: View {
    let reference: String
    let order: CustomerSalesOrder
    let line: CustomerSalesLine
    let origin: APICommandContext
    let client: AdminCustomerDirectoryClient
    @Environment(\.scenePhase) private var phase
    @State private var page: SalesShipmentsPage?
    @State private var error=false
    @State private var cursors=[UUID]()
    @State private var refresh=0
    private struct Query: Equatable {
        let origin: APICommandContext
        let active: Bool
        let after: UUID?
        let refresh: Int
    }
    var body: some View {
        let query=Query(origin:origin,active:phase == .active,after:cursors.last,refresh:refresh)
        List {
            if query.active {
                if let page,page.cursor==query.after,page.order==order,page.line==line.id {
                    Section("Pedido") {
                        Text(verbatim:order.label).font(.headline)
                        Text(verbatim:line.description)
                        Text("El estado del traspaso comercial y la prueba de entrega de Logística se verifican por separado.")
                            .font(.caption)
                    }
                    if page.shipments.isEmpty { Text("Esta línea no tiene envíos registrados.") }
                    ForEach(page.shipments) { item in entry(item) }
                    if let next=page.nextCursor { Button("Más envíos") { cursors.append(next) } }
                } else if error {
                    Text("Actualiza los pedidos y vuelve a comprobar los envíos. Verifica también el acceso a la organización.")
                } else { ProgressView("Buscando envíos…") }
                if !cursors.isEmpty { Button("Anteriores") { cursors.removeLast() } }
                Button("Actualizar envíos") { cursors=[]; refresh+=1 }
            }
        }
        .navigationTitle("Envíos y comprobantes")
        .privacySensitive()
        .task(id:query) {
            page=nil;error=false
            guard query.active else { return }
            do {
                let result=try await client.orderShipments(reference,order,line,query.after,origin)
                guard !Task.isCancelled else { return }
                page=result
            } catch { if !Task.isCancelled { self.error=true } }
        }
    }

    @ViewBuilder private func entry(_ value: OrderShipment) -> some View {
        Section(value.status.title) {
            if let ref=value.shipment { LabeledContent("Envío",value:ref).textSelection(.enabled) }
            if let ref=value.delivery { LabeledContent("Entrega",value:ref).textSelection(.enabled) }
            LabeledContent("Cantidad",value:value.quantity+" "+(line.baseUnit ?? ""))
            LabeledContent("Traspaso comercial",value:value.handoffTitle)
            timestamp("Registro",value.recordedAt)
            timestamp("Programada",value.scheduledAt)
            timestamp("Entrega comprobada",value.deliveredAt)
            if [.unlinked,.review].contains(value.status) {
                Text("No se pudo confirmar la entrega con un vínculo único y un comprobante válido.").foregroundStyle(.orange)
            }
        }
    }
    @ViewBuilder private func timestamp(_ name: String,_ time: String?) -> some View {
        if let time,let date=creditHistoryDate(time) {
            LabeledContent(name) { Text(date,format:.dateTime.day().month().year().hour().minute()) }
        }
    }
}
