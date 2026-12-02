import Foundation

enum CustomerDetailField: String, CaseIterable, Codable, Sendable {
    case displayName, email, phone, billingLines, notes
    var title: String {
        switch self {
        case .displayName: return "Display name"
        case .email: return "Primary email"
        case .phone: return "Primary phone"
        case .billingLines: return "Primary billing address lines"
        case .notes: return "Customer notes"
        }
    }
}

enum CustomerDetailRestriction: String, Decodable, Sendable {
    case finalConsumer = "FINAL_CONSUMER"
    case inactive = "CUSTOMER_INACTIVE"
    case partyUnavailable = "PARTY_UNAVAILABLE"
    case merged = "MERGE_LINK"
    case shared = "SHARED_PARTY"
    var message: String {
        switch self {
        case .finalConsumer: return "The final consumer profile is protected."
        case .inactive: return "Only active customers can be edited here."
        case .partyUnavailable: return "The underlying party is inactive or outside its validity dates."
        case .merged: return "This customer belongs to a merge. Review its customer links."
        case .shared: return "These details also belong to another role or customer profile."
        }
    }
}

enum CustomerDetailReason: String, Codable, CaseIterable, Sendable {
    case customer = "CUSTOMER_REQUEST"
    case correction = "DATA_CORRECTION"
    var title: String { self == .customer ? "Customer request" : "Data correction" }
}

struct AdminCustomerDetails: Decodable, Equatable, Sendable {
    let displayName: String, email: String?, phone: String?, billingLines: [String]?, notes: String?
    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CustomerDetailField.self)
        displayName = try box.decode(String.self, forKey: .displayName)
        email = try box.decode(String?.self, forKey: .email)
        phone = try box.decode(String?.self, forKey: .phone)
        billingLines = try box.decode([String]?.self, forKey: .billingLines)
        notes = try box.decode(String?.self, forKey: .notes)
    }
}

extension CustomerDetailField: CodingKey {}

struct AdminCustomerDetailReview: Decodable, Sendable {
    let customer: String, version: Int64, restriction: CustomerDetailRestriction?, fields: AdminCustomerDetails?,
        reviewToken: String?
    private enum Keys: String, CodingKey { case customer, version, restriction, fields, reviewToken }
    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: Keys.self)
        customer = try box.decode(String.self, forKey: .customer)
        version = try box.decode(Int64.self, forKey: .version)
        restriction = try box.decode(CustomerDetailRestriction?.self, forKey: .restriction)
        fields = try box.decode(AdminCustomerDetails?.self, forKey: .fields)
        reviewToken = try box.decode(String?.self, forKey: .reviewToken)
    }
    func valid(for ref: String) -> Bool {
        guard customer == ref, version >= 0, version < Int64.max else { return false }
        if restriction != nil { return fields == nil && reviewToken == nil }
        return fields.map { !$0.displayName.isEmpty } == true
            && reviewToken.map(AdminCustomerDirectoryClient.validMatchToken) == true
    }
}

enum CustomerDetailValue: Encodable, Equatable, Sendable {
    case text(String)
    case lines([String])
    case clear
    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .text(let value): try container.encode(value)
        case .lines(let lines): try container.encode(lines)
        case .clear: try container.encodeNil()
        }
    }
    var shown: String {
        switch self {
        case .text(let value): return value
        case .lines(let values): return values.joined(separator: "\n")
        case .clear: return "None"
        }
    }
}

