import Foundation

enum OrderCreditOutcome: String, Decodable, Sendable {
    case pass = "PASS"
    case hold = "HOLD"
    case override = "OVERRIDE"

    var title: String {
        switch self {
        case .pass: return "Passed"
        case .hold: return "On hold"
        case .override: return "Override"
        }
    }
}

func creditHistoryDate(_ value: String) -> Date? {
    guard value.utf8.count == 27,
          value.range(of: #"^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}\.[0-9]{6}Z$"#,
                      options: .regularExpression) != nil else { return nil }
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return formatter.date(from: value)
}

struct OrderDecisionLimitRevision: Decodable, Sendable {
    let id: UUID
    let version: Int64
    let withdrawn: Bool
}

struct CustomerOrderCreditDecision: Decodable, Identifiable, Sendable {
    let id, orderId: UUID
    let outcome: OrderCreditOutcome
    let decidedAt, orderCurrency, limit, exposure: String

    let limitRevision: OrderDecisionLimitRevision?
    var date: Date? { creditHistoryDate(decidedAt) }

    // The order decision stores NUMERIC(38,12). Preserve every stored digit on the wire.
    private static func validAmount(_ value: String) -> Bool {
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count), (1...26).contains(parts[0].utf8.count),
              parts[0].utf8.count == 1 || parts[0].first != "0",
              parts.allSatisfy({ $0.utf8.allSatisfy { (48...57).contains($0) } })
        else { return false }
        return parts.count == 1 || ((1...12).contains(parts[1].utf8.count) && parts[1].last != "0")
    }

    var valid: Bool {
        guard CustomerCreditReview.currencyCode(orderCurrency), Self.validAmount(limit), Self.validAmount(exposure),
              date != nil else { return false }
        guard let limitRevision else { return true }
        return limitRevision.version > 0 && (limitRevision.withdrawn || CustomerOrderLimitReview.canonicalAmount(limit) == limit)
    }

    func isNewer(than other: Self) -> Bool {
        if decidedAt != other.decidedAt { return decidedAt > other.decidedAt }
        return id.uuidString > other.id.uuidString
    }
}

struct CustomerOrderCreditPage: Decodable, Sendable {
    let customer: String
    let decisions: [CustomerOrderCreditDecision]
    let nextCursor: UUID?

    func valid(for ref: String, before: UUID?) -> Bool {
        let ids = decisions.map(\.id)
        return customer == ref && decisions.count <= 20 && Set(ids).count == ids.count && !ids.contains(where: { $0 == before })
            && decisions.allSatisfy(\.valid)
            && zip(decisions, decisions.dropFirst()).allSatisfy { $0.0.isNewer(than: $0.1) }
            && (nextCursor == nil || (ids.count == 20 && nextCursor == ids.last))
    }
}

extension AdminCustomerDirectoryClient {
    static let orderCreditPath = path + "/order-credit-decisions"

    func orderCreditHistory(for customer: String, before: UUID?, origin: APICommandContext) async throws -> CustomerOrderCreditPage {
        try matchContext(origin)
        guard Self.validRef(customer) else { throw AppError.validation("Choose a customer from the directory.") }
        var query = [URLQueryItem(name: "customer", value: customer)]
        if let before { query.append(.init(name: "before", value: before.uuidString.lowercased())) }
        var endpoint = APIEndpoint(path: Self.orderCreditPath, method: .get, queryItems: query, requiresOrganization: true)
        endpoint.readContext = origin
        let page: CustomerOrderCreditPage = try await apiClient.send(endpoint)
        try matchContext(origin)
        guard page.valid(for: customer, before: before) else {
            throw AppError.decoding("The order credit history is inconsistent.")
        }
        return page
    }
}
