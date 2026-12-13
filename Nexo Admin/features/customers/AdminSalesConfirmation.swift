import Foundation
import Combine

struct SalesOrderImpact: Decodable, Equatable, Sendable {
    enum Issue: String, Decodable, Sendable {
        case status="STATUS",customer="CUSTOMER",approval="APPROVAL",credit="CREDIT",lines="LINES"
        case units="UNITS",reservation="RESERVATION",inventory="INVENTORY",fulfilment="FULFILMENT",amounts="AMOUNTS"

        var title: String {
            switch self {
            case .status: return "El estado actual impide la operación."
            case .customer: return "El cliente debe estar activo."
            case .approval: return "No se pudo validar la aprobación original del pedido."
            case .credit: return "Revisa la decisión de crédito registrada."
            case .lines: return "Faltan líneas pendientes o no coincide el detalle."
            case .units: return "Revisa la unidad base y el comprobante de conversión."
            case .reservation: return "Las reservas vigentes no cubren las cantidades pendientes."
            case .inventory: return "Verifica el producto, la unidad, la bodega y las existencias que respaldan la reserva."
            case .fulfilment: return "Revisa el historial de entregas antes de continuar."
            case .amounts: return "Las monedas o los importes de las líneas no coinciden con el pedido."
            }
        }
    }
    let products,converted,openLines: Int
    let issues: [Issue]
    func valid(_ order: CustomerSalesOrder) -> Bool {
        [products,converted,openLines].allSatisfy { (0...order.lines).contains($0) } &&
            Set(issues).count==issues.count && (openLines>0 || issues.contains(.lines))
    }
}

enum SalesActionWire {
    static func reason(_ value: String) -> Bool {
        let units=value.unicodeScalars
        return (3...500).contains(units.count) && value.trimmingCharacters(in:.whitespacesAndNewlines)==value &&
            !units.contains { CharacterSet.controlCharacters.contains($0) || CharacterSet.newlines.contains($0) }
    }
    static func body(_ customer: String,_ order: CustomerSalesOrder) -> [String:String] {
        ["customerBase64":Data(customer.utf8).base64EncodedString(),"order":order.id.uuidString.lowercased(),"version":String(order.version)]
    }
    static func after(_ before: CustomerSalesOrder,_ status: CustomerSalesOrder.Status) -> CustomerSalesOrder? {
        guard before.version<Int.max else { return nil }
        return .init(id:before.id,version:before.version+1,status:status,approval:before.approval,credit:before.credit,
                     source:before.source,currency:before.currency,amount:before.amount,terms:before.terms,days:before.days,
                     lines:before.lines,reference:before.reference,requestedDate:before.requestedDate,createdAt:before.createdAt)
    }
}

struct SalesConfirmationPreview: Decodable, Sendable {
    let operation,customer,organizationId,impactHash,asOf: String
    let order: CustomerSalesOrder
    let impact: SalesOrderImpact
    let readOnly,canConfirm: Bool
    let reviewToken: String?

    func valid(_ ref: String,_ expected: CustomerSalesOrder,_ origin: APICommandContext) -> Bool {
        guard organizationId==origin.organizationId,customer==ref,AdminCustomerDirectoryClient.validRef(ref),
              operation=="CONFIRM_ORDER",readOnly,order==expected,order.valid,order.version<Int.max,
              impact.valid(order),creditHistoryDate(asOf) != nil,AdminCustomerDirectoryClient.validMatchToken(impactHash),
              canConfirm==impact.issues.isEmpty else { return false }
        if !canConfirm { return reviewToken==nil }
        return reviewToken.map(AdminCustomerDirectoryClient.validMatchToken)==true && order.status == .approved &&
            ["APPROVED","NOT_REQUIRED"].contains(order.approval) && ["PASS","OVERRIDDEN"].contains(order.credit)
    }
}

struct SalesConfirmationIntent: Sendable {
    let origin: APICommandContext
    let review: SalesConfirmationPreview
    let reason: String
    let key: UUID
    var body: [String:String] {
        var result=SalesActionWire.body(review.customer,review.order)
        result["asOf"]=review.asOf; result["impactHash"]=review.impactHash; result["reviewToken"]=review.reviewToken
        result["confirmation"]=review.operation; result["reasonBase64"]=Data(reason.utf8).base64EncodedString()
        return result
    }
}

