import Foundation

extension AdminSupplierPaymentDTO {
    var verifiedRead: Bool {
        guard verifiedAllocations == true, let auditVisible, let sensitiveVisible,
              id.range(of: #"^spay_[A-Za-z0-9][A-Za-z0-9._-]{0,121}\z"#, options: .regularExpression) != nil
        else { return false }
        if !auditVisible {
            guard createdBy == "restricted", updatedBy == "restricted", recordedBy == nil, voidedBy == nil,
                  allocations.allSatisfy({ $0.createdBy == "restricted" && $0.reversedBy == nil }) else { return false }
        }
        if !sensitiveVisible {
            guard method == nil, reference == nil, notes == nil, attachmentIds == nil, cashMovementId == nil, voidReason == nil,
                  allocations.allSatisfy({ $0.reversalReason == nil }) else { return false }
        }
        if status == "VOIDED" {
            guard let voidedAt, allocations.allSatisfy({ entry in
                entry.status == "REVERSED" && entry.reversedAt == voidedAt
                    && entry.reversedBy == voidedBy && entry.reversalReason == voidReason
            }) else { return false }
        }
        return true
    }
}

extension AdminSupplierPaymentListResponseDTO {
    func matches(_ query: AdminSupplierPaymentListRequestDTO) -> Bool {
        guard (1...250).contains(query.limit), supplierPayments.count <= query.limit,
              Set(supplierPayments.map(\.id)).count == supplierPayments.count,
              hasMore == (nextCursor != nil),
              !hasMore || (supplierPayments.count == query.limit && nextCursor?.trimmedOrNil != nil && nextCursor != query.cursor)
        else { return false }
        let statuses=query.status?.split(separator:",").map(String.init)
        for row in supplierPayments {
            guard row.verifiedRead, SupplierInvoiceTerms.date(row.paymentDate) != nil,
                  query.branchId == nil || query.branchId == row.branchId,
                  query.supplierId == nil || query.supplierId == row.supplierId,
                  query.method == nil || query.method == row.method,
                  statuses?.contains(row.status) ?? true,
                  query.paymentFrom.map({ row.paymentDate >= $0 }) ?? true,
                  query.paymentTo.map({ row.paymentDate <= $0 }) ?? true,
                  query.query.map({ row.paymentNumber.lowercased().contains($0.lowercased()) }) ?? true
            else { return false }
        }
        return zip(supplierPayments,supplierPayments.dropFirst()).allSatisfy { $0.paymentDate >= $1.paymentDate }
    }
}
