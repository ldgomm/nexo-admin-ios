import Foundation

struct CustomerOrderLimitReview: Decodable, Sendable {
    let customer, currency: String
    let version: Int64
    let limit: String?
    let editable: Bool
    let reviewToken: String?

    private enum CodingKeys: String, CodingKey { case customer, currency, version, limit, editable, reviewToken }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        customer = try c.decode(String.self, forKey: .customer)
        currency = try c.decode(String.self, forKey: .currency)
        version = try c.decode(Int64.self, forKey: .version)
        limit = try c.decode(String?.self, forKey: .limit)
        editable = try c.decode(Bool.self, forKey: .editable)
        reviewToken = try c.decode(String?.self, forKey: .reviewToken)
    }

    static func canonicalAmount(_ entry: String) -> String? {
        let text = entry.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
        guard let value = CustomerCreditAmount(text)?.description,
              value.prefix(while: { $0 != "." }).count <= 26 else { return nil }
        return value
    }

    func valid(for ref: String, currency code: String) -> Bool {
        customer == ref && currency == code && CustomerCreditReview.currencyCode(code) && (0..<Int64.max).contains(version)
            && (version > 0 || limit == nil) && (limit.map { Self.canonicalAmount($0) == $0 } ?? true)
            && (editable ? (reviewToken.map(AdminCustomerDirectoryClient.validMatchToken) == true) : reviewToken == nil)
    }
}

struct CustomerOrderLimitCommand: Encodable, Sendable {
    let customer, currency, reviewToken: String
    let expectedVersion: Int64
    let limit: String?
    let reason: CustomerStatusReason
    let confirmation = "CHANGE_ORDER_CREDIT_LIMIT"

    enum CodingKeys: String, CodingKey { case customer, currency, reviewToken, expectedVersion, limit, reason, confirmation }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(customer, forKey: .customer); try c.encode(currency, forKey: .currency)
        try c.encode(reviewToken, forKey: .reviewToken); try c.encode(expectedVersion, forKey: .expectedVersion)
        try c.encode(limit, forKey: .limit); try c.encode(reason, forKey: .reason); try c.encode(confirmation, forKey: .confirmation)
    }
}

struct CustomerOrderLimitReceipt: Decodable, Sendable {
    let customer, currency, reviewToken: String
    let version: Int64
    let limit: String?
    let requestId: UUID
    let reason: CustomerStatusReason
    enum CodingKeys: String, CodingKey { case customer, currency, reviewToken, version, limit, requestId, reason }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        customer = try c.decode(String.self, forKey: .customer); currency = try c.decode(String.self, forKey: .currency)
        reviewToken = try c.decode(String.self, forKey: .reviewToken); version = try c.decode(Int64.self, forKey: .version)
        limit = try c.decode(String?.self, forKey: .limit); requestId = try c.decode(UUID.self, forKey: .requestId)
        reason = try c.decode(CustomerStatusReason.self, forKey: .reason)
    }
}

extension AdminCustomerDirectoryClient {
    static let orderLimitPath = path + "/order-credit-limit"

    func orderCreditLimit(for customer: String, currency: String, origin: APICommandContext) async throws -> CustomerOrderLimitReview {
        try matchContext(origin)
        guard Self.validRef(customer), CustomerCreditReview.currencyCode(currency) else { throw APICommandError.invalidRequest }
        var endpoint = APIEndpoint(path: Self.orderLimitPath, method: .get,
            queryItems: [.init(name:"customer",value:customer), .init(name:"currency",value:currency)], requiresOrganization:true)
        endpoint.readContext = origin
        let row: CustomerOrderLimitReview = try await apiClient.send(endpoint)
        try matchContext(origin)
        guard row.valid(for:customer,currency:currency) else { throw AppError.decoding("The credit limit review is inconsistent.") }
        return row
    }

    func saveOrderLimit(_ review: CustomerOrderLimitReview, limit: String?, reason: CustomerStatusReason, key: UUID,
                        origin: APICommandContext) async throws -> CustomerOrderLimitReceipt {
        try matchContext(origin)
        guard Self.validRef(review.customer), review.valid(for:review.customer,currency:review.currency), review.editable,
              let token = review.reviewToken, review.limit != limit,
              limit.map({ CustomerOrderLimitReview.canonicalAmount($0) == $0 }) ?? true else { throw APICommandError.invalidRequest }
        let command = CustomerOrderLimitCommand(customer:review.customer,currency:review.currency,reviewToken:token,
                                                expectedVersion:review.version,limit:limit,reason:reason)
        var endpoint = APIEndpoint(path:Self.orderLimitPath,method:.post,requiresOrganization:true,idempotencyKey:key.uuidString.lowercased())
        endpoint.customerMatchContext = origin
        let row: CustomerOrderLimitReceipt = try await apiClient.send(endpoint,body:command)
        try matchContext(origin)
        guard row.customer == review.customer, row.currency == review.currency, row.version == review.version + 1,
              row.limit == limit, row.requestId == key, row.reason == reason, row.reviewToken == token
        else { throw AppError.decoding("The receipt does not match the credit limit change.") }
        return row
    }
}