struct SalesConfirmationReceipt: Decodable, Sendable {
    struct Result: Decodable, Sendable { let order: CustomerSalesOrder }
    let operation,customer,organizationId,impactHash,recordedAt,reason: String
    let requestKey,auditId: UUID
    let order: CustomerSalesOrder
    let impact: SalesOrderImpact
    let result: Result
    func valid(_ intent: SalesConfirmationIntent) -> Bool {
        let p=intent.review
        guard let time=creditHistoryDate(recordedAt),let asOf=creditHistoryDate(p.asOf),time>=asOf else { return false }
        return requestKey==intent.key && reason==intent.reason && order==p.order && customer==p.customer &&
            organizationId==intent.origin.organizationId && operation==p.operation && impact==p.impact && impactHash==p.impactHash &&
            result.order==SalesActionWire.after(order,.confirmed)
    }
}

extension AdminCustomerDirectoryClient {
    static let confirmOrderPath=path+"/sales-order-confirmation"
    static let salesActionPaths=[confirmOrderPath,confirmOrderPath+"/preview",fulfilmentPath,fulfilmentPath+"/preview"]

    func salesCommand<Response: Decodable & Sendable>(_ path: String,_ body: [String:String],_ origin: APICommandContext,
                                                       _ key: UUID?=nil) async throws -> Response {
        try matchContext(origin)
        guard Self.salesActionPaths.contains(path),(key==nil)==path.hasSuffix("/preview") else { throw APICommandError.invalidRequest }
        var ep=APIEndpoint(path:path,method:.post,requiresOrganization:true,idempotencyKey:key?.uuidString.lowercased())
        ep.customerMatchContext=origin
        let response: Response=try await apiClient.send(ep,body:body)
        try matchContext(origin)
        return response
    }

    func reviewConfirmation(_ ref: String,_ order: CustomerSalesOrder,_ origin: APICommandContext) async throws -> SalesConfirmationPreview {
        guard Self.validRef(ref),order.valid else { throw APICommandError.invalidRequest }
        let row: SalesConfirmationPreview=try await salesCommand(Self.confirmOrderPath+"/preview",SalesActionWire.body(ref,order),origin)
        guard row.valid(ref,order,origin) else { throw AppError.decoding("La revisión no corresponde al pedido.") }
        return row
    }

    func confirmOrder(_ intent: SalesConfirmationIntent,_ origin: APICommandContext) async throws -> SalesConfirmationReceipt {
        let review=intent.review
        guard origin==intent.origin,review.valid(review.customer,review.order,origin),review.canConfirm,SalesActionWire.reason(intent.reason)
        else { throw APICommandError.invalidRequest }
        let receipt: SalesConfirmationReceipt=try await salesCommand(Self.confirmOrderPath,intent.body,origin,intent.key)
        guard receipt.valid(intent) else { throw AppError.decoding("El comprobante no coincide con la confirmación.") }
        return receipt
    }
}


@MainActor final class SalesConfirmationModel: ObservableObject {
    @Published private(set) var review: SalesConfirmationPreview?
    @Published private(set) var pending: SalesConfirmationIntent?
    @Published private(set) var receipt: SalesConfirmationReceipt?
    @Published private(set) var busy=false
    @Published private(set) var message: String?
    private var account: APICommandContext?
    private var generation=UUID()

    func resetReview() {
        guard pending==nil && receipt==nil else { return }
        generation=UUID()
        busy=false; review=nil; message=nil; account=nil
    }

    func load(_ ref: String,_ order: CustomerSalesOrder,_ origin: APICommandContext,_ client: AdminCustomerDirectoryClient) async {
        guard pending==nil,receipt==nil,!busy else { return }
        resetReview()
        busy=true
        let id=generation
        defer { if generation==id { busy=false } }
        do {
            let result=try await client.reviewConfirmation(ref,order,origin)
            guard generation==id,!Task.isCancelled else { return }
            account=origin; review=result
        } catch {
            guard generation==id,!Task.isCancelled else { return }
            message="No se pudo revisar el pedido. Actualiza los pedidos del cliente y verifica tu acceso."
        }
    }

    func confirm(reason: String,origin: APICommandContext,client: AdminCustomerDirectoryClient) async {
        guard let review,review.canConfirm,origin==account,!busy,receipt==nil else { return }
        let command: SalesConfirmationIntent
        if let pending { command=pending }
        else {
            guard SalesActionWire.reason(reason) else { return }
            command=SalesConfirmationIntent(origin:origin,review:review,reason:reason,key:UUID())
        }
        pending=command; busy=true; message=nil
        defer { busy=false }
        do {
            receipt=try await client.confirmOrder(command,origin)
            pending=nil; self.review=nil
        } catch is CustomerMatchRequestError {
            pending=nil; self.review=nil
            message="La confirmación no se pudo validar. Verifica el estado actual del pedido antes de repetir la revisión."
        } catch {
            message="No se pudo verificar el resultado. Reintenta con el mismo comprobante o consulta el estado desde la lista."
        }
    }
}
