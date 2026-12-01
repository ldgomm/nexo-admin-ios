import CryptoKit
import Foundation

struct SupplierImportSource: Codable, Equatable, Sendable {
    let sha256: String
    let line: Int

    var commandKey: String {
        let name = Data("nexo.supplier-import/v1\n\(sha256)\n\(line)".utf8)
        var bytes = Array(SHA256.hash(data: name).prefix(16))
        bytes[6] = (bytes[6] & 0x0f) | 0x80
        bytes[8] = (bytes[8] & 0x3f) | 0x80
        return [0..<4,4..<6,6..<8,8..<10,10..<16].map { range in
            bytes[range].map { String(format: "%02x",$0) }.joined()
        }.joined(separator: "-")
    }
}

struct SupplierImportReceipt: Equatable, Identifiable, Sendable {
    let supplierId: String
    let requestId: UUID
    var id: UUID { requestId }
}

struct SupplierImportStatus: Decodable, Equatable, Sendable {
    enum State: String, Decodable, Sendable {
        case available = "AVAILABLE", registered = "REGISTERED", sourceConflict = "SOURCE_CONFLICT"
    }
    let source: SupplierImportSource
    let state: State
    var supplierId: String? = nil
    var requestId: UUID? = nil
    var reversalId: UUID? = nil

    var receipt: SupplierImportReceipt? {
        guard state == .registered, let supplierId, let requestId,
              supplierId.range(of: #"^sup_[A-Za-z0-9][A-Za-z0-9._-]{0,123}\z"#, options: .regularExpression) != nil
        else { return nil }
        return .init(supplierId: supplierId, requestId: requestId)
    }
}

extension AdminSupplierRegistrationReview {
    func status(for expected: SupplierImportSource) throws -> SupplierImportStatus {
        try validate()
        guard let status = importStatus, status.source == expected else { throw AdminSupplierRegistrationError.invalidResponse }
        switch status.state {
        case .available:
            guard status.reversalId == nil, status.supplierId == nil, status.requestId == nil else { throw AdminSupplierRegistrationError.invalidResponse }
        case .registered:
            guard decision == .clear, status.receipt != nil, status.reversalId != status.requestId else { throw AdminSupplierRegistrationError.invalidResponse }
        case .sourceConflict:
            guard decision == .clear, status.reversalId == nil, status.supplierId == nil, status.requestId == nil else { throw AdminSupplierRegistrationError.invalidResponse }
        }
        return status
    }
}

enum AdminSupplierImportRegistration {
    typealias Create = @Sendable (AdminSupplierWriteInput, APICommandContext) async throws -> SupplierImportReceipt

    static func apply(_ report: SupplierImportReport, origin: APICommandContext, permissions: Set<String>,
                      current: AdminSupplierImportPreview.Context, create: Create,
                      review: AdminSupplierImportPreview.Review) async throws -> SupplierImportReport {
        guard AdminSupplierAccess.canCreate(permissions) else { throw AppError.forbidden }
        func checkScope() throws {
            try Task.checkCancellation()
            guard report.origin == origin, try current() == origin else { throw APICommandError.contextChanged }
        }
        try checkScope()
        var rows = report.rows
        for index in rows.indices {
            let row = rows[index]
            guard row.findings.isEmpty && row.registered == nil else { continue }
            let expected = SupplierImportSource(sha256: report.sourceSHA256, line: row.line)
            guard let draft = row.draft, draft.importSource == expected else { throw AdminSupplierRegistrationError.invalidResponse }
            guard draft.identificationType == nil || AdminSupplierAccess.canViewSensitive(permissions) else { throw AppError.forbidden }
            try checkScope()
            let applied = try await create(draft, origin)
            try checkScope()
            let fresh = try await review(draft, origin)
            try checkScope()
            guard try fresh.status(for: expected).receipt == applied else { throw AdminSupplierRegistrationError.invalidResponse }
            rows[index].registered = applied
            rows[index].draft = nil
        }
        return .init(origin: origin, sourceSHA256: report.sourceSHA256, rows: rows)
    }
}
