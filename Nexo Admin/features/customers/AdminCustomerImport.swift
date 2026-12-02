import CryptoKit
import Foundation

enum AdminCustomerImportState: String, Decodable, Sendable { case ready = "READY", blocked = "BLOCKED", registered = "REGISTERED", reversed = "REVERSED" }

enum CustomerImportIssue: String, Decodable, Sendable, Hashable {
    case columns = "COLUMN_COUNT", control = "CONTROL_CHARACTER", name = "INVALID_NAME", kind = "INVALID_ID_TYPE", number = "INVALID_ID_NUMBER", mail = "INVALID_EMAIL"
    case fileID = "FILE_ID_MATCH", fileName = "FILE_NAME_MATCH", fileEmail = "FILE_EMAIL_MATCH"
    case existingID = "EXISTING_ID", existingName = "EXISTING_NAME", existingEmail = "EXISTING_EMAIL"
    var title: String {
        switch self {
        case .columns: return "Column count differs from the header"
        case .control: return "A field contains a line break or control character"
        case .name: return "Display name is missing or too long"
        case .kind: return "Identification type is missing or unsupported"
        case .number: return "Identification number is missing or invalid"
        case .mail: return "Email address is invalid"
        case .fileID: return "Identification number repeats in this file"
        case .fileName: return "Name repeats in this file"
        case .fileEmail: return "Email address repeats in this file"
        case .existingID: return "An existing identifier matches"
        case .existingName: return "An existing party has this name"
        case .existingEmail: return "An existing party uses this email address"
        }
    }
}

struct AdminCustomerImportRow: Decodable, Sendable, Identifiable {
    let line: Int
    let issues: [CustomerImportIssue]
    let customer: String?
    var id: Int { line }
}

struct AdminCustomerImportReport: Decodable, Sendable {
    let state: AdminCustomerImportState
    let sourceSHA256: String
    let batchId: UUID
    let template: String
    let reviewToken: String?
    let rows: [AdminCustomerImportRow]

    var csv: String {
        func field(_ value: String) -> String {
            var text=value
            if let first=text.first, "=+-@\t\r\n".contains(first) { text="'"+text }
            return "\"" + text.replacingOccurrences(of:"\"",with:"\"\"") + "\""
        }
        return "line,state,issues,customerReference,sourceSHA256\r\n" + rows.map { row in
            [String(row.line),state.rawValue,row.issues.map(\.rawValue).joined(separator:" | "),row.customer ?? "",sourceSHA256].map(field).joined(separator:",")+"\r\n"
        }.joined()
    }

    func validate(_ digest: String) throws {
        let validRows = !rows.isEmpty && rows.count <= 200 && rows.allSatisfy {
            (2...262145).contains($0.line) && Set($0.issues).count == $0.issues.count
        } && zip(rows,rows.dropFirst()).allSatisfy { $0.line < $1.line }
        let values = rows.compactMap(\.customer), hasIssues=rows.contains { !$0.issues.isEmpty }
        guard template == AdminCustomerImportFile.template, sourceSHA256 == digest, validRows,
              Set(values).count == values.count, values.allSatisfy(AdminCustomerDirectoryClient.validRef) else { throw CustomerImportFailure.invalidReport }
        switch state {
        case .ready:
            guard !hasIssues, values.isEmpty, reviewToken.map(AdminCustomerDirectoryClient.validMatchToken) == true else { throw CustomerImportFailure.invalidReport }
        case .blocked:
            guard hasIssues, values.isEmpty, reviewToken == nil else { throw CustomerImportFailure.invalidReport }
        case .registered, .reversed:
            guard !hasIssues, values.count == rows.count, reviewToken == nil else { throw CustomerImportFailure.invalidReport }
        }
    }
}

