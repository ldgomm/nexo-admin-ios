import Foundation

enum CustomerStatusRestriction: String, Decodable, Sendable {
    case finalConsumer = "FINAL_CONSUMER", partyUnavailable = "PARTY_UNAVAILABLE", mergeLink = "MERGE_LINK"
    case blocked = "BLOCKED", otherInactivation = "OTHER_INACTIVATION", unavailable = "STATUS_UNAVAILABLE"

    var message: String {
        switch self {
        case .finalConsumer: return "The final consumer profile is protected."
        case .partyUnavailable: return "The underlying party is inactive or outside its validity dates."
        case .mergeLink: return "This customer belongs to a merge. Review its customer links."
        case .blocked: return "A separate control has blocked this customer."
        case .otherInactivation: return "Only a suspension recorded here can be restored here."
        case .unavailable: return "This status is managed separately."
        }
    }
}

enum CustomerStatusReason: String, Codable, CaseIterable, Sendable {
    case customerRequest = "CUSTOMER_REQUEST", accountReview = "ACCOUNT_REVIEW"
    var title: String { self == .customerRequest ? "Customer request" : "Account review" }
}

struct AdminCustomerStatusReview: Decodable, Sendable {
    let customer: String, status: AdminCustomerStatus, version: Int64
    let restriction: CustomerStatusRestriction?, target: AdminCustomerStatus?, reviewToken: String?

    func valid(for ref: String) -> Bool {
        guard customer == ref, version >= 0, version < Int64.max else { return false }
        if restriction != nil { return target == nil && reviewToken == nil }
        guard let reviewToken, AdminCustomerDirectoryClient.validMatchToken(reviewToken) else { return false }
        return (status == .active && target == .inactive) || (status == .inactive && target == .active)
    }
}

struct AdminCustomerStatusCommand: Encodable, Sendable {
    let customer: String, target: AdminCustomerStatus, reason: CustomerStatusReason, reviewToken: String
    let confirmation = "CHANGE_CUSTOMER_STATUS"
}

struct AdminCustomerStatusReceipt: Decodable, Sendable {
    let customer: String, previousStatus: AdminCustomerStatus, status: AdminCustomerStatus, version: Int64
    let receiptId: UUID, reason: CustomerStatusReason, reviewToken: String
}

extension AdminCustomerDirectoryClient {
    static let statusPath = path + "/status"

    func statusReview(for customer: String, origin: APICommandContext) async throws -> AdminCustomerStatusReview {
        try matchContext(origin)
        guard Self.validRef(customer) else { throw AppError.validation("Choose a customer from the directory.") }
        var endpoint = APIEndpoint(path:Self.statusPath,method:.get,queryItems:[.init(name:"customer",value:customer)],requiresOrganization:true)
        endpoint.readContext = origin
        let review: AdminCustomerStatusReview = try await apiClient.send(endpoint)
        try matchContext(origin)
        guard review.valid(for:customer) else { throw AppError.decoding("The customer status review is inconsistent.") }
        return review
    }

    func changeStatus(_ review: AdminCustomerStatusReview, reason: CustomerStatusReason, key: UUID,
                      origin: APICommandContext) async throws -> AdminCustomerStatusReceipt {
        try matchContext(origin)
        guard Self.validRef(review.customer), review.valid(for:review.customer), let target = review.target,
              let token = review.reviewToken else { throw AppError.validation("Refresh the customer status before confirming.") }
        let command = AdminCustomerStatusCommand(customer:review.customer,target:target,reason:reason,reviewToken:token)
        var endpoint = APIEndpoint(path:Self.statusPath,method:.post,requiresOrganization:true,idempotencyKey:key.uuidString.lowercased())
        endpoint.customerMatchContext = origin
        let receipt: AdminCustomerStatusReceipt = try await apiClient.send(endpoint,body:command)
        try matchContext(origin)
        guard receipt.customer == review.customer, receipt.previousStatus == review.status, receipt.status == target,
              receipt.version == review.version + 1, receipt.reason == reason, receipt.reviewToken == token
        else { throw AppError.decoding("The receipt does not match the reviewed customer status.") }
        return receipt
    }
}
