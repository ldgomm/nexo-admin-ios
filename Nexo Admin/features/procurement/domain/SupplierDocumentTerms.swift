import Foundation

/// A server-issued record captured once when the draft was created.
struct SupplierDocumentTerms: Decodable, Equatable, Sendable {
    enum Source: String, Decodable, Sendable {
        case supplier = "SUPPLIER"
        case purchaseOrder = "PURCHASE_ORDER"
    }
    let document: String
    let supplier: String
    let source: Source
    let order: String?
    let version: Int64
    let mode: String
    let days: Int?
    let suggestedDate: String?

    func matches(_ row: AdminSupplierDocumentDTO) -> Bool {
        guard document == row.id, supplier == row.supplierId, version > 0,
              !document.isEmpty, !supplier.isEmpty,
              SupplierInvoiceTerms.validSchedule(mode: mode, days: days, suggestedDate: suggestedDate, issuedOn: row.documentDate)
        else { return false }
        switch source {
        case .supplier:
            return order == nil && row.purchaseOrderIds.isEmpty && row.orderTerms == nil
        case .purchaseOrder:
            guard let order, !order.isEmpty, row.purchaseOrderIds == [order],
                  let latest = row.orderTerms, latest.order == order, latest.version >= version else { return false }
            return latest.version > version || (mode == latest.mode && days == latest.days && suggestedDate == latest.suggestedDate)
        }
    }
}
