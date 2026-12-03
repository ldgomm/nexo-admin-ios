import Foundation

enum PaymentTermsHistorySection: String, Decodable, CaseIterable, Sendable {
    case changes = "CHANGES"
    case orders = "ORDERS"

    var title: String { self == .orders ? "Orders" : "Default changes" }
}

struct PaymentTermsChangeRecord: Decodable, Identifiable, Sendable {
    let id: UUID
    let version: Int64
    let days: Int?
    let reason: CustomerStatusReason
    let recordedAt: String

    private enum CodingKeys: String, CodingKey { case id, version, days, reason, recordedAt }
    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        id = try fields.decode(UUID.self, forKey: .id)
        version = try fields.decode(Int64.self, forKey: .version)
        days = try fields.decode(Int?.self, forKey: .days)
        reason = try fields.decode(CustomerStatusReason.self, forKey: .reason)
        recordedAt = try fields.decode(String.self, forKey: .recordedAt)
    }

    var date: Date? { creditHistoryDate(recordedAt) }
    var valid: Bool { version > 0 && date != nil && (days.map { (0...3650).contains($0) } ?? true) }
}

struct PaymentTermsOrderRecord: Decodable, Identifiable, Sendable {
    enum Source: String, Decodable, Sendable { case direct = "DIRECT", proforma = "PROFORMA", imported = "IMPORT" }
    struct AppliedDefault: Decodable, Sendable { let id: UUID; let version: Int64 }

    let id: UUID
    let createdAt, termsCode: String
    let days: Int
    let source: Source
    let defaultRevision: AppliedDefault?

    private enum CodingKeys: String, CodingKey { case id, createdAt, termsCode, days, source, defaultRevision }
    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        id = try fields.decode(UUID.self, forKey: .id)
        createdAt = try fields.decode(String.self, forKey: .createdAt)
        termsCode = try fields.decode(String.self, forKey: .termsCode)
        days = try fields.decode(Int.self, forKey: .days)
        source = try fields.decode(Source.self, forKey: .source)
        defaultRevision = try fields.decode(AppliedDefault?.self, forKey: .defaultRevision)
    }

    var date: Date? { creditHistoryDate(createdAt) }
    var valid: Bool {
        guard (0...3650).contains(days), date != nil else { return false }
        guard let revision = defaultRevision else { return true }
        return source == .direct && revision.version > 0 && termsCode == (days == 0 ? "DUE_ON_RECEIPT" : "NET\(days)")
    }

    var termsOrigin: String {
        if let revision = defaultRevision { return "Customer default · revision \(revision.version)" }
        switch source {
        case .direct: return "Recorded on direct order"
        case .proforma: return "From proforma"
        case .imported: return "From imported order"
        }
    }
}

struct CustomerPaymentTermsHistoryPage: Decodable, Sendable {
    enum Items: Sendable { case changes([PaymentTermsChangeRecord]), orders([PaymentTermsOrderRecord]) }

    let customer: String
    let items: Items
    let nextCursor: UUID?

    private enum CodingKeys: String, CodingKey { case customer, section, changes, orders, nextCursor }
    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        customer = try fields.decode(String.self, forKey: .customer)
        nextCursor = try fields.decode(UUID?.self, forKey: .nextCursor)
        let section = try fields.decode(PaymentTermsHistorySection.self, forKey: .section)
        switch section {
        case .changes where !fields.contains(.orders):
            items = .changes(try fields.decode([PaymentTermsChangeRecord].self, forKey: .changes))
        case .orders where !fields.contains(.changes):
            items = .orders(try fields.decode([PaymentTermsOrderRecord].self, forKey: .orders))
        default:
            throw DecodingError.dataCorruptedError(forKey: .section, in: fields, debugDescription: "Unexpected payment terms section")
        }
    }

    func valid(for ref: String, section: PaymentTermsHistorySection, before: UUID?) -> Bool {
        let ids: [UUID]
        switch (section, items) {
        case (.changes, .changes(let rows)):
            guard rows.count <= 20, rows.allSatisfy(\.valid),
                  zip(rows,rows.dropFirst()).allSatisfy({ $0.0.version > $0.1.version }) else { return false }
            ids = rows.map(\.id)
        case (.orders, .orders(let rows)):
            guard rows.count <= 20, rows.allSatisfy(\.valid), zip(rows,rows.dropFirst()).allSatisfy({ a,b in
                a.createdAt == b.createdAt ? a.id.uuidString > b.id.uuidString : a.createdAt > b.createdAt
            }) else { return false }
            ids = rows.map(\.id)
        default: return false
        }
        return customer == ref && Set(ids).count == ids.count && !ids.contains(where: { $0 == before })
            && (nextCursor == nil || (ids.count == 20 && nextCursor == ids.last))
    }
}

extension AdminCustomerDirectoryClient {
    static let termsHistoryPath = orderTermsPath + "/history"

    func paymentTermsHistory(for customer: String, section: PaymentTermsHistorySection, before: UUID?,
                             origin: APICommandContext) async throws -> CustomerPaymentTermsHistoryPage {
        try matchContext(origin)
        guard Self.validRef(customer) else { throw APICommandError.invalidRequest }
        var params = [URLQueryItem(name: "customer", value: customer), .init(name: "section", value: section.rawValue)]
        if let before { params.append(.init(name:"before",value:before.uuidString.lowercased())) }
        var endpoint = APIEndpoint(path: Self.termsHistoryPath, method: .get, queryItems: params, requiresOrganization: true)
        endpoint.readContext = origin
        let page: CustomerPaymentTermsHistoryPage = try await apiClient.send(endpoint)
        try matchContext(origin)
        guard page.valid(for: customer,section: section,before: before) else {
            throw AppError.decoding("The payment terms history is inconsistent.")
        }
        return page
    }
}
