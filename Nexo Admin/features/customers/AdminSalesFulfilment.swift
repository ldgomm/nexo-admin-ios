import Foundation
import Combine

struct VerifiedShipmentProof: Decodable, Equatable, Sendable {
    let line: UUID
    let lineVersion: Int
    let shipment,delivery,deliveredAt,revision: String
    func matches(_ item: CustomerSalesLine) -> Bool {
        item.kind == .product && line==item.id && lineVersion==item.version && creditHistoryDate(deliveredAt) != nil &&
            AdminCustomerDirectoryClient.validMatchToken(revision) &&
            [shipment,delivery].allSatisfy { !$0.trimmingCharacters(in:.whitespaces).isEmpty && $0.rangeOfCharacter(from:.controlCharacters)==nil }
    }
}

struct SalesOrderProof: Decodable, Identifiable, Equatable, Sendable {
    let id: UUID
    let checksum,media,attachedAt: String
    let size: Int
    let shipment: VerifiedShipmentProof?
    var valid: Bool {
        AdminCustomerDirectoryClient.validMatchToken(checksum) && creditHistoryDate(attachedAt) != nil &&
            (1...104857600).contains(size) &&
            ["application/json","application/pdf","application/xml","image/jpeg","image/png","text/csv","text/plain","text/xml"].contains(media)
    }
}

struct SalesProofPage: Decodable, Sendable {
    let readOnly: Bool
    let customer: String
    let order: CustomerSalesOrder
    let cursor,nextCursor: UUID?
    let proofs: [SalesOrderProof]
    let line: UUID?
    let lineVersion: Int?
    func valid(_ ref: String,_ expected: CustomerSalesOrder,_ after: UUID?,shipment item: CustomerSalesLine?=nil) -> Bool {
        guard line==item?.id,lineVersion==item?.version else { return false }
        guard readOnly,customer==ref,expected==order,order.valid,cursor==after,proofs.count<=20,
              nextCursor==nil || (proofs.count==20 && proofs.last?.id==nextCursor) else { return false }
        var last=after?.uuidString
        for proof in proofs {
            if let item { guard proof.shipment?.matches(item)==true else { return false } }
            else if proof.shipment != nil { return false }
            if !proof.valid || (last.map { $0>=proof.id.uuidString } ?? false) { return false }
            last=proof.id.uuidString
        }
        return true
    }
}

struct SalesDeliverySelection: Equatable,Sendable {
    let customer: String
    let order: CustomerSalesOrder
    let line: CustomerSalesLine
    let proof: SalesOrderProof
    let quantity: String
    var method: String {
        if proof.shipment != nil { return "SHIPMENT" }
        return line.kind == .product ? "PICKUP" : "SERVICE"
    }
    var handoff: String { method=="SHIPMENT" ? "X_F_LOGISTICS" : (method=="SERVICE" ? "SERVICE_EXECUTION" : "CUSTOMER_PICKUP") }
    var handoffStatus: String { method=="SHIPMENT" ? "REQUESTED" : "DELIVERED" }
    var eligible: Bool {
        guard AdminCustomerDirectoryClient.validRef(customer),order.valid,line.valid,proof.valid,
              [.confirmed,.partial].contains(order.status),order.version<Int.max,line.version<Int.max,line.kind != .fee,
              line.documented==line.fulfilled,line.handoffIssues==0,
              let q=CountWire.unsigned(quantity),let open=CountWire.unsigned(line.remaining) else { return false }
        if let shipment=proof.shipment,!shipment.matches(line) { return false }
        return q>0 && q<=open
    }
    var fields: [String:String] {
        var data=SalesActionWire.body(customer,order)
        data["line"]=line.id.uuidString.lowercased(); data["lineVersion"]=String(line.version)
        data["evidence"]=proof.id.uuidString.lowercased(); data["quantity"]=quantity; data["method"]=method
        return data
    }
}

struct SalesDeliveryProposal: Decodable,Equatable,Sendable {
    let line: UUID
    let lineVersion,number,precision: Int
    let method,quantity,before,remaining,fulfilledBefore,fulfilledAfter,handoff,handoffStatus: String
    let unit: String?
    let statusAfter: CustomerSalesOrder.Status
    let proof: SalesOrderProof