struct AdminCustomerImportFile: Sendable {
    static let template = "CUSTOMERS_V1"
    static let header = "displayName,identificationType,identificationNumber,email\r\n"
    static let maxBytes = 256 * 1024
    let bytes: Data
    let digest: String
    init(_ bytes: Data) throws {
        guard bytes.count <= Self.maxBytes else { throw CustomerImportFailure.rejected("CUSTOMER_IMPORT_SIZE") }
        self.bytes=bytes
        digest=SHA256.hash(data:bytes).map { String(format:"%02x",$0) }.joined()
    }
}

enum CustomerImportFailure: Error, LocalizedError {
    case rejected(String), busy, invalidReport
    var errorDescription: String? {
        switch self {
        case .busy: return "Another import is being processed. Retry this file to check its receipt."
        case .invalidReport: return "The import response could not be verified."
        case .rejected(let code):
            if code.hasPrefix("CUSTOMER_IMPORT_QUOTING_LINE_"), let line=Int(code.dropFirst("CUSTOMER_IMPORT_QUOTING_LINE_".count)) {
                return "Check the quotation marks in the record starting on line " + String(line) + "."
            }
            switch code {
            case "CUSTOMER_IMPORT_ALREADY_REVERSED": return "This import has been reversed. Reopen the file to see its receipt."
            case "CUSTOMER_IMPORT_REVERSAL_CHANGED": return "The reversal review changed. Refresh it to check the affected customers."
            case "CUSTOMER_IMPORT_SIZE": return "Choose a CSV no larger than 256 KiB."
            case "CUSTOMER_IMPORT_HEADER": return "Use the template header. The email column is optional."
            case "CUSTOMER_IMPORT_ENCODING": return "Save the CSV as UTF-8 without null characters."
            case "CUSTOMER_IMPORT_NO_ROWS": return "Add at least one customer below the header."
            case "CUSTOMER_IMPORT_ROW_LIMIT": return "Choose a file containing up to 200 customers."
            case "CUSTOMER_IMPORT_REVIEW_CHANGED": return "The file or customer directory changed. Preview the file again."
            case "CUSTOMER_IMPORT_SOURCE_UNAVAILABLE","CUSTOMER_IMPORT_RECEIPT_INCOMPLETE": return "This file has an existing import record that needs review."
            default: return "The import request was rejected. Preview the file again."
            }
        }
    }
}

private struct CustomerImportPayload: Encodable, Sendable {
    let template = AdminCustomerImportFile.template
    let contentBase64: String
    let reviewToken: String?
    let confirmation: String?
}

extension AdminCustomerDirectoryClient {
    static let importPreviewPath = path + "/import/preview"
    static let importRegisterPath = path + "/import/register"

    func previewImport(_ file: AdminCustomerImportFile, origin: APICommandContext) async throws -> AdminCustomerImportReport {
        try await importFile(file,review:nil,origin:origin)
    }
    func registerImport(_ file: AdminCustomerImportFile, review: AdminCustomerImportReport, origin: APICommandContext) async throws -> AdminCustomerImportReport {
        try review.validate(file.digest)
        guard review.state == .ready else { throw CustomerImportFailure.invalidReport }
        return try await importFile(file,review:review,origin:origin)
    }
    private func importFile(_ file: AdminCustomerImportFile, review: AdminCustomerImportReport?, origin: APICommandContext) async throws -> AdminCustomerImportReport {
        try matchContext(origin)
        var endpoint=APIEndpoint(path:review == nil ? Self.importPreviewPath : Self.importRegisterPath,method:.post,
                                 requiresOrganization:true,idempotencyKey:review?.batchId.uuidString.lowercased())
        endpoint.customerImportContext=origin
        let body=CustomerImportPayload(contentBase64:file.bytes.base64EncodedString(),reviewToken:review?.reviewToken,
                                      confirmation:review == nil ? nil : "REGISTER_ALL_ROWS")
        let result: AdminCustomerImportReport = try await apiClient.send(endpoint,body:body)
        try matchContext(origin)
        try result.validate(file.digest)
        if let review {
            guard result.state == .registered, result.batchId == review.batchId, result.rows.map(\.line) == review.rows.map(\.line) else {
                throw CustomerImportFailure.invalidReport
            }
        }
        return result
    }
}
