import Foundation

enum CustomerReversalState: String, Decodable, Sendable { case eligible = "ELIGIBLE", blocked = "BLOCKED", reversed = "REVERSED" }
enum CustomerReversalRowState: String, Decodable, Sendable {
    case eligible = "ELIGIBLE", changed = "CHANGED", inUse = "IN_USE", reversed = "REVERSED"
    var title: String {
        switch self {
        case .eligible: return "Eligible"
        case .changed: return "Customer details have changed"
        case .inUse: return "Referenced by another record"
        case .reversed: return "Deactivated by this reversal"
        }
    }
}

struct CustomerReversalRow: Decodable, Identifiable, Sendable {
    let line: Int
    let customer: String
    let state: CustomerReversalRowState
    var id: Int { line }
}

struct AdminCustomerReversalReport: Decodable, Sendable {
    let batchId: UUID
    let sourceSHA256: String
    let state: CustomerReversalState
    let receiptId: UUID?
    let reviewToken: String?
    let rows: [CustomerReversalRow]

    func validate(batch: UUID, digest: String) throws {
        guard batchId == batch, sourceSHA256 == digest, AdminCustomerDirectoryClient.validMatchToken(digest),
              (1...200).contains(rows.count), Set(rows.map(\.customer)).count == rows.count,
              rows.allSatisfy({ (2...262145).contains($0.line) && AdminCustomerDirectoryClient.validRef($0.customer) }),
              zip(rows,rows.dropFirst()).allSatisfy({ $0.line < $1.line }) else { throw CustomerImportFailure.invalidReport }
        switch state {
        case .eligible:
            guard receiptId == nil, reviewToken.map(AdminCustomerDirectoryClient.validMatchToken) == true,
                  rows.allSatisfy({ $0.state == .eligible }) else { throw CustomerImportFailure.invalidReport }
        case .blocked:
            guard receiptId == nil, reviewToken == nil, rows.allSatisfy({ $0.state != .reversed }),
                  rows.contains(where:{ $0.state == .changed || $0.state == .inUse }) else { throw CustomerImportFailure.invalidReport }
        case .reversed:
            guard receiptId != nil, reviewToken == nil, rows.allSatisfy({ $0.state == .reversed }) else { throw CustomerImportFailure.invalidReport }
        }
    }

    func verifySourceRows(_ original: AdminCustomerImportReport) throws {
        try original.validate(sourceSHA256)
        guard original.batchId == batchId, original.state == .registered || original.state == .reversed,
              original.rows.map(\.line) == rows.map(\.line),
              original.rows.compactMap(\.customer) == rows.map(\.customer) else { throw CustomerImportFailure.invalidReport }
    }
}

extension AdminCustomerDirectoryClient {
    static let reversalPreviewPath = path + "/import/reversal-preview"
    static let reverseImportPath = path + "/import/reverse"

    func reviewImportReversal(batch: UUID, digest: String, origin: APICommandContext) async throws -> AdminCustomerReversalReport {
        try await requestReversal(batch:batch,digest:digest,approval:nil,origin:origin)
    }

    func reverseImport(_ review: AdminCustomerReversalReport, origin: APICommandContext) async throws -> AdminCustomerReversalReport {
        try review.validate(batch:review.batchId,digest:review.sourceSHA256)
        guard review.state == .eligible, let token=review.reviewToken else { throw CustomerImportFailure.invalidReport }
        let result=try await requestReversal(batch:review.batchId,digest:review.sourceSHA256,approval:token,origin:origin)
        guard result.state == .reversed, result.rows.map(\.line)==review.rows.map(\.line),
              result.rows.map(\.customer)==review.rows.map(\.customer) else { throw CustomerImportFailure.invalidReport }
        return result
    }

    private func requestReversal(batch: UUID, digest: String, approval: String?, origin: APICommandContext) async throws -> AdminCustomerReversalReport {
        try matchContext(origin)
        guard Self.validMatchToken(digest) else { throw CustomerImportFailure.invalidReport }
        let ref=batch.uuidString.lowercased()
        var endpoint=APIEndpoint(path:approval == nil ? Self.reversalPreviewPath : Self.reverseImportPath,
                                 method:.post,requiresOrganization:true,idempotencyKey:approval == nil ? nil : ref)
        endpoint.customerImportContext=origin
        var body=["batchId":ref,"sourceSHA256":digest]
        if let approval { body["reviewToken"]=approval; body["confirmation"]="DEACTIVATE_ALL_IMPORTED_CUSTOMERS" }
        let report: AdminCustomerReversalReport=try await apiClient.send(endpoint,body:body)
        try matchContext(origin)
        try report.validate(batch:batch,digest:digest)
        return report
    }
}
