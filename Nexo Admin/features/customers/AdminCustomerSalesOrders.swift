import Foundation

struct CustomerSalesOrder: Decodable, Identifiable, Equatable, Sendable {
    enum Status: String, Decodable, Sendable {
        case draft="DRAFT", pending="PENDING_APPROVAL", approved="APPROVED", confirmed="CONFIRMED"
        case partial="PARTIALLY_FULFILLED", fulfilled="FULFILLED", cancelled="CANCELLED", expired="EXPIRED", hold="ON_HOLD"
        var title: String {
            switch self {
            case .draft: return "Borrador"
            case .pending: return "En aprobación"
            case .approved: return "Aprobado"
            case .confirmed: return "Confirmado"
            case .partial: return "Cumplimiento parcial"
            case .fulfilled: return "Cumplido"
            case .cancelled: return "Cancelado"
            case .expired: return "Vencido"
            case .hold: return "En espera"
            }
        }
    }
    let id: UUID
    let version: Int
    let status: Status
    let approval, credit, source, currency, amount, terms: String
    let days, lines: Int
    let reference, requestedDate: String?
    let createdAt: String

    var label: String { reference ?? id.uuidString.lowercased() }
    var approvalTitle: String {
        ["NOT_REQUIRED":"No requerida","PENDING":"Pendiente","APPROVED":"Aprobada",
         "REJECTED":"Rechazada","OVERRIDDEN":"Excepción autorizada"][approval] ?? approval
    }
    var creditTitle: String {
        ["NOT_CHECKED":"Sin evaluar","PASS":"Aprobado","HOLD":"Retenido","OVERRIDDEN":"Excepción autorizada"][credit] ?? credit
    }
    var sourceTitle: String { ["DIRECT":"Directo","PROFORMA":"Proforma","IMPORT":"Importación"][source] ?? source }
    var valid: Bool {
        version>0 && lines>=0 && approvalTitle != approval && creditTitle != credit && sourceTitle != source &&
        (0...3650).contains(days) && !terms.isEmpty && CustomerCreditReview.currencyCode(currency) &&
        CountWire.unsigned(amount) != nil && creditHistoryDate(createdAt) != nil &&
        (requestedDate.map(AdminCatalogControlWire.day) ?? true) && reference?.isEmpty != true
    }
}

struct SalesOrderPage: Decodable, Sendable {
    let customer: String
    let readOnly: Bool
    let cursor, nextCursor: UUID?
    let orders: [CustomerSalesOrder]

    func valid(_ ref: String,_ before: UUID?) -> Bool {
        guard customer==ref,readOnly,cursor==before,orders.count<=20,orders.allSatisfy(\.valid),
              Set(orders.map(\.id)).count==orders.count,!orders.contains(where:{ $0.id==cursor }),
              nextCursor==nil || (orders.count==20 && nextCursor==orders.last?.id) else { return false }
        return zip(orders,orders.dropFirst()).allSatisfy { a,b in
            a.createdAt==b.createdAt ? a.id.uuidString>b.id.uuidString : a.createdAt>b.createdAt
        }
    }
}

struct CustomerSalesLine: Decodable, Identifiable, Equatable, Sendable {
    enum Kind: String, Decodable, Sendable {
        case product="PRODUCT",service="SERVICE",fee="FEE"
        var title: String {
            switch self { case .product: return "Producto"
            case .service: return "Servicio"
            case .fee: return "Cargo" }
        }
    }
    enum Conversion: String, Decodable, Sendable {
        case same="SAME", snapshot="SNAPSHOT", unspecified="UNSPECIFIED", unverified="UNVERIFIED"
    }
    let id: UUID
    let number, version: Int
    let kind: Kind
    let description: String
    let sourceUnit,baseUnit: String?
    let sourceVersion,baseVersion: Int
    let conversion: Conversion
    let ruleVersion: Int
    let snapshotId: UUID?
    let requestedDate: String?
    let source, ordered, reserved, fulfilled, cancelled, backordered, remaining, liveReservation, documented: String
    let shipmentsPending, shipmentsDelivered, pickups, services, handoffIssues: Int

