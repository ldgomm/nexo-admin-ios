import Foundation

/// Fixed-scale decimal used only for comparing a proposed limit to an observed ledger amount.
struct CustomerCreditAmount: Equatable, Comparable, Sendable, CustomStringConvertible {
    private let digits: [UInt8]

    private init(scaled: [UInt8]) {
        let significant = scaled.drop(while: { $0 == 0 })
        digits = significant.isEmpty ? [0] : Array(significant)
    }

    init?(_ text: String) {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count), (1...52).contains(parts[0].utf8.count),
            parts.count == 1 || (1...6).contains(parts[1].utf8.count),
            parts.allSatisfy({ $0.utf8.allSatisfy { (48...57).contains($0) } })
        else { return nil }
        let fraction = parts.count == 2 ? Array(parts[1].utf8) : []
        let scaled =
            (Array(parts[0].utf8) + fraction).map { $0 - 48 } + [UInt8](repeating: 0, count: 6 - fraction.count)
        self.init(scaled: scaled)
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        if lhs.digits.count != rhs.digits.count { return lhs.digits.count < rhs.digits.count }
        return lhs.digits.lexicographicallyPrecedes(rhs.digits)
    }

    func distance(to other: Self) -> Self {
        let (larger, smaller) = self < other ? (other, self) : (self, other)
        var result = larger.digits
        var borrow = 0
        let offset = larger.digits.count - smaller.digits.count
        for i in result.indices.reversed() {
            let operand = i < offset ? 0 : Int(smaller.digits[i - offset])
            let difference = Int(result[i]) - operand - borrow
            borrow = difference < 0 ? 1 : 0
            result[i] = UInt8(difference + 10 * borrow)
        }
        return Self(scaled: result)
    }

    var description: String {
        let padded = [UInt8](repeating: 48, count: max(0, 7 - digits.count)) + digits.map { $0 + 48 }
        let whole = String(decoding: padded.dropLast(6), as: UTF8.self)
        var fraction = Array(padded.suffix(6))
        while fraction.last == 48 { fraction.removeLast() }
        return fraction.isEmpty ? whole : whole + "." + String(decoding: fraction, as: UTF8.self)
    }
}

struct CustomerCreditPosition: Decodable, Equatable, Sendable {
    let currency: String
    let openCount, overdueCount: Int64
    let outstanding, overdue: String
    static func zero(_ currency: String) -> Self {
        .init(currency: currency, openCount: 0, overdueCount: 0, outstanding: "0", overdue: "0")
    }
    var valid: Bool {
        guard let total = CustomerCreditAmount(outstanding), let late = CustomerCreditAmount(overdue) else {
            return false
        }
        return CustomerCreditReview.currencyCode(currency) && total.description == outstanding
            && late.description == overdue && outstanding != "0" && late <= total && openCount > 0
            && (0...openCount).contains(overdueCount) && ((overdueCount == 0) == (overdue == "0"))
            && (overdueCount != openCount || outstanding == overdue)
    }
}

struct CustomerCreditReview: Decodable, Sendable {
    let customer, asOf, baseCurrency: String
    let positions: [CustomerCreditPosition]
    static func currencyCode(_ code: String) -> Bool {
        code.utf8.count == 3 && code.utf8.allSatisfy { (65...90).contains($0) }
    }
    var instant: Date? {
        let format = ISO8601DateFormatter()
        format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = format.date(from: asOf) { return date }
        format.formatOptions = [.withInternetDateTime]
        return format.date(from: asOf)
    }
    func valid(for ref: String) -> Bool {
        let codes = positions.map(\.currency)
        return customer == ref && instant != nil && Self.currencyCode(baseCurrency) && positions.allSatisfy(\.valid)
            && codes == codes.sorted() && Set(codes).count == codes.count
    }
    var currencies: [String] { [baseCurrency] + positions.map(\.currency).filter { $0 != baseCurrency } }
    func position(_ code: String) -> CustomerCreditPosition? {
        guard currencies.contains(code) else { return nil }
        return positions.first { $0.currency == code } ?? .zero(code)
    }
}

enum CustomerCreditComparison: Equatable {
    case available(String)
    case atLimit
    case excess(String)
    init?(limit: String, position: CustomerCreditPosition) {
        let value = limit.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
        guard let proposal = CustomerCreditAmount(value), let used = CustomerCreditAmount(position.outstanding)
        else { return nil }
        if proposal == used {
            self = .atLimit
        } else if proposal < used {
            self = .excess(proposal.distance(to: used).description)
        } else {
            self = .available(proposal.distance(to: used).description)
        }
    }
}

extension AdminCustomerDirectoryClient {
    static let creditPath = path + "/credit-exposure"
    func creditReview(for customer: String, origin: APICommandContext) async throws -> CustomerCreditReview {
        try matchContext(origin)
        guard Self.validRef(customer) else { throw AppError.validation("Choose a customer from the directory.") }
        var endpoint = APIEndpoint(
            path: Self.creditPath, method: .get, queryItems: [.init(name: "customer", value: customer)],
            requiresOrganization: true)
        endpoint.readContext = origin
        let review: CustomerCreditReview = try await apiClient.send(endpoint)
        try matchContext(origin)
        guard review.valid(for: customer) else {
            throw AppError.decoding("The customer credit review is inconsistent.")
        }
        return review
    }
}
