import Foundation

struct CatalogImportOptions: Codable, Sendable {
    struct Choice: Codable, Identifiable, Equatable, Sendable {
        let id: String
        let name: String
    }
    let schemaVersion: Int
    let organizationId: String
    let actorMembershipId: String
    let currency: String
    let canRegister: Bool
    let branches: [Choice]
    let taxProfiles: [Choice]

    func validate(organization: String, membership: String, expectedCurrency: String) throws {
        guard schemaVersion == 1, !organization.isEmpty, organizationId == organization,
              actorMembershipId == membership, AdminCatalogControlWire.id(membership),
              currency == expectedCurrency, AdminCatalogQuantityWire.matches(currency, "^[A-Z]{3}$"),
              canRegister || (branches.isEmpty && taxProfiles.isEmpty) else { throw AdminCatalogControlError.invalidResponse }
        for choices in [branches, taxProfiles] {
            guard choices.count <= 100, Set(choices.map(\.id)).count == choices.count,
                  choices.allSatisfy({ CatalogImportResult.validID($0.id) && !$0.name.isEmpty && $0.name.count <= 256 &&
                      !$0.name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) }) else {
                throw AdminCatalogControlError.invalidResponse
            }
        }
    }
}

struct CatalogImportResult: Codable, Sendable {
    struct Row: Codable, Identifiable, Sendable {
        let line: Int
        let itemId: String?
        let issues: [String]
        var id: Int { line }
    }
    enum State: String, Codable, Sendable {
        case ready = "READY", blocked = "BLOCKED", registered = "REGISTERED"
    }
    let schemaVersion: Int
    let state: State
    let organizationId: String
    let actorMembershipId: String
    let sourceSHA256: String
    let batchId: String
    let branchId: String
    let taxProfileId: String
    let currency: String
    let rows: [Row]
    let reviewToken: String?
    let reviewedAt: String?
    let initialStatus: String?
    let initialVisibility: String?
    let revisionId: String?
    let auditId: String?
    let canReverse: Bool?
    let reversal: CatalogProductReversal?

    static func validID(_ value: String) -> Bool {
        AdminCatalogControlWire.id(value) && !value.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
    }

    func validate(organization: String, membership: String, review: CatalogProductReview,
                  branch: String?, profile: String?, request: CatalogImportRequest) throws {
        guard schemaVersion == 1, organizationId == organization, !organization.isEmpty,
              Self.validID(actorMembershipId), actorMembershipId == membership || request == .receipt,
              AdminCatalogPriceWire.hash(sourceSHA256), sourceSHA256 == review.digest,
              batchId.utf8.count == 36, AdminCatalogPriceWire.uuid(batchId),
              Self.validID(branchId), Self.validID(taxProfileId),
              branch == nil || branchId == branch, profile == nil || taxProfileId == profile,
              currency == review.baseCurrency, !rows.isEmpty, rows.count <= CatalogProductCSV.maxRows,
              rows.map(\.line) == review.rows.map(\.id), request != .options else { throw AdminCatalogControlError.invalidResponse }
        if state == .registered {
            let ids = rows.compactMap(\.itemId)
            guard initialStatus == "DRAFT", initialVisibility == "PRIVATE", reviewToken == nil, reviewedAt == nil,
                  let revisionId, let auditId, [revisionId, auditId].allSatisfy({ $0.utf8.count == 36 && AdminCatalogPriceWire.uuid($0) }),
                  Set([revisionId, auditId, batchId]).count == 3, Set(ids).count == rows.count,
                  ids.allSatisfy({ Self.validID($0) && AdminCatalogQuantityWire.matches($0, "^item_[0-9a-f]{32}$") }),
                  rows.allSatisfy({ $0.issues.isEmpty }) else { throw AdminCatalogControlError.invalidResponse }
            if let reversal {
                guard canReverse == false, reversal.state == .reversed else { throw AdminCatalogControlError.invalidResponse }
                try reversal.validate(original: self, membership: membership, request: .receipt, expectedReason: nil)
            }
            return
        }
        guard request == .preview, canReverse == nil, reversal == nil, initialStatus == nil, initialVisibility == nil, revisionId == nil, auditId == nil,
              rows.allSatisfy({ $0.itemId == nil && $0.issues.count == Set($0.issues).count &&
                  $0.issues.allSatisfy { CatalogProductReview.Issue(rawValue: $0) != nil } }) else {
            throw AdminCatalogControlError.invalidResponse
        }
        switch state {
        case .ready:
            guard let reviewToken, reviewToken.utf8.count == 64, AdminCatalogPriceWire.hash(reviewToken),
                  let reviewedAt, let instant = Int64(reviewedAt), instant > 0, String(instant) == reviewedAt,
                  review.flagged.isEmpty, rows.allSatisfy({ $0.issues.isEmpty }) else { throw AdminCatalogControlError.invalidResponse }
        case .blocked:
            guard reviewToken == nil, reviewedAt == nil, rows.contains(where: { !$0.issues.isEmpty }) else {
                throw AdminCatalogControlError.invalidResponse
            }
        case .registered: throw AdminCatalogControlError.invalidResponse
        }
    }

    var alertReport: Data {
        var text = "archivo_sha256,linea,codigo\r\n"
        for row in rows {
            for code in row.issues where CatalogProductReview.Issue(rawValue: code) != nil {
                text += "sha256_\(sourceSHA256),\(row.line),\(code)\r\n"
            }
        }
        return Data(text.utf8)
    }
}

enum CatalogImportRequest: String, Sendable {
    case options, preview, register, receipt, reverse
    case reversalPreview = "reversal-preview"
}

@MainActor protocol AdminProductImportRepository {
    func context(organizationId: String) throws -> String
    func importRequest(organization: String, action: CatalogImportRequest, body: [String: String]?, key: String?) async throws -> Data
}
