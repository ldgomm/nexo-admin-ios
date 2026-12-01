import Foundation

enum AdminCustomerStatus: String, CaseIterable, Codable, Sendable {
    case active = "ACTIVE", inactive = "INACTIVE", blocked = "BLOCKED"
    var title: String { rawValue.capitalized }
}

struct AdminCustomerSummary: Decodable, Equatable, Sendable, Identifiable {
    let id: String
    let displayName: String
    let customerType: String
    let status: AdminCustomerStatus
}

struct AdminCustomerFilter: Equatable, Sendable {
    var query = ""
    var status: AdminCustomerStatus?
}

struct AdminCustomerPage: Decodable, Sendable {
    let customers: [AdminCustomerSummary]
    let nextCursor: String?

    enum CodingKeys: String, CodingKey { case customers, nextCursor }
    init(customers: [AdminCustomerSummary], nextCursor: String?) {
        self.customers = customers
        self.nextCursor = nextCursor
    }
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        customers = try values.decode([AdminCustomerSummary].self, forKey: .customers)
        nextCursor = try values.decode(String?.self, forKey: .nextCursor)
    }
}

struct AdminCustomerDirectoryClient: Sendable {
    static let path = "/api/v1/admin/customers"
    let apiClient: any APIClient

    static func allows(_ permissions: Set<String>) -> Bool {
        permissions.contains("business.customers.view") || permissions.contains("business.full_access")
    }

    func page(_ filter: AdminCustomerFilter, cursor: String?, limit: Int = 40,
              origin: APICommandContext) async throws -> AdminCustomerPage {
        try Task.checkCancellation()
        guard let provider = apiClient as? APIReadContextProviding,
              try provider.currentReadContext() == origin else { throw APICommandError.contextChanged }
        let q = filter.query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...100).contains(limit), q.unicodeScalars.count <= 120,
              !filter.query.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
        else { throw AppError.validation("Enter up to 120 characters on one line.") }
        var items = [URLQueryItem(name: "limit", value: String(limit))]
        if !q.isEmpty { items.append(URLQueryItem(name: "q", value: q)) }
        if let status = filter.status { items.append(URLQueryItem(name: "status", value: status.rawValue)) }
        if let cursor { items.append(URLQueryItem(name: "cursor", value: cursor)) }
        var endpoint = APIEndpoint(path: Self.path, method: .get, queryItems: items, requiresOrganization: true)
        endpoint.readContext = origin
        let result: AdminCustomerPage = try await apiClient.send(endpoint)
        try Task.checkCancellation()
        guard try provider.currentReadContext() == origin else { throw APICommandError.contextChanged }
        let ids = result.customers.map(\.id)
        guard ids.count <= limit,
              zip(ids, ids.dropFirst()).allSatisfy({ $0.0.utf8.lexicographicallyPrecedes($0.1.utf8) }),
              result.customers.allSatisfy({ !$0.id.isEmpty && !$0.displayName.isEmpty && !$0.customerType.isEmpty }),
              result.nextCursor.map({ !$0.isEmpty && $0.utf8.count <= 780 && $0 != cursor && ids.count == limit }) ?? true
        else { throw AppError.decoding("The customer directory returned an inconsistent page.") }
        return result
    }
}