struct CustomerDetailDraft: Equatable, Sendable {
    var displayName = "", email = "", phone = "", billingLines = "", notes = ""
    init(_ fields: AdminCustomerDetails? = nil) {
        guard let fields else { return }
        displayName = fields.displayName
        email = fields.email ?? ""
        phone = fields.phone ?? ""
        billingLines = fields.billingLines?.joined(separator: "\n") ?? ""
        notes = fields.notes ?? ""
    }
    subscript(field: CustomerDetailField) -> String {
        switch field {
        case .displayName: return displayName
        case .email: return email
        case .phone: return phone
        case .billingLines: return billingLines
        case .notes: return notes
        }
    }
    func edits(from original: AdminCustomerDetails) throws -> [String: CustomerDetailValue] {
        let prior = CustomerDetailDraft(original)
        var changes = [String: CustomerDetailValue]()
        for f in CustomerDetailField.allCases where self[f] != prior[f] {
            let text = self[f].trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty && f != .displayName {
                if !prior[f].isEmpty { changes[f.rawValue] = .clear }
                continue
            }
            func valid(_ s: String, _ max: Int, _ multiline: Bool = false) -> Bool {
                !s.isEmpty && s.unicodeScalars.count <= max
                    && !s.unicodeScalars.contains {
                        CharacterSet.controlCharacters.contains($0) && !(multiline && $0.value == 10)
                    }
            }
            var value = CustomerDetailValue.text(text)
            switch f {
            case .displayName:
                guard valid(text, 256) else {
                    throw AppError.validation("Enter a display name of up to 256 characters.")
                }
            case .email:
                let address = text.lowercased()
                guard valid(address, 512),
                    address.range(of: #"^[^\s@]+@[^\s@]+$"#, options: .regularExpression) != nil
                else { throw AppError.validation("Enter a valid email address.") }
                value = .text(address)
            case .phone:
                let digits = CharacterSet.decimalDigits
                let allowed = CharacterSet(charactersIn: "+()- ./").union(digits)
                guard valid(text, 512), text.unicodeScalars.contains(where: digits.contains),
                    text.unicodeScalars.allSatisfy(allowed.contains)
                else {
                    throw AppError.validation("Enter a phone number with digits and optional dialling punctuation.")
                }
            case .billingLines:
                let lines = text.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
                guard (1...8).contains(lines.count), lines.allSatisfy({ valid($0, 2048) }) else {
                    throw AppError.validation("Enter up to eight address lines of up to 2,048 characters each.")
                }
                if lines == original.billingLines { continue }
                value = .lines(lines)
            case .notes:
                guard valid(text, 4096, true) else {
                    throw AppError.validation("Enter notes of up to 4,096 characters.")
                }
            }
            if case .text(let t) = value, t == prior[f] { continue }
            changes[f.rawValue] = value
        }
        guard !changes.isEmpty else { throw AppError.validation("Change at least one field before reviewing.") }
        return changes
    }
}

struct CustomerDetailCommand: Encodable, Sendable {
    let customer: String, reviewToken: String, reason: CustomerDetailReason, changes: [String: CustomerDetailValue]
    let confirmation = "UPDATE_CUSTOMER_DETAILS"
}

struct AdminCustomerDetailReceipt: Decodable, Sendable {
    let customer: String, version: Int64, reviewToken: String, receiptId: UUID, commandKey: UUID
    let reason: CustomerDetailReason, changedFields: [CustomerDetailField]
}

extension AdminCustomerDirectoryClient {
    static let detailsPath = path + "/details"
    func detailReview(for customer: String, origin: APICommandContext) async throws -> AdminCustomerDetailReview {
        try matchContext(origin)
        guard Self.validRef(customer) else { throw AppError.validation("Choose a customer from the directory.") }
        var endpoint = APIEndpoint(
            path: Self.detailsPath, method: .get, queryItems: [.init(name: "customer", value: customer)],
            requiresOrganization: true)
        endpoint.readContext = origin
        let review: AdminCustomerDetailReview = try await apiClient.send(endpoint)
        try matchContext(origin)
        guard review.valid(for: customer) else {
            throw AppError.decoding("The customer detail review is inconsistent.")
        }
        return review
    }
    func saveDetails(
        _ command: CustomerDetailCommand, review: AdminCustomerDetailReview, key: UUID,
        origin: APICommandContext
    ) async throws -> AdminCustomerDetailReceipt {
        try matchContext(origin)
        guard Self.validRef(command.customer), review.valid(for: command.customer), review.fields != nil,
            review.reviewToken == command.reviewToken,
            !command.changes.isEmpty, command.changes.keys.allSatisfy({ CustomerDetailField(rawValue: $0) != nil })
        else { throw AppError.validation("Reopen the customer details before saving.") }
        var endpoint = APIEndpoint(
            path: Self.detailsPath, method: .post, requiresOrganization: true,
            idempotencyKey: key.uuidString.lowercased())
        endpoint.customerMatchContext = origin
        let receipt: AdminCustomerDetailReceipt = try await apiClient.send(endpoint, body: command)
        try matchContext(origin)
        guard receipt.customer == command.customer, receipt.version == review.version + 1,
            receipt.commandKey == key,
            receipt.reason == command.reason, receipt.reviewToken == command.reviewToken,
            receipt.changedFields.map(\.rawValue).sorted() == command.changes.keys.sorted()
        else { throw AppError.decoding("The receipt does not match these customer edits.") }
        return receipt
    }
}
