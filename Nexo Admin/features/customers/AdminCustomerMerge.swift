import Foundation

struct AdminCustomerLineage: Decodable, Sendable {
    let customer: String
    let primary: String
    let decisionId: UUID?
    let aliases: [String]
    let nextCursor: String?

    private enum CodingKeys: String, CodingKey { case customer, primary, decisionId, aliases, nextCursor }
    init(customer: String, primary: String, decisionId: UUID?, aliases: [String], nextCursor: String?) {
        self.customer = customer; self.primary = primary; self.decisionId = decisionId
        self.aliases = aliases; self.nextCursor = nextCursor
    }
    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy:CodingKeys.self)
        customer = try box.decode(String.self,forKey:.customer)
        primary = try box.decode(String.self,forKey:.primary)
        decisionId = try box.decode(UUID?.self,forKey:.decisionId)
        aliases = try box.decode([String].self,forKey:.aliases)
        nextCursor = try box.decode(String?.self,forKey:.nextCursor)
    }
}

struct AdminCustomerMergeRequest: Encodable, Equatable, Sendable {
    let alias: String
    let primary: String
    let reviewToken: String
    let confirmation = "SAME_CUSTOMER_VERIFIED"
}

struct AdminCustomerMergeReceipt: Decodable, Sendable {
    let alias: String
    let primary: String
    let reviewToken: String
    let decisionId: UUID
    let decision: String
}

enum CustomerMergeConflict: String, Error {
    case incompatible = "CUSTOMER_MERGE_PROFILE_INCOMPATIBLE"
    case identifiers = "CUSTOMER_MERGE_IDENTIFIERS_DIFFER"
    case opposed = "CUSTOMER_MERGE_PRIOR_DECISION"
    case hasAliases = "CUSTOMER_MERGE_ALIAS_HAS_LINKS"
    case linked = "CUSTOMER_MERGE_ALREADY_LINKED"
    case changed = "CUSTOMER_MATCH_CHANGED"
    case reviewed = "CUSTOMER_MATCH_ALREADY_REVIEWED"
    case other = "CUSTOMER_MERGE_REVIEW_REQUIRED"

    var message: String {
        switch self {
        case .identifiers: return "The verified identifiers conflict. These profiles cannot be merged."
        case .incompatible: return "The profile types or statuses prevent this merge."
        case .opposed, .reviewed: return "An earlier decision prevents this merge. Refresh the customer records."
        case .hasAliases: return "The proposed alias already has linked profiles. Review its customer links."
        case .linked: return "A profile already belongs to a primary customer. Refresh its customer links."
        case .changed, .other: return "The review has changed. Reopen the customer records before deciding."
        }
    }
}

extension AdminCustomerDirectoryClient {
    static let mergePath = matchesPath + "/merge"
    static let lineagePath = path + "/merge-lineage"

    static func eligiblePrimaries(_ a: AdminCustomerSummary, _ b: AdminCustomerSummary) -> [AdminCustomerSummary] {
        guard a.id != b.id, a.customerType == b.customerType, a.customerType != "FINAL_CONSUMER",
              a.status != .blocked, b.status != .blocked else { return [] }
        return [a,b].filter { $0.status == .active }
    }

    func lineage(for customer: String, cursor: String?, limit: Int = 30, origin: APICommandContext) async throws -> AdminCustomerLineage {
        try matchContext(origin)
        guard Self.validRef(customer), (1...100).contains(limit) else { throw AppError.validation("Invalid customer or page size.") }
        var items = [URLQueryItem(name:"customer",value:customer), URLQueryItem(name:"limit",value:String(limit))]
        if let cursor { items.append(URLQueryItem(name:"cursor",value:cursor)) }
        var endpoint = APIEndpoint(path:Self.lineagePath,method:.get,queryItems:items,requiresOrganization:true)
        endpoint.readContext = origin
        let page: AdminCustomerLineage = try await apiClient.send(endpoint)
        try matchContext(origin)
        guard page.customer == customer, Self.validRef(page.primary), (page.primary == customer) == (page.decisionId == nil),
              page.aliases.count <= limit, page.aliases.allSatisfy({ Self.validRef($0) && $0 != page.primary }),
              zip(page.aliases,page.aliases.dropFirst()).allSatisfy({ $0.utf8.lexicographicallyPrecedes($1.utf8) }),
              page.nextCursor.map({ !$0.isEmpty && $0.utf8.count <= 780 && $0 != cursor && page.aliases.count == limit }) ?? true
        else { throw AppError.decoding("The customer links were inconsistent.") }
        return page
    }

    func merge(_ command: AdminCustomerMergeRequest, key: UUID, origin: APICommandContext) async throws -> AdminCustomerMergeReceipt {
        try matchContext(origin)
        guard Self.validRef(command.alias), Self.validRef(command.primary), command.alias != command.primary, Self.validMatchToken(command.reviewToken)
        else { throw AppError.validation("Select two customers from a current review.") }
        var endpoint = APIEndpoint(path:Self.mergePath,method:.post,requiresOrganization:true,idempotencyKey:key.uuidString.lowercased())
        endpoint.customerMatchContext = origin
        let receipt: AdminCustomerMergeReceipt = try await apiClient.send(endpoint,body:command)
        try matchContext(origin)
        guard receipt.decision == "MERGED", receipt.alias == command.alias, receipt.primary == command.primary, receipt.reviewToken == command.reviewToken
        else { throw AppError.decoding("The receipt does not match this merge.") }
        return receipt
    }
}
