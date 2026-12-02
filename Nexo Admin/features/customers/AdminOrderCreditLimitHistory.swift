import Foundation

struct CustomerOrderLimitRevision: Decodable, Identifiable, Sendable {
    let id: UUID
    let version: Int64
    let limit: String?
    let reason: CustomerStatusReason
    let recordedAt: String

    private enum CodingKeys: String, CodingKey { case id, version, limit, reason, recordedAt }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        id = try fields.decode(UUID.self, forKey: .id)
        version = try fields.decode(Int64.self, forKey: .version)
        // An explicit null is a withdrawal. A missing field is an incomplete record.
        limit = try fields.decode(String?.self, forKey: .limit)
        reason = try fields.decode(CustomerStatusReason.self, forKey: .reason)
        recordedAt = try fields.decode(String.self, forKey: .recordedAt)
    }

    var date: Date? { creditHistoryDate(recordedAt) }
    var valid: Bool {
        version > 0 && date != nil && (limit.map { CustomerOrderLimitReview.canonicalAmount($0) == $0 } ?? true)
    }
}

struct CustomerOrderLimitHistory: Decodable, Sendable {
    let customer, currency: String
    let revisions: [CustomerOrderLimitRevision]
    let nextCursor: UUID?

    private enum CodingKeys: String, CodingKey { case customer, currency, revisions, nextCursor }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        customer = try fields.decode(String.self, forKey: .customer)
        currency = try fields.decode(String.self, forKey: .currency)
        revisions = try fields.decode([CustomerOrderLimitRevision].self, forKey: .revisions)
        nextCursor = try fields.decode(UUID?.self, forKey: .nextCursor)
    }

    func valid(for ref: String, currency code: String, before: UUID?) -> Bool {
        let ids = revisions.map(\.id)
        return customer == ref && currency == code && CustomerCreditReview.currencyCode(currency)
            && revisions.count <= 20 && Set(ids).count == ids.count && !ids.contains { $0 == before }
            && revisions.allSatisfy(\.valid)
            && zip(revisions, revisions.dropFirst()).allSatisfy { $0.0.version > $0.1.version }
            && (nextCursor == nil || (ids.count == 20 && nextCursor == ids.last))
    }
}

extension AdminCustomerDirectoryClient {
    static let limitHistoryPath = orderLimitPath + "/history"

    func orderLimitHistory(for customer: String, currency: String, before: UUID?, origin: APICommandContext) async throws -> CustomerOrderLimitHistory {
        try matchContext(origin)
        guard Self.validRef(customer), CustomerCreditReview.currencyCode(currency) else {
            throw AppError.validation("Choose a customer and an order currency.")
        }
        var query: [URLQueryItem] = [.init(name: "customer", value: customer), .init(name: "currency", value: currency)]
        if let before { query.append(.init(name: "before", value: before.uuidString.lowercased())) }
        var endpoint = APIEndpoint(path: Self.limitHistoryPath, method: .get, queryItems: query, requiresOrganization: true)
        endpoint.readContext = origin
        let page: CustomerOrderLimitHistory = try await apiClient.send(endpoint)
        try matchContext(origin)
        guard page.valid(for: customer, currency: currency, before: before) else {
            throw AppError.decoding("The credit limit change history is inconsistent.")
        }
        return page
    }
}