    var valid: Bool {
        guard number>0, version>0, !description.isEmpty, requestedDate.map(AdminCatalogControlWire.day) ?? true,
              [shipmentsPending,shipmentsDelivered,pickups,services,handoffIssues].allSatisfy({$0>=0}),
              sourceVersion>=0, baseVersion>=0, ruleVersion>=0,
              validUnit(sourceUnit,sourceVersion),validUnit(baseUnit,baseVersion),
              let quantity=CountWire.unsigned(source),quantity>0,
              var total=CountWire.unsigned(ordered),total>0,
              var done=CountWire.unsigned(fulfilled),var lost=CountWire.unsigned(cancelled),
              let waiting=CountWire.unsigned(backordered),let rest=CountWire.unsigned(remaining),waiting<=rest,
              [reserved,liveReservation,documented].allSatisfy({ CountWire.unsigned($0) != nil })
        else { return false }
        var left=Decimal.zero
        var net=Decimal.zero
        guard NSDecimalSubtract(&left,&total,&done,.plain) == .noError,
              NSDecimalSubtract(&net,&left,&lost,.plain) == .noError,net==rest,
              (conversion == .snapshot)==(snapshotId != nil), (conversion == .snapshot)==(ruleVersion>0)
        else { return false }
        switch conversion {
        case .snapshot: return sourceUnit != nil && baseUnit != nil
        case .same: return sourceUnit != nil && sourceUnit==baseUnit && sourceVersion==baseVersion && source==ordered
        case .unspecified: return sourceUnit==nil && baseUnit==nil && source==ordered
        case .unverified: return true
        }
    }
    private func validUnit(_ code: String?,_ version: Int) -> Bool {
        guard let code else { return version==0 }
        return version>0 && AdminCatalogQuantityWire.matches(code,"^[A-Z0-9][A-Z0-9._-]{0,31}$")
    }
    var missingReservation: Bool {
        guard kind == .product,let current=CountWire.unsigned(liveReservation),let needed=CountWire.unsigned(remaining)
        else { return false }
        return current<needed
    }
}

struct SalesLinesPage: Decodable, Sendable {
    let customer: String
    let readOnly: Bool
    let order: CustomerSalesOrder
    let cursor,nextCursor: UUID?
    let lines: [CustomerSalesLine]
    func valid(_ ref: String,_ expected: CustomerSalesOrder,_ after: UUID?) -> Bool {
        customer==ref && readOnly && order.valid && expected==order && cursor==after &&
        lines.count<=20 && lines.count<=order.lines && lines.allSatisfy(\.valid) &&
        (after != nil || (lines.count==min(order.lines,20) && (nextCursor != nil)==(order.lines>20))) &&
        !lines.contains(where: { $0.id==after }) && Set(lines.map(\.id)).count==lines.count &&
        zip(lines,lines.dropFirst()).allSatisfy({ $0.0.number<$0.1.number }) &&
        (nextCursor==nil || (lines.count==20 && nextCursor==lines.last?.id))
    }
}

extension AdminCustomerDirectoryClient {
    static let salesOrdersPath=path+"/sales-orders"
    static let salesLinesPath=path+"/sales-order-lines"

    func salesOrders(_ ref: String,before: UUID?,origin: APICommandContext) async throws -> SalesOrderPage {
        try matchContext(origin)
        guard Self.validRef(ref) else { throw APICommandError.invalidRequest }
        var fields=[URLQueryItem(name:"customer",value:ref)]
        if let before { fields.append(.init(name:"before",value:before.uuidString.lowercased())) }
        var endpoint=APIEndpoint(path:Self.salesOrdersPath,method:.get,queryItems:fields,requiresOrganization:true)
        endpoint.readContext=origin
        let result: SalesOrderPage=try await apiClient.send(endpoint)
        try matchContext(origin)
        guard result.valid(ref,before) else { throw AppError.decoding("La lista de pedidos no coincide con el cliente.") }
        return result
    }

    func salesLines(_ ref: String,order: CustomerSalesOrder,after: UUID?,origin: APICommandContext) async throws -> SalesLinesPage {
        try matchContext(origin)
        guard Self.validRef(ref),order.valid else { throw APICommandError.invalidRequest }
        var fields=[URLQueryItem(name:"customer",value:ref),.init(name:"order",value:order.id.uuidString.lowercased()),
                    .init(name:"version",value:String(order.version))]
        if let after { fields.append(.init(name:"after",value:after.uuidString.lowercased())) }
        var endpoint=APIEndpoint(path:Self.salesLinesPath,method:.get,queryItems:fields,requiresOrganization:true)
        endpoint.readContext=origin
        let result: SalesLinesPage=try await apiClient.send(endpoint)
        try matchContext(origin)
        guard result.valid(ref,order,after) else { throw AppError.decoding("Las líneas no corresponden al pedido seleccionado.") }
        return result
    }
}
