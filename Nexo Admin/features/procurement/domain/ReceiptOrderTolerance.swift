import Foundation

/// Limits come from a read of one order and receipt. Check the server figures again against
/// every visible line and both versions before displaying a decision.
struct ReceiptOrderTolerance: Decodable, Equatable, Sendable {
    enum State: String, Decodable, Sendable {
        case withinLimit="WITHIN_LIMIT", excess="EXCESS", orderNotOpen="ORDER_NOT_OPEN", review="REVIEW"
    }

    struct Line: Decodable, Equatable, Identifiable, Sendable {
        let orderLine,unit: String
        let ordered,previous,delivered,accepted,rejected,outstanding,remaining,excess: String
        var id: String { orderLine }
        func matches(_ rows: [AdminPurchaseReceiptLine]) -> Bool {
            guard rows.count==1,let row=rows.first,!unit.isEmpty,!orderLine.isEmpty,
                  row.purchaseOrderLineId==orderLine,row.unitCode==unit,row.receivedQuantity.unitCode==unit,
                  var orderedValue=CountWire.unsigned(ordered),orderedValue>0,
                  var before=CountWire.unsigned(previous),before<=orderedValue,
                  let received=CountWire.unsigned(delivered),received>0,
                  var accept=CountWire.unsigned(accepted),var reject=CountWire.unsigned(rejected),
                  let limit=CountWire.unsigned(outstanding),let after=CountWire.unsigned(remaining),let over=CountWire.unsigned(excess),
                  row.receivedQuantity.value==received,row.acceptedQuantity==accept,row.rejectedQuantity==reject else { return false }
            var total=Decimal.zero,maximum=Decimal.zero,delta=Decimal.zero
            guard NSDecimalAdd(&total,&accept,&reject,.plain) == .noError,total==received,
                  NSDecimalSubtract(&maximum,&orderedValue,&before,.plain) == .noError,maximum==limit,
                  NSDecimalSubtract(&delta,&maximum,&accept,.plain) == .noError else { return false }
            return max(delta,0)==after && max(-delta,0)==over
        }
    }

    let receipt,order,allowedExcess: String
    let receiptVersion,orderVersion: Int64
    let state: State
    let lines: [Line]

    func matches(_ draft: AdminPurchaseReceipt) -> Bool {
        guard draft.id==receipt,draft.status == .draft,draft.version==receiptVersion,receiptVersion>0,
              draft.purchaseOrderId==order,orderVersion>0,allowedExcess=="0",!draft.lines.isEmpty,
              Set(draft.lines.map(\.id)).count==draft.lines.count else { return false }
        if state == .review { return lines.isEmpty }
        let groups=Dictionary(grouping:draft.lines,by:{ $0.purchaseOrderLineId ?? "" })
        guard !lines.isEmpty,groups.count==lines.count,Set(lines.map(\.id)).count==lines.count,
              lines.allSatisfy({ $0.matches(groups[$0.orderLine] ?? []) }) else { return false }
        return state == .orderNotOpen || (state == .excess)==lines.contains(where:{ $0.excess != "0" })
    }

    func matches(_ draft: AdminPurchaseReceipt,_ document: AdminPurchaseOrder) -> Bool {
        guard matches(draft),document.id==order,document.version==orderVersion,document.branchId==draft.branchId,
              document.supplierId==draft.supplierId else { return false }
        if state == .review { return true }
        guard (state == .orderNotOpen) == !document.status.canReceive else { return false }
        let index=Dictionary(grouping:document.lines,by:\.id)
        let groups=Dictionary(grouping:draft.lines,by:{ $0.purchaseOrderLineId ?? "" })
        for summary in lines {
            guard let group=index[summary.orderLine],group.count==1,let line=group.first,
                  line.orderedQuantity.unitCode==summary.unit,CountWire.unsigned(summary.ordered)==line.orderedQuantity.value,
                  CountWire.unsigned(summary.previous)==line.receivedQuantity,
                  let rows=groups[line.id],rows.allSatisfy({ $0.kind==line.kind && $0.catalogItemId==line.catalogItemId })
            else { return false }
        }
        return true
    }
}
