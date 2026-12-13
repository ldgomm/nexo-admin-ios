import Foundation

enum CatalogModerationChoice: String, Codable, Sendable {
    case approve = "APPROVE"
    case reject = "REJECT"

    var label: String { self == .approve ? "Aprobar sin publicar" : "Devolver al negocio" }
    var visibility: String { self == .approve ? "PUBLIC_PENDING_REVIEW" : "PRIVATE" }
}

enum CatalogModerationStage: String, Codable, Sendable {
    case none = "NONE"
    case unverified = "UNVERIFIED"
    case pending = "PENDING"
    case changed = "CHANGED"
    case approved = "APPROVED"
    case rejected = "REJECTED"
    case obsolete = "OBSOLETE"

    var title: String {
        switch self {
        case .none: return "Sin solicitud pendiente"
        case .unverified: return "Falta verificar el origen de la solicitud"
        case .pending: return "En revisión"
        case .changed: return "El producto cambió después del envío"
        case .approved: return "Aprobado, pendiente de publicación"
        case .rejected: return "Devuelto al negocio"
        case .obsolete: return "El producto cambió después de la aprobación"
        }
    }
}

struct CatalogModerationState: Codable, Equatable, Sendable {
    let schemaVersion: Int
    let organizationId, itemId: String
    let version: Int
    let visibility, permission: String
    let stage: CatalogModerationStage
    let submissionId, requestReason, feedback: String?
    let canModerate, canApprove, canPublish: Bool

    func validate(org: String, item: AdminCatalogControlItem) throws {
        let pending = item.visibility == "PUBLIC_PENDING_REVIEW"
        let hasSource = stage != .none && stage != .unverified
        let hasDecision = [.approved, .obsolete, .rejected].contains(stage)
        guard schemaVersion == 1, permission == "catalog.discovery.moderate", !canPublish,
              organizationId == org, itemId == item.id, version == item.version, version > 0,
              visibility == item.visibility, AdminCatalogControlWire.id(itemId),
              pending == (stage != .none && stage != .rejected),
              stage != .rejected || visibility == "PRIVATE",
              (submissionId != nil) == hasSource, submissionId.map(AdminCatalogPriceWire.uuid) ?? true,
              (feedback != nil) == hasDecision, feedback.map(CatalogModerationProposal.validReason) ?? true,
              (requestReason != nil) == canModerate, requestReason.map(AdminCatalogPriceWire.reason) ?? true,
              !canModerate || [.pending, .changed].contains(stage),
              canApprove == (canModerate && stage == .pending),
              !canApprove || (item.effectiveNow && item.status == "ACTIVE" && item.type == "PRODUCT")
        else { throw AdminCatalogSubmissionError.invalidResponse }
    }
}

struct CatalogModerationProposal: Codable, Equatable, Sendable {
    let expectedVersion: Int
    let submissionId: String
    let decision: CatalogModerationChoice
    let reason: String

    static func validReason(_ reason: String) -> Bool {
        AdminCatalogPriceWire.reason(reason) && reason.unicodeScalars.count <= 1024
    }

    func validate(state: CatalogModerationState) throws {
        guard state.canModerate, !state.canPublish, state.submissionId == submissionId,
              AdminCatalogPriceWire.uuid(submissionId), expectedVersion == state.version,
              expectedVersion > 0, expectedVersion < Int.max, Self.validReason(reason),
              decision == .reject || state.canApprove
        else { throw AdminCatalogSubmissionError.invalidProposal }
    }
}

struct CatalogModerationCandidate: Codable, Equatable, Sendable {
    let itemId, name: String
    let expectedVersion, nextVersion: Int
    let submissionId: String
    let decision: CatalogModerationChoice
    let reason, amount, currency, status, previousVisibility, visibility: String
    let visible, searchable: Bool
    let sourceHash, scopeHash: String
}

struct CatalogModerationPreview: Codable, Equatable, Sendable {
    let schemaVersion: Int
    let organizationId, previewId, previewHash, expiresAt: String
    let candidate: CatalogModerationCandidate
    let decided: Bool

    func validate(org: String, item: AdminCatalogControlItem, state: CatalogModerationState,
                  proposal: CatalogModerationProposal, now: Date = Date()) throws {
        try state.validate(org: org, item: item)
        try proposal.validate(state: state)
        let c = candidate
        guard !decided, schemaVersion == 1, organizationId == org, AdminCatalogPriceWire.uuid(previewId),
              AdminCatalogPriceWire.hash(previewHash), let expiry = AdminCatalogControlWire.timestamp(expiresAt),
              expiry > now, expiry.timeIntervalSince(now) <= 330,
              c.submissionId == proposal.submissionId, c.itemId == item.id, c.name == item.name,
              c.expectedVersion == item.version, c.nextVersion == item.version + (proposal.decision == .reject ? 1 : 0),
              c.reason == proposal.reason, c.decision == proposal.decision,
              c.amount == AdminCatalogPriceWire.amount(item.priceAmount), c.currency == item.currency,
              c.status == item.status, c.previousVisibility == "PUBLIC_PENDING_REVIEW",
              c.visibility == proposal.decision.visibility, !c.visible, !c.searchable,
              AdminCatalogPriceWire.hash(c.sourceHash), AdminCatalogPriceWire.hash(c.scopeHash)
        else { throw AdminCatalogSubmissionError.invalidResponse }
    }
}

struct CatalogModerationReceipt: Codable, Equatable, Sendable {
    let schemaVersion: Int
    let organizationId, itemId, previewId, previewHash, requestKey, commandId, auditId, decisionId: String
    let version: Int
    let candidate: CatalogModerationCandidate
    let effectiveAt: String
    let decided, published: Bool

    func validate(org: String, preview: CatalogModerationPreview, key: String) throws {
        guard schemaVersion == 1, decided, !published, !candidate.visible, !candidate.searchable,
              organizationId == org, organizationId == preview.organizationId,
              previewId == preview.previewId, previewHash == preview.previewHash, requestKey == key,
              candidate == preview.candidate, itemId == candidate.itemId, version == candidate.nextVersion,
              [commandId, auditId, decisionId, key].allSatisfy(AdminCatalogPriceWire.uuid),
              AdminCatalogControlWire.timestamp(effectiveAt) != nil
        else { throw AdminCatalogSubmissionError.invalidResponse }
    }
}

@MainActor protocol AdminCatalogModerationRepository {
    func submissionContext(organizationId: String) throws -> String
    func moderation(org: String, item: AdminCatalogControlItem) async throws -> CatalogModerationState
    func previewDecision(org: String, item: AdminCatalogControlItem, state: CatalogModerationState,
                         proposal: CatalogModerationProposal) async throws -> CatalogModerationPreview
    func confirmDecision(org: String, preview: CatalogModerationPreview, key: String) async throws -> CatalogModerationReceipt
}
