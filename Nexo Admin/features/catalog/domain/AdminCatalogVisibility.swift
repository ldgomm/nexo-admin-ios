import Foundation

enum CatalogVisibilityOperation: String, Codable, Sendable, Hashable {
    case publish = "PUBLISH"
    case withdraw = "WITHDRAW"
    case suspend = "SUSPEND"
    case release = "RELEASE"

    var label: String {
        switch self {
        case .publish: return "Publicar sin indexar"
        case .withdraw: return "Retirar del catálogo externo"
        case .suspend: return "Suspender la visibilidad"
        case .release: return "Levantar la suspensión"
        }
    }

    var visibility: String {
        switch self {
        case .publish: return "PUBLIC"
        case .suspend: return "SUSPENDED_BY_PLATFORM"
        case .withdraw, .release: return "PRIVATE"
        }
    }

    var explanation: String {
        switch self {
        case .publish: return "La ficha mostrará nombre, precio y moneda. La búsqueda seguirá desactivada."
        case .withdraw: return "El producto quedará privado. Para volver a publicarlo necesitará otra revisión."
        case .suspend: return "La plataforma bloqueará su publicación. Las ventas del negocio seguirán igual."
        case .release: return "El producto quedará privado. Para publicarlo se requiere una nueva solicitud y aprobación."
        }
    }

    func valid(from visibility: String, stage: String) -> Bool {
        switch self {
        case .publish: return visibility == "PUBLIC_PENDING_REVIEW" && stage == "APPROVED"
        case .withdraw, .suspend: return ["PUBLIC_PENDING_REVIEW", "PUBLIC", "HIDDEN_TEMPORARILY"].contains(visibility)
        case .release: return visibility == "SUSPENDED_BY_PLATFORM"
        }
    }
}

struct CatalogVisibilityCard: Codable, Equatable, Sendable {
    let name, amount, currency: String
}

struct CatalogVisibilityState: Codable, Equatable, Sendable {
    let schemaVersion: Int
    let organizationId, itemId: String
    let version: Int
    let visibility, stage: String
    let operations: [CatalogVisibilityOperation]
    let approvalId: String?
    let visible, searchable: Bool
    let card: CatalogVisibilityCard?

    var title: String {
        switch stage {
        case "PENDING": return "Pendiente de revisión"
        case "APPROVED": return "Aprobado para esta versión"
        case "CHANGED", "OBSOLETE": return "El producto cambió. Solicita una nueva revisión."
        case "STALE": return "La ficha dejó de ser válida. Retírala antes de solicitar otra revisión."
        case "UNVERIFIED": return "Falta comprobar la solicitud"
        case "PUBLIC": return "Ficha publicada sin indexar"
        default: return AdminCatalogDiscoveryStatus(rawValue: visibility)?.title ?? "Estado desconocido"
        }
    }

    func validate(org: String, item: AdminCatalogControlItem) throws {
        let allowed: [String]
        switch visibility {
        case "PUBLIC_PENDING_REVIEW": allowed = ["PENDING","CHANGED","APPROVED","OBSOLETE","UNVERIFIED"]
        case "PUBLIC": allowed = ["PUBLIC","STALE"]
        case "PRIVATE", "ARCHIVED", "HIDDEN_TEMPORARILY", "SUSPENDED_BY_PLATFORM": allowed = [visibility]
        default: throw AdminCatalogSubmissionError.invalidResponse
        }
        guard schemaVersion == 1, organizationId == org, itemId == item.id, AdminCatalogControlWire.id(itemId),
              version > 0, version == item.version, visibility == item.visibility, allowed.contains(stage),
              Set(operations).count == operations.count,
              operations.allSatisfy({ $0.valid(from: visibility, stage: stage) }),
              operations.contains(.publish) == (approvalId != nil), approvalId.map(AdminCatalogPriceWire.uuid) ?? true,
              !searchable || visible, (card != nil) == (stage == "PUBLIC"),
              stage == "STALE" || (visible == (stage == "PUBLIC") && !searchable)
        else { throw AdminCatalogSubmissionError.invalidResponse }
        if operations.contains(.publish) || card != nil {
            guard item.status == "ACTIVE", item.effectiveNow, item.type == "PRODUCT" else {
                throw AdminCatalogSubmissionError.invalidResponse
            }
        }
        if let card {
            guard card.name == item.name, card.amount == AdminCatalogPriceWire.amount(item.priceAmount),
                  card.currency == item.currency else { throw AdminCatalogSubmissionError.invalidResponse }
        }
    }
}

