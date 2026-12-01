import Foundation

/// Quantities on confirmed receipts linked to one order, expressed in each order line's own unit.
struct AdminOrderDeliveryReview: Equatable, Sendable {
    struct Line: Identifiable, Equatable, Sendable {
        let id: String
        let description: String
        let unit: String
        let ordered: Decimal
        let acceptedOnOrder: Decimal
        fileprivate(set) var delivered: Decimal = 0
        fileprivate(set) var accepted: Decimal = 0
        fileprivate(set) var rejected: Decimal = 0

        var difference: Decimal { acceptedOnOrder - accepted }
        var outstanding: Decimal { ordered - acceptedOnOrder }
    }

    let orderId: String
    let version: Int64
    let status: AdminPurchaseOrderStatus
    let lines: [Line]
    let receiptCount: Int
    let unassignedLines: Int
    var needsReview: Bool { unassignedLines > 0 || lines.contains { $0.difference != 0 } }

    enum ReadError: LocalizedError {
        case changed, mixedScope, invalidPage, invalidQuantity

        var errorDescription: String? {
            switch self {
            case .changed: return "The delivery records changed during the review. Please refresh."
            case .mixedScope: return "The response does not belong to the selected order, branch and supplier."
            case .invalidPage: return "The receipt list is incomplete. Please refresh."
            case .invalidQuantity: return "A receipt quantity could not be reconciled exactly."
            }
        }
    }

    private struct Scan {
        var lines: [Line]
        var receiptVersions: [String: Int64] = [:]
        var unassigned = 0
        var pages = 0
    }

    /// The order is read on both sides of the receipt scan. A paginated scan is repeated to
    /// detect a new or backdated confirmation, including a delivery in which every unit was rejected.
    @MainActor
    static func load(
        id: String, branch: String, supplier: String, pageSize: Int = 50,
        checkContext: () throws -> Void,
        order: (String) async throws -> AdminPurchaseOrder,
        receipts: (AdminPurchaseReceiptListQuery) async throws -> AdminPurchaseReceiptPage
    ) async throws -> Self {
        func check() throws {
            try Task.checkCancellation()
            try checkContext()
        }
        func readOrder() async throws -> AdminPurchaseOrder {
            try check()
            let value = try await order(id)
            try check()
            guard value.id == id, value.branchId == branch, value.supplierId == supplier else { throw ReadError.mixedScope }
            return value
        }
        func scan(_ document: AdminPurchaseOrder) async throws -> Scan {
            let indices = Dictionary(grouping: document.lines.indices, by: { document.lines[$0].id })
            guard !indices.isEmpty, indices.values.allSatisfy({ $0.count == 1 }) else { throw ReadError.invalidPage }
            var result = Scan(lines: document.lines.map {
                Line(id: $0.id, description: $0.descriptionSnapshot, unit: $0.orderedQuantity.unitCode,
                     ordered: $0.orderedQuantity.value, acceptedOnOrder: $0.receivedQuantity)
            })
            var cursor: String?
            var seen = Set<String>()
            repeat {
                try check()
                let query = AdminPurchaseReceiptListQuery(branchId: branch, supplierId: supplier, purchaseOrderId: id,
                    status: .confirmed, receivedFrom: nil, receivedTo: nil, limit: pageSize, cursor: cursor)
                let page = try await receipts(query)
                try check()
                result.pages += 1
                guard page.receipts.count <= pageSize, page.hasMore == (page.nextCursor != nil) else { throw ReadError.invalidPage }
                if let next = page.nextCursor {
                    guard page.receipts.count == pageSize, !next.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                          seen.insert(next).inserted else { throw ReadError.invalidPage }
                }
                for receipt in page.receipts {
                    guard receipt.branchId == branch, receipt.supplierId == supplier, receipt.purchaseOrderId == id,
                          receipt.status == .confirmed else { throw ReadError.mixedScope }
                    guard result.receiptVersions.updateValue(receipt.version, forKey: receipt.id) == nil else { throw ReadError.changed }
                    var receiptLines = Set<String>()
                    for entry in receipt.lines {
                        guard receiptLines.insert(entry.id).inserted else { throw ReadError.invalidPage }
                        guard let key = entry.purchaseOrderLineId, let index = indices[key]?.first,
                              document.lines[index].catalogItemId == entry.catalogItemId,
                              document.lines[index].kind == entry.kind, result.lines[index].unit == entry.unitCode else {
                            result.unassigned += 1
                            continue
                        }
                        guard entry.acceptedQuantity >= 0, entry.rejectedQuantity >= 0,
                              try add(entry.acceptedQuantity, entry.rejectedQuantity) == entry.receivedQuantity.value
                        else { throw ReadError.invalidQuantity }
                        result.lines[index].delivered = try add(result.lines[index].delivered, entry.receivedQuantity.value)
                        result.lines[index].accepted = try add(result.lines[index].accepted, entry.acceptedQuantity)
                        result.lines[index].rejected = try add(result.lines[index].rejected, entry.rejectedQuantity)
                    }
                }
                cursor = page.nextCursor
            } while cursor != nil
            return result
        }

        guard (1...100).contains(pageSize) else { throw ReadError.invalidPage }
        for attempt in 1...2 {
            do {
                let initial = try await readOrder()
                let first = try await scan(initial)
                if first.pages > 1 {
                    let second = try await scan(initial)
                    guard first.receiptVersions == second.receiptVersions, first.lines == second.lines,
                          first.unassigned == second.unassigned else { throw ReadError.changed }
                }
                let final = try await readOrder()
                guard initial == final else { throw ReadError.changed }
                return Self(orderId: id, version: initial.version, status: initial.status, lines: first.lines,
                            receiptCount: first.receiptVersions.count, unassignedLines: first.unassigned)
            } catch ReadError.changed where attempt == 1 {
                continue
            }
        }
        throw ReadError.changed
    }

    private static func add(_ left: Decimal, _ right: Decimal) throws -> Decimal {
        var a = left, b = right, result = Decimal()
        guard NSDecimalAdd(&result, &a, &b, .plain) == .noError else { throw ReadError.invalidQuantity }
        return result
    }
}