    func valid(_ input: SalesDeliverySelection,_ open: Int) -> Bool {
        let item=input.line
        guard line==item.id,lineVersion==item.version,number==item.number,unit==item.baseUnit,proof==input.proof,
              method==input.method,quantity==input.quantity,before==item.remaining,fulfilledBefore==item.fulfilled,
              handoff==input.handoff,handoffStatus==input.handoffStatus,
              var initial=CountWire.unsigned(before),var q=CountWire.unsigned(quantity,scale:precision),
              var done=CountWire.unsigned(fulfilledBefore),let after=CountWire.unsigned(remaining),
              let expected=CountWire.unsigned(fulfilledAfter),open>0 else { return false }
        var difference=Decimal.zero
        var total=Decimal.zero
        guard NSDecimalSubtract(&difference,&initial,&q,.plain) == .noError,difference==after,
              NSDecimalAdd(&total,&done,&q,.plain) == .noError,total==expected else { return false }
        return statusAfter==(open==1 && after==0 ? .fulfilled : .partial)
    }
}

struct SalesDeliveryImpact: Decodable, Equatable, Sendable {
    let products,converted,openLines: Int
    let issues: [SalesOrderImpact.Issue]
    let proposal: SalesDeliveryProposal
    func valid(_ input: SalesDeliverySelection) -> Bool {
        SalesOrderImpact(products:products,converted:converted,openLines:openLines,issues:issues).valid(input.order) &&
            proposal.valid(input,openLines)
    }
}

struct SalesDeliveryReview: Decodable, Sendable {
    let customer,organizationId,operation,impactHash,asOf: String
    let order: CustomerSalesOrder
    let impact: SalesDeliveryImpact
    let readOnly,canConfirm: Bool
    let reviewToken: String?
    func valid(_ input: SalesDeliverySelection,_ origin: APICommandContext) -> Bool {
        guard input.eligible,customer==input.customer,order==input.order,organizationId==origin.organizationId,
              readOnly,operation=="RECORD_FULFILMENT",creditHistoryDate(asOf) != nil,
              AdminCustomerDirectoryClient.validMatchToken(impactHash),impact.valid(input),
              canConfirm==impact.issues.isEmpty else { return false }
        return canConfirm ? reviewToken.map(AdminCustomerDirectoryClient.validMatchToken)==true : reviewToken==nil
    }
}

struct SalesDeliveryIntent: Sendable {
    let origin: APICommandContext
    let selection: SalesDeliverySelection
    let review: SalesDeliveryReview
    let key: UUID
    let reason: String
    var fields: [String:String] {
        var result=selection.fields
        result["confirmation"]=review.operation; result["asOf"]=review.asOf;result["impactHash"]=review.impactHash
        result["reviewToken"]=review.reviewToken;result["reasonBase64"]=Data(reason.utf8).base64EncodedString()
        return result
    }
}

struct SalesDeliveryReceipt: Decodable, Sendable {
    struct Result: Decodable, Sendable {
        let order: CustomerSalesOrder
        let fulfilment,handoffId,link: UUID
        let lineVersion: Int
        let backordered: String
    }
    let operation,customer,organizationId,impactHash,recordedAt,reason: String
    let order: CustomerSalesOrder
    let impact: SalesDeliveryImpact
    let auditId,requestKey: UUID
    let result: Result
    func valid(_ intent: SalesDeliveryIntent) -> Bool {
        let p=intent.review
        guard let time=creditHistoryDate(recordedAt),let asOf=creditHistoryDate(p.asOf),time>=asOf,
              intent.selection.line.version<Int.max,result.lineVersion==intent.selection.line.version+1,
              Set([auditId,result.fulfilment,result.handoffId,result.link]).count==4 else { return false }
        return operation==p.operation && customer==p.customer && organizationId==intent.origin.organizationId &&
            impactHash==p.impactHash && order==p.order && impact==p.impact && requestKey==intent.key && reason==intent.reason &&
            result.backordered==impact.proposal.remaining && result.order==SalesActionWire.after(order,impact.proposal.statusAfter)
    }
}

extension AdminCustomerDirectoryClient {
    static let shipmentProofPath=path+"/sales-order-shipment-evidence"
    static let salesEvidencePath=path+"/sales-order-evidence"
    static let fulfilmentPath=path+"/sales-order-fulfilment"

    func orderProofs(_ customer: String,_ order: CustomerSalesOrder,_ after: UUID?,_ origin: APICommandContext,shipment item: CustomerSalesLine?=nil) async throws -> SalesProofPage {
        try matchContext(origin)
        guard Self.validRef(customer),order.valid else { throw APICommandError.invalidRequest }
        var query=[URLQueryItem(name:"customer",value:customer),.init(name:"order",value:order.id.uuidString.lowercased()),
                   .init(name:"version",value:String(order.version))]
        if let item {
            guard item.valid,item.kind == .product,item.remaining != "0",[.confirmed,.partial].contains(order.status)
            else { throw APICommandError.invalidRequest }
            query.append(.init(name:"line",value:item.id.uuidString.lowercased()))
            query.append(.init(name:"lineVersion",value:String(item.version)))
        }
        if let after { query.append(.init(name:"after",value:after.uuidString.lowercased())) }
        var ep=APIEndpoint(path:item==nil ? Self.salesEvidencePath : Self.shipmentProofPath,method:.get,queryItems:query,requiresOrganization:true)
        ep.readContext=origin
        let page: SalesProofPage=try await apiClient.send(ep)
        try matchContext(origin)
        guard page.valid(customer,order,after,shipment:item) else { throw AppError.decoding("No coinciden los comprobantes de este pedido.") }
        return page
    }