struct CatalogVisibilityProposal: Codable, Equatable, Sendable {
    let expectedVersion: Int
    let approvalId: String?
    let operation: CatalogVisibilityOperation
    let reason: String

    static func validReason(_ reason: String) -> Bool {
        AdminCatalogPriceWire.reason(reason) && reason.unicodeScalars.count <= 1024
    }

    func validate(state: CatalogVisibilityState) throws {
        guard state.operations.contains(operation), operation.valid(from: state.visibility, stage: state.stage),
              expectedVersion > 0, expectedVersion < Int.max, expectedVersion == state.version, Self.validReason(reason),
              approvalId == (operation == .publish ? state.approvalId : nil),
              (approvalId != nil) == (operation == .publish), approvalId.map(AdminCatalogPriceWire.uuid) ?? true
        else { throw AdminCatalogSubmissionError.invalidProposal }
    }
}

struct CatalogVisibilityCandidate: Codable, Equatable, Sendable {
    let itemId, name: String
    let expectedVersion, nextVersion: Int
    let approvalId: String?
    let operation: CatalogVisibilityOperation
    let reason, amount, currency, status, previousVisibility, visibility: String
    let visible, searchable: Bool
    let sourceHash, scopeHash: String
}

struct CatalogVisibilityPreview: Codable, Equatable, Sendable {
    let schemaVersion: Int
    let organizationId, previewId, previewHash, expiresAt: String
    let candidate: CatalogVisibilityCandidate
    let applied: Bool

    func validate(org: String, item: AdminCatalogControlItem, state: CatalogVisibilityState,
                  proposal: CatalogVisibilityProposal, now: Date = Date()) throws {
        try state.validate(org: org, item: item)
        try proposal.validate(state: state)
        let c = candidate
        guard !applied, schemaVersion == 1, organizationId == org, AdminCatalogPriceWire.uuid(previewId),
              AdminCatalogPriceWire.hash(previewHash), let expiry = AdminCatalogControlWire.timestamp(expiresAt),
              expiry > now, expiry.timeIntervalSince(now) <= 330,
              c.approvalId == proposal.approvalId, c.itemId == item.id, c.name == item.name,
              c.expectedVersion == item.version, c.nextVersion == item.version + 1,
              c.reason == proposal.reason, c.operation == proposal.operation,
              c.amount == AdminCatalogPriceWire.amount(item.priceAmount), c.currency == item.currency,
              c.status == item.status, c.previousVisibility == item.visibility,
              c.visibility == proposal.operation.visibility, c.visible == (c.operation == .publish), !c.searchable,
              AdminCatalogPriceWire.hash(c.sourceHash), AdminCatalogPriceWire.hash(c.scopeHash)
        else { throw AdminCatalogSubmissionError.invalidResponse }
    }
}

struct CatalogVisibilityReceipt: Codable, Equatable, Sendable {
    let schemaVersion: Int
    let organizationId, itemId, previewId, previewHash, requestKey, commandId, auditId, eventId: String
    let version: Int
    let candidate: CatalogVisibilityCandidate
    let effectiveAt: String
    let applied: Bool

    func validate(org: String, preview: CatalogVisibilityPreview, key: String) throws {
        guard schemaVersion == 1, applied, candidate.visible == (candidate.operation == .publish), !candidate.searchable,
              organizationId == org, organizationId == preview.organizationId,
              previewId == preview.previewId, previewHash == preview.previewHash, requestKey == key,
              candidate == preview.candidate, itemId == candidate.itemId, version == candidate.nextVersion,
              [commandId, auditId, eventId, key].allSatisfy(AdminCatalogPriceWire.uuid),
              AdminCatalogControlWire.timestamp(effectiveAt) != nil
        else { throw AdminCatalogSubmissionError.invalidResponse }
    }
}

@MainActor protocol AdminCatalogVisibilityRepository {
    func submissionContext(organizationId: String) throws -> String
    func visibility(org: String, item: AdminCatalogControlItem) async throws -> CatalogVisibilityState
    func previewVisibility(org: String, item: AdminCatalogControlItem, state: CatalogVisibilityState,
                         proposal: CatalogVisibilityProposal) async throws -> CatalogVisibilityPreview
    func confirmVisibility(org: String, preview: CatalogVisibilityPreview, key: String) async throws -> CatalogVisibilityReceipt
}
