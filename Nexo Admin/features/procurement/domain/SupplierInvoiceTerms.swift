import Foundation

/// Comparison only. This date comes from the linked order, never from today's supplier profile.
struct SupplierInvoiceTerms: Decodable,Equatable,Sendable {
    let order,mode: String
    let version: Int64
    let days: Int?
    let suggestedDate: String?

    static func date(_ text: String) -> Date? {
        guard text.range(of:#"^[0-9]{4}-[0-9]{2}-[0-9]{2}\z"#,options:.regularExpression) != nil else { return nil }
        let formatter=DateFormatter()
        formatter.calendar=Calendar(identifier:.gregorian)
        formatter.locale=Locale(identifier:"en_US_POSIX")
        formatter.timeZone=TimeZone(secondsFromGMT:0)
        formatter.dateFormat="yyyy-MM-dd"
        formatter.isLenient=false
        guard let value=formatter.date(from:text),formatter.string(from:value)==text else { return nil }
        return value
    }

    func matches(_ document: AdminSupplierDocumentDTO) -> Bool {
        guard version>0,document.purchaseOrderIds == [order],!order.isEmpty else { return false }
        return Self.validSchedule(mode: mode, days: days, suggestedDate: suggestedDate, issuedOn: document.documentDate)
    }

    static func validSchedule(mode: String, days: Int?, suggestedDate: String?, issuedOn: String) -> Bool {
        guard let issued=Self.date(issuedOn) else { return false }
        if mode=="CUSTOM" { return days==nil && suggestedDate==nil }
        guard let days,let suggestedDate,let date=Self.date(suggestedDate),
              (mode=="NET_DAYS" && (1...365).contains(days)) || (mode=="IMMEDIATE" && days==0) else { return false }
        var calendar=Calendar(identifier:.gregorian)
        calendar.timeZone=TimeZone(secondsFromGMT:0) ?? .gmt
        return calendar.date(byAdding:.day,value:days,to:issued)==date
    }
}

extension AdminSupplierDocumentListResponseDTO {
    func matches(_ filter: AdminSupplierDocumentListRequestDTO) -> Bool {
        guard (1...250).contains(filter.limit),supplierDocuments.count<=filter.limit,
              Set(supplierDocuments.map(\.id)).count==supplierDocuments.count,
              hasMore == (nextCursor != nil),
              !hasMore || (supplierDocuments.count==filter.limit && nextCursor?.trimmedOrNil != nil && nextCursor != filter.cursor)
        else { return false }
        func within(_ text: String?,_ low: String?,_ high: String?) -> Bool {
            guard let text else { return low==nil && high==nil }
            return SupplierInvoiceTerms.date(text) != nil && (low.map { text >= $0 } ?? true) && (high.map { text <= $0 } ?? true)
        }
        return supplierDocuments.allSatisfy { row in
            !row.id.isEmpty && (filter.branchId==nil || filter.branchId==row.branchId) &&
            (filter.supplierId==nil || filter.supplierId==row.supplierId) &&
            (filter.status==nil || filter.status==row.status) && (filter.documentType==nil || filter.documentType==row.documentType) &&
            within(row.documentDate,filter.documentDateFrom,filter.documentDateTo) &&
            within(row.dueDate,filter.dueDateFrom,filter.dueDateTo) &&
            (filter.query.map { row.documentNumber.lowercased().contains($0.lowercased()) } ?? true)
        }
    }
}
