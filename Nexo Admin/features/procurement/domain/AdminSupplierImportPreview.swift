import CryptoKit
import Foundation

enum SupplierImportFinding: String, CaseIterable, Sendable {
    case columnCount = "COLUMN_COUNT"
    case legalName = "INVALID_LEGAL_NAME"
    case tradeName = "INVALID_TRADE_NAME"
    case identification = "INVALID_IDENTIFICATION"
    case duplicateIdentity = "FILE_IDENTITY_MATCH"
    case duplicateName = "FILE_NAME_MATCH"
    case registeredIdentity = "REGISTERED_IDENTITY"
    case registeredName = "REGISTERED_NAME"
    case identityUnchecked = "IDENTITY_UNCHECKED"
    case invalidDraft = "INVALID_DRAFT"
    case sourceConflict = "SOURCE_CONFLICT"

    var title: String {
        switch self {
        case .columnCount: return "Wrong number of columns"
        case .legalName: return "Check the legal name (1–256 characters)"
        case .tradeName: return "Check the trading name (up to 256 characters)"
        case .identification: return "Use RUC, CEDULA, PASSPORT, FOREIGN_TAX_ID or OTHER with an identification number"
        case .duplicateIdentity: return "Identification repeated in this file"
        case .duplicateName: return "Name repeated in this file"
        case .registeredIdentity: return "Identification already registered"
        case .registeredName: return "Name already registered"
        case .identityUnchecked: return "Identification check requires additional permission"
        case .sourceConflict: return "This source line already has a different registration receipt"
        case .invalidDraft: return "The server rejected this row"
        }
    }
}

struct SupplierImportRow: Identifiable, Sendable {
    var id: Int { line }
    let line: Int
    let name: String
    let findings: [SupplierImportFinding]
    let matches: Int
    var draft: AdminSupplierWriteInput? = nil
    var registered: SupplierImportReceipt? = nil
    var reversalId: UUID? = nil
}

struct SupplierImportReport: Sendable {
    let origin: APICommandContext
    let sourceSHA256: String
    let rows: [SupplierImportRow]
    var clearCount: Int { rows.filter { $0.findings.isEmpty && $0.registered == nil }.count }
    var registeredCount: Int { rows.filter { $0.registered != nil && $0.reversalId == nil }.count }
    var reversedCount: Int { rows.filter { $0.reversalId != nil }.count }
    var reviewCount: Int { rows.filter { !$0.findings.isEmpty }.count }

    // Only fixed codes, numbers and the source fingerprint leave the screen.
    var csv: String {
        var lines = ["source_sha256,source_line,result,issues,directory_name_matches"]
        for row in rows {
            let codes = row.findings.map(\.rawValue).joined(separator: "|")
            let state: String
            if row.reversalId != nil { state = "REVERSED" }
            else if row.registered != nil { state = "REGISTERED" }
            else { state = codes.isEmpty ? "CLEAR" : "REVIEW" }
            lines.append("\(sourceSHA256),\(row.line),\(state),\(codes),\(row.matches)")
        }
        return lines.joined(separator: "\r\n") + "\r\n"
    }
}

enum AdminSupplierImportPreview {
    typealias Context = @Sendable () throws -> APICommandContext?
    typealias Review = @Sendable (AdminSupplierWriteInput, APICommandContext) async throws -> AdminSupplierRegistrationReview

    private struct Row {
        let line: Int
        let values: [String: String]
        var findings: [SupplierImportFinding] = []

        var legalName: String { values["legalName"] ?? "" }
        var tradeName: String { values["tradeName"] ?? "" }
        var number: String { values["identificationNumber"] ?? "" }
        var kind: AdminSupplierIdentificationType? {
            AdminSupplierIdentificationType(rawValue: (values["identificationType"] ?? "").uppercased())
        }
        var names: Set<String> {
            Set([legalName, tradeName].map {
                $0.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
            }.filter { !$0.isEmpty })
        }
        var identity: String? {
            guard let kind else { return nil }
            // The registration service normalises UTF-16 characters using Kotlin Char.isLetterOrDigit.
            let canonical = number.uppercased().unicodeScalars.filter { scalar in
                guard scalar.value <= 0xffff else { return false }
                switch scalar.properties.generalCategory {
                case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter, .decimalNumber: return true
                default: return false
                }
            }
            guard !canonical.isEmpty else { return nil }
            return kind.rawValue + "/" + String(canonical)
        }

