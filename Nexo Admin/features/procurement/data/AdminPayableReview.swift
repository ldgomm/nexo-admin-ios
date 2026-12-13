import Foundation

extension AdminPayableDTO {
    func validReceipt(asOf requested: String?) -> Bool {
        guard let asOf, requested == nil || asOf == requested, reconciled == true,
              SupplierInvoiceTerms.date(asOf) != nil, SupplierInvoiceTerms.date(dueDate) != nil,
              id.range(of: #"^pbl_[A-Za-z0-9][A-Za-z0-9._-]{0,123}\z"#, options: .regularExpression) != nil,
              let sourceVisible, let allocationsVisible, allocationsVisible || allocationIds.isEmpty,
              sourceType == "SUPPLIER_DOCUMENT",
              sourceVisible ? sourceId.range(of: #"^sdoc_[A-Za-z0-9][A-Za-z0-9._-]{0,122}\z"#,options:.regularExpression) != nil : sourceId == "restricted"
        else { return false }
        let overdue = dueDate < asOf && ["OPEN","PARTIALLY_PAID"].contains(settlementStatus)
        return effectiveStatus == (overdue ? "OVERDUE" : settlementStatus)
    }
}

extension AdminPayableListResponseDTO {
    func matches(_ request: AdminPayableListRequestDTO) -> Bool {
        guard (1...250).contains(request.limit),payables.count <= request.limit,
              request.asOf == nil || request.asOf == asOf, SupplierInvoiceTerms.date(asOf) != nil,
              Set(payables.map(\.id)).count == payables.count,hasMore == (nextCursor != nil),
              !hasMore || (payables.count == request.limit && nextCursor?.trimmedOrNil != nil && nextCursor != request.cursor)
        else { return false }
        let statuses = request.effectiveStatus?.split(separator:",").map(String.init)
        return payables.allSatisfy { row in
            row.validReceipt(asOf: asOf) && (request.branchId == nil || request.branchId == row.branchId)
                && (request.supplierId == nil || request.supplierId == row.supplierId)
                && (request.currency == nil || request.currency == row.currency)
                && (statuses?.contains(row.effectiveStatus) ?? true)
                && (request.dueFrom.map { row.dueDate >= $0 } ?? true)
                && (request.dueTo.map { row.dueDate <= $0 } ?? true)
        } && zip(payables,payables.dropFirst()).allSatisfy { $0.dueDate <= $1.dueDate }
    }
}

extension AdminPayableAgingResponseDTO {
    func matches(_ request: AdminPayableAgingRequestDTO) -> Bool {
        let codes=AdminPayableAgingBucketCode.allCases.map(\.rawValue)
        return (request.asOf == nil || request.asOf == asOf) && SupplierInvoiceTerms.date(asOf) != nil
            && (request.currency == nil || request.currency == currency)
            && buckets.count == codes.count && Set(buckets.map(\.code)) == Set(codes)
            && buckets.allSatisfy { $0.balance.currency == currency }
    }
}
