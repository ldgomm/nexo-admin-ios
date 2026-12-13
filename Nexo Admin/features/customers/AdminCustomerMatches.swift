import Foundation

enum CustomerMatchSignal: String, Decodable, Hashable, Sendable {
    case name = "SAME_NAME", email = "SHARED_EMAIL"
    var title: String { self == .name ? "Same display name" : "Shared current email address" }
}
enum CustomerMatchDecision: String, Decodable, Sendable {
    case pending = "PENDING", separate = "KEPT_SEPARATE", previous = "PREVIOUS_DECISION"
}
enum CustomerSeparateReason: String, CaseIterable, Codable, Sendable {
    case distinct = "CONFIRMED_DISTINCT", sharedContact = "SHARED_CONTACT_CONFIRMED"
    var title: String { self == .distinct ? "I confirmed these are distinct customers" : "I confirmed these customers share a contact address" }
}
enum CustomerMatchRequestError: Error { case rejected(Int) }

struct AdminCustomerMatch: Decodable, Sendable, Identifiable {
    let customer: AdminCustomerSummary
    let signals: [CustomerMatchSignal]
    let reviewToken: String
    let decision: CustomerMatchDecision
    var id: String { customer.id }
    var reasons: [CustomerSeparateReason] { signals.contains(.email) ? [.distinct,.sharedContact] : [.distinct] }
    func markedSeparate() -> Self { .init(customer:customer,signals:signals,reviewToken:reviewToken,decision:.separate) }
}
struct AdminCustomerMatchPage: Decodable, Sendable {
    let source: AdminCustomerSummary
    let candidates: [AdminCustomerMatch]
    let nextCursor: String?
    enum CodingKeys: String, CodingKey { case source, candidates, nextCursor }
    init(source: AdminCustomerSummary, candidates: [AdminCustomerMatch], nextCursor: String?) {
        self.source=source; self.candidates=candidates; self.nextCursor=nextCursor
    }
    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy:CodingKeys.self)
        source = try box.decode(AdminCustomerSummary.self,forKey:.source)
        candidates = try box.decode([AdminCustomerMatch].self,forKey:.candidates)
        nextCursor = try box.decode(String?.self,forKey:.nextCursor)
    }
}
struct AdminCustomerSeparateRequest: Encodable, Equatable, Sendable {
    let source: String, candidate: String, reviewToken: String
    let reason: CustomerSeparateReason
}
struct AdminCustomerSeparateReceipt: Decodable, Sendable {
    let decisionId: UUID
    let decision: CustomerMatchDecision
    let source: String, candidate: String, reviewToken: String
    let reason: CustomerSeparateReason
}

extension AdminCustomerDirectoryClient {
    static let matchesPath = path + "/matches"
    static let separatePath = matchesPath + "/keep-separate"
    static func isCustomerRoute(_ value: String) -> Bool { [path,matchesPath,separatePath,mergePath,lineagePath,importPreviewPath,importRegisterPath,reversalPreviewPath,reverseImportPath,statusPath,detailsPath,creditPath,orderCreditPath,orderLimitPath,limitHistoryPath,orderTermsPath,termsHistoryPath,salesOrdersPath,salesLinesPath,salesEvidencePath,salesShipmentsPath,shipmentProofPath].contains(value) || salesActionPaths.contains(value) }
    static func canRecordMatchDecision(_ permissions: Set<String>) -> Bool { permissions.contains("business.full_access") }

    func matchContext(_ wanted: APICommandContext) throws {
        try Task.checkCancellation()
        guard let provider = apiClient as? APIReadContextProviding, try provider.currentReadContext() == wanted
        else { throw APICommandError.contextChanged }
    }
    static func validMatchToken(_ value: String) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
    static func validRef(_ v: String) -> Bool {
        !v.isEmpty && v.unicodeScalars.count <= 128 && !v.unicodeScalars.contains { CharacterSet.whitespacesAndNewlines.contains($0) || $0.value == 0 }
    }

    func matches(for source: String, cursor: String?, limit: Int = 30, origin: APICommandContext) async throws -> AdminCustomerMatchPage {
        try matchContext(origin)
        guard Self.validRef(source), (1...100).contains(limit) else { throw AppError.validation("Invalid customer reference or page size.") }
        var items = [URLQueryItem(name:"customer",value:source),URLQueryItem(name:"limit",value:String(limit))]
        if let cursor { items.append(URLQueryItem(name:"cursor",value:cursor)) }
        var endpoint = APIEndpoint(path:Self.matchesPath,method:.get,queryItems:items,requiresOrganization:true)
        endpoint.readContext = origin
        let result: AdminCustomerMatchPage = try await apiClient.send(endpoint)
        try matchContext(origin)
        let ids = result.candidates.map(\.id)
        guard result.source.id == source, !result.source.displayName.isEmpty, ids.count <= limit,
              zip(ids,ids.dropFirst()).allSatisfy({ $0.0.utf8.lexicographicallyPrecedes($0.1.utf8) }),
              result.candidates.allSatisfy({ $0.id != source && Self.validRef($0.id) && !$0.customer.displayName.isEmpty &&
                  !$0.signals.isEmpty && Set($0.signals).count == $0.signals.count && Self.validMatchToken($0.reviewToken) }),
              result.nextCursor.map({ !$0.isEmpty && $0.utf8.count <= 780 && $0 != cursor && ids.count == limit }) ?? true
        else { throw AppError.decoding("The customer match page was inconsistent.") }
        return result
    }

    func keepSeparate(_ review: AdminCustomerSeparateRequest, key: UUID, origin: APICommandContext) async throws -> AdminCustomerSeparateReceipt {
        try matchContext(origin)
        guard Self.validRef(review.source), Self.validRef(review.candidate), review.source != review.candidate, Self.validMatchToken(review.reviewToken)
        else { throw AppError.validation("Refresh the match before recording a decision.") }
        var endpoint = APIEndpoint(path:Self.separatePath,method:.post,requiresOrganization:true,idempotencyKey:key.uuidString.lowercased())
        endpoint.customerMatchContext = origin
        let receipt: AdminCustomerSeparateReceipt = try await apiClient.send(endpoint,body:review)
        try matchContext(origin)
        guard receipt.source == review.source, receipt.candidate == review.candidate, receipt.decision == .separate,
              receipt.reviewToken == review.reviewToken, receipt.reason == review.reason
        else { throw AppError.decoding("The receipt belongs to a different review.") }
        return receipt
    }
}