        init(_ record: SupplierCSVRecord, header: [String]) {
            line = record.line
            guard record.fields.count == header.count else {
                values = [:]
                findings = [.columnCount]
                return
            }
            values = Dictionary(uniqueKeysWithValues: zip(header, record.fields.map {
                $0.trimmingCharacters(in: .whitespacesAndNewlines)
            }))
            if legalName.isEmpty || legalName.utf16.count > 256 { findings.append(.legalName) }
            if tradeName.utf16.count > 256 { findings.append(.tradeName) }
            if !(values["identificationType"] ?? "").isEmpty || !number.isEmpty {
                if identity == nil || number.utf16.count > 256 { findings.append(.identification) }
            }
        }

        func draft(includeIdentity: Bool) -> AdminSupplierWriteInput {
            .init(legalName: legalName, tradeName: tradeName, identificationType: includeIdentity ? kind : nil,
                  identificationNumber: includeIdentity ? number : "", email: "", phone: "", address: "",
                  categories: [], contacts: [], paymentTermsMode: .immediate, netDays: nil, paymentTermsLabel: "",
                  paymentTermsNotes: "", notes: "", expectedVersion: nil, idempotencyKey: "")
        }
    }

    static func run(_ data: Data, origin: APICommandContext, permissions: Set<String>,
                    current: Context, review: Review) async throws -> SupplierImportReport {
        guard AdminSupplierAccess.canCreate(permissions) else { throw AppError.forbidden }
        func checkScope() throws {
            try Task.checkCancellation()
            guard try current() == origin else { throw APICommandError.contextChanged }
        }
        try checkScope()
        let csv = try AdminSupplierImportCSV(data)
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let rows = csv.rows.map { Row($0, header: csv.header) }
        let sensitive = AdminSupplierAccess.canViewSensitive(permissions)
        var nameCounts: [String: Int] = [:]
        var identityCounts: [String: Int] = [:]
        for row in rows {
            for name in row.names { nameCounts[name, default: 0] += 1 }
            if let key = row.identity { identityCounts[key, default: 0] += 1 }
        }
        var result: [SupplierImportRow] = []
        for row in rows {
            try checkScope()
            var issues = row.findings
            if let key = row.identity, identityCounts[key, default: 0] > 1 { issues.append(.duplicateIdentity) }
            if row.names.contains(where: { nameCounts[$0, default: 0] > 1 }) { issues.append(.duplicateName) }
            var count = 0
            var eligible: AdminSupplierWriteInput?
            var registered: SupplierImportReceipt?
            var reversalId: UUID?
            if issues.isEmpty {
                do {
                    var draft = row.draft(includeIdentity: sensitive)
                    let source = SupplierImportSource(sha256: digest, line: row.line)
                    draft.importSource = source
                    let decision = try await review(draft, origin)
                    try checkScope()
                    let status = try decision.status(for: source)
                    if !sensitive && row.identity != nil { issues.append(.identityUnchecked) }
                    switch status.state {
                    case .registered:
                        if issues.isEmpty { registered = status.receipt; reversalId = status.reversalId }
                    case .sourceConflict:
                        if issues.isEmpty { issues.append(.sourceConflict) }
                    case .available:
                        count = decision.matchCount
                        switch decision.decision {
                        case .clear: if issues.isEmpty { eligible = draft }
                        case .reviewName: issues.insert(.registeredName, at: 0)
                        case .identityConflict: issues.insert(.registeredIdentity, at: 0)
                        }
                    }
                } catch AdminSupplierRegistrationError.invalidDraft {
                    try checkScope()
                    issues.append(.invalidDraft)
                }
            }
            result.append(.init(line: row.line, name: row.legalName, findings: issues, matches: count, draft: eligible, registered: registered, reversalId: reversalId))
        }
        try checkScope()
        return SupplierImportReport(origin: origin, sourceSHA256: digest, rows: result)
    }
}