    func reviewDelivery(_ input: SalesDeliverySelection,_ origin: APICommandContext) async throws -> SalesDeliveryReview {
        guard input.eligible else { throw APICommandError.invalidRequest }
        let preview: SalesDeliveryReview=try await salesCommand(Self.fulfilmentPath+"/preview",input.fields,origin)
        guard preview.valid(input,origin) else { throw AppError.decoding("Revisa las cantidades y el comprobante de entrega.") }
        return preview
    }

    func confirmDelivery(_ command: SalesDeliveryIntent,_ origin: APICommandContext) async throws -> SalesDeliveryReceipt {
        guard origin==command.origin,command.review.valid(command.selection,origin),command.review.canConfirm,
              SalesActionWire.reason(command.reason) else { throw APICommandError.invalidRequest }
        let receipt: SalesDeliveryReceipt=try await salesCommand(Self.fulfilmentPath,command.fields,origin,command.key)
        guard receipt.valid(command) else { throw AppError.decoding("No se pudo conciliar el comprobante con la entrega.") }
        return receipt
    }
}


@MainActor final class SalesDeliveryModel: ObservableObject {
    @Published private(set) var page: SalesProofPage?
    @Published private(set) var selection: SalesDeliverySelection?
    @Published private(set) var review: SalesDeliveryReview?
    @Published private(set) var pending: SalesDeliveryIntent?
    @Published private(set) var receipt: SalesDeliveryReceipt?
    @Published private(set) var message: String?
    @Published private(set) var busy=false
    private var generation=UUID()
    private var account: APICommandContext?

    func clear() {
        guard pending==nil,receipt==nil else { return }
        generation=UUID()
        page=nil; selection=nil; review=nil; message=nil; busy=false; account=nil
    }

    func load(_ customer: String,_ order: CustomerSalesOrder,_ after: UUID?,_ origin: APICommandContext,
              _ client: AdminCustomerDirectoryClient,shipment item: CustomerSalesLine?=nil) async {
        guard pending==nil,receipt==nil else { return }
        clear(); busy=true
        let id=generation
        defer { if generation==id { busy=false } }
        do {
            let response=try await client.orderProofs(customer,order,after,origin,shipment:item)
            guard generation==id,!Task.isCancelled else { return }
            page=response; account=origin
        } catch {
            if generation==id && !Task.isCancelled { message="Actualiza los pedidos y comprueba el acceso a los documentos." }
        }
    }

    func preview(_ value: SalesDeliverySelection,_ origin: APICommandContext,_ client: AdminCustomerDirectoryClient) async {
        guard account==origin,let page,page.customer==value.customer,page.order==value.order,page.proofs.contains(value.proof),
              pending==nil,receipt==nil,!busy,review==nil,value.eligible else { return }
        let id=generation
        busy=true; message=nil
        defer { if generation==id { busy=false } }
        do {
            let response=try await client.reviewDelivery(value,origin)
            guard id==generation,!Task.isCancelled else { return }
            selection=value; review=response
        } catch {
            if id==generation && !Task.isCancelled { message="Revisa la cantidad, la unidad y el documento. Si cambió el pedido, vuelve a la lista." }
        }
    }

    func confirm(_ reason: String,_ origin: APICommandContext,_ client: AdminCustomerDirectoryClient) async {
        guard let selection,let review,review.canConfirm,account==origin,!busy,receipt==nil else { return }
        let command: SalesDeliveryIntent
        if let pending { command=pending }
        else {
            guard SalesActionWire.reason(reason) else { return }
            command = .init(origin:origin,selection:selection,review:review,key:UUID(),reason:reason)
        }
        busy=true; pending=command; message=nil
        defer { busy=false }
        do {
            receipt=try await client.confirmDelivery(command,origin)
            pending=nil; self.review=nil; self.selection=nil; page=nil
        } catch is CustomerMatchRequestError {
            pending=nil; clear()
            message="La operación requiere otra revisión. Actualiza el pedido y verifica si ya se registró."
        } catch {
            message="No se pudo verificar el resultado. Recupera la misma solicitud o consulta el detalle actualizado."
        }
    }
}
