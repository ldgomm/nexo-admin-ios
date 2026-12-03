import Foundation

struct CustomerOrderTermsReview: Decodable, Sendable {
    let customer: String
    let version: Int64
    let days: Int?
    let editable: Bool
    let reviewToken: String?

    private enum CodingKeys: String, CodingKey { case customer, version, days, editable, reviewToken }
    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        customer = try fields.decode(String.self, forKey: .customer)
        version = try fields.decode(Int64.self, forKey: .version)
        days = try fields.decode(Int?.self, forKey: .days)
        editable = try fields.decode(Bool.self, forKey: .editable)
        reviewToken = try fields.decode(String?.self, forKey: .reviewToken)
    }

    func valid(for ref: String) -> Bool {
        customer == ref && (0..<Int64.max).contains(version) && (version > 0 || days == nil)
            && (days.map { (0...3650).contains($0) } ?? true)
            && (editable ? reviewToken.map(AdminCustomerDirectoryClient.validMatchToken) == true : reviewToken == nil)
    }

    static func display(_ value: Int?) -> String {
        guard let value else { return "No default" }
        switch value {
        case 0: return "Due on receipt"
        case 1: return "1 day"
        default: return "\(value) days"
        }
    }
}

struct CustomerOrderTermsReceipt: Decodable, Sendable {
    let customer, reviewToken: String
    let version: Int64
    let days: Int?
    let reason: CustomerStatusReason
    let requestId: UUID

    private enum CodingKeys: String, CodingKey { case customer, reviewToken, version, days, reason, requestId }
    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        customer = try fields.decode(String.self, forKey: .customer)
        reviewToken = try fields.decode(String.self, forKey: .reviewToken)
        version = try fields.decode(Int64.self, forKey: .version)
        days = try fields.decode(Int?.self, forKey: .days)
        reason = try fields.decode(CustomerStatusReason.self, forKey: .reason)
        requestId = try fields.decode(UUID.self, forKey: .requestId)
    }
}

private struct CustomerOrderTermsCommand: Encodable, Sendable {
    let customer, reviewToken: String
    let expectedVersion: Int64
    let days: Int?
    let reason: CustomerStatusReason
    enum CodingKeys: String, CodingKey { case customer, reviewToken, expectedVersion, days, reason, confirmation }
    func encode(to encoder: Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encode(customer, forKey: .customer)
        try fields.encode(expectedVersion, forKey: .expectedVersion)
        try fields.encode(days, forKey: .days)
        try fields.encode(reason, forKey: .reason)
        try fields.encode(reviewToken, forKey: .reviewToken)
        try fields.encode("CHANGE_ORDER_PAYMENT_TERMS", forKey: .confirmation)
    }
}

extension AdminCustomerDirectoryClient {
    static let orderTermsPath = path + "/order-payment-terms"

    func orderPaymentTerms(for customer: String, origin: APICommandContext) async throws -> CustomerOrderTermsReview {
        try matchContext(origin)
        guard Self.validRef(customer) else { throw APICommandError.invalidRequest }
        var endpoint = APIEndpoint(path: Self.orderTermsPath, method: .get,
                                   queryItems: [.init(name: "customer", value: customer)], requiresOrganization: true)
        endpoint.readContext = origin
        let row: CustomerOrderTermsReview = try await apiClient.send(endpoint)
        try matchContext(origin)
        guard row.valid(for: customer) else { throw AppError.decoding("The order payment terms are inconsistent.") }
        return row
    }

    func saveOrderPaymentTerms(_ review: CustomerOrderTermsReview, days: Int?, reason: CustomerStatusReason,
                               key: UUID, origin: APICommandContext) async throws -> CustomerOrderTermsReceipt {
        try matchContext(origin)
        guard Self.validRef(review.customer), review.valid(for: review.customer), review.editable,
              let token = review.reviewToken, days != review.days, days.map({ (0...3650).contains($0) }) ?? true
        else { throw APICommandError.invalidRequest }
        let command = CustomerOrderTermsCommand(customer: review.customer, reviewToken: token,
                                                expectedVersion: review.version, days: days, reason: reason)
        var endpoint = APIEndpoint(path: Self.orderTermsPath, method: .post, requiresOrganization: true,
                                   idempotencyKey: key.uuidString.lowercased())
        endpoint.customerMatchContext = origin
        let receipt: CustomerOrderTermsReceipt = try await apiClient.send(endpoint, body: command)
        try matchContext(origin)
        guard receipt.customer == review.customer, receipt.version == review.version + 1, receipt.days == days,
              receipt.reason == reason, receipt.requestId == key, receipt.reviewToken == token
        else { throw AppError.decoding("The receipt does not match the payment terms change.") }
        return receipt
    }
}
