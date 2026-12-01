import Foundation

enum SupplierImportReversalOperation: Sendable {
    case preview, apply
}

struct SupplierImportReversalRequest: Encodable, Equatable, Sendable {
    let source: SupplierImportSource
    let registrationId: UUID
    let supplierId: String
    let command = "REVERSE_IMPORT_ROW"
    private enum CodingKeys: String, CodingKey { case command, source, registrationId }
}

enum SupplierImportReversalState: String, Decodable, Sendable {
    case eligible = "ELIGIBLE", changed = "CHANGED", inUse = "IN_USE", reversed = "REVERSED"

    var description: String {
        switch self {
        case .eligible: return "Can be reversed"
        case .changed: return "Supplier details or status have changed"
        case .inUse: return "Supplier is in use"
        case .reversed: return "Already reversed"
        }
    }
}

struct SupplierImportReversalDecision: Decodable, Equatable, Sendable {
    let supplierId: String
    let registrationId: UUID
    let source: SupplierImportSource
    let state: SupplierImportReversalState
    var reversalId: UUID? = nil
    var requestId: UUID? = nil
    var idempotencyReplayed: Bool? = nil
    var appliedVersion: Int64? = nil
    var appliedStatus: String? = nil

    func validate(_ request: SupplierImportReversalRequest, operation: SupplierImportReversalOperation) throws {
        guard supplierId == request.supplierId, registrationId == request.registrationId, source == request.source,
              (state == .reversed) == (reversalId != nil), reversalId != registrationId
        else { throw AdminSupplierRegistrationError.invalidResponse }
        switch operation {
        case .preview:
            guard requestId == nil, idempotencyReplayed == nil, appliedStatus == nil, appliedVersion == nil
            else { throw AdminSupplierRegistrationError.invalidResponse }
        case .apply:
            guard state == .reversed, requestId == reversalId, appliedStatus == "INACTIVE", appliedVersion == 2, idempotencyReplayed != nil
            else { throw AdminSupplierRegistrationError.invalidResponse }
        }
    }
}

struct SupplierImportReversalPlan: Sendable {
    let origin: APICommandContext
    let sourceSHA256: String
    let rows: [SupplierImportReversalDecision]
    var eligibleCount: Int { rows.filter { $0.state == .eligible }.count }
    var protectedCount: Int { rows.filter { $0.state == .changed || $0.state == .inUse }.count }
    var csv: String {
        let lines = rows.map { "\($0.source.sha256),\($0.source.line),\($0.state.rawValue)" }
        return (["source_sha256,source_line,reversal_status"] + lines).joined(separator: "\r\n") + "\r\n"
    }
}

enum AdminSupplierImportReversal {
    typealias Perform = @Sendable (SupplierImportReversalRequest, APICommandContext, SupplierImportReversalOperation) async throws -> SupplierImportReversalDecision

    struct InterruptedRow: LocalizedError {
        let line: Int
        var errorDescription: String? { "Reversal stopped at line \(line). Refresh the preview to check its receipt before continuing." }
    }

    private static func check(_ origin: APICommandContext, _ permissions: Set<String>, _ current: AdminSupplierImportPreview.Context) throws {
        try Task.checkCancellation()
        guard AdminSupplierAccess.canManageStatus(permissions) else { throw AppError.forbidden }
        guard try current() == origin else { throw APICommandError.contextChanged }
    }

    static func preview(_ report: SupplierImportReport, origin: APICommandContext, permissions: Set<String>,
                        current: AdminSupplierImportPreview.Context, perform: Perform) async throws -> SupplierImportReversalPlan {
        try check(origin, permissions, current)
        guard report.origin == origin else { throw APICommandError.contextChanged }
        var decisions: [SupplierImportReversalDecision] = []
        for row in report.rows {
            guard row.findings.isEmpty, let receipt = row.registered else { continue }
            let request = SupplierImportReversalRequest(source: .init(sha256: report.sourceSHA256, line: row.line),
                registrationId: receipt.requestId, supplierId: receipt.supplierId)
            try check(origin, permissions, current)
            let result = try await perform(request,origin,.preview)
            try check(origin, permissions, current)
            try result.validate(request,operation:.preview)
            guard row.reversalId == nil || row.reversalId == result.reversalId else { throw AdminSupplierRegistrationError.invalidResponse }
            decisions.append(result)
        }
        return .init(origin: origin, sourceSHA256: report.sourceSHA256, rows: decisions)
    }

    static func apply(_ plan: SupplierImportReversalPlan, origin: APICommandContext, permissions: Set<String>,
                      current: AdminSupplierImportPreview.Context, perform: Perform) async throws -> SupplierImportReversalPlan {
        try check(origin, permissions, current)
        guard plan.origin == origin else { throw APICommandError.contextChanged }
        var decisions = plan.rows
        for index in decisions.indices where decisions[index].state == .eligible {
            let row = decisions[index]
            guard row.source.sha256 == plan.sourceSHA256 else { throw AdminSupplierRegistrationError.invalidResponse }
            let request = SupplierImportReversalRequest(source: row.source, registrationId: row.registrationId, supplierId: row.supplierId)
            try check(origin, permissions, current)
            do {
                let result = try await perform(request,origin,.apply)
                try check(origin, permissions, current)
                try result.validate(request,operation:.apply)
                decisions[index] = result
            } catch {
                try check(origin, permissions, current)
                throw InterruptedRow(line: row.source.line)
            }
        }
        return .init(origin: origin, sourceSHA256: plan.sourceSHA256, rows: decisions)
    }
}
