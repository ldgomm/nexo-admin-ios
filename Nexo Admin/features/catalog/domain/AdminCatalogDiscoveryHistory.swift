import Foundation

enum CatalogHistoryAction: String, Codable, Sendable {
    case submit = "SUBMIT"
    case approve = "APPROVE"
    case reject = "REJECT"
    case publish = "PUBLISH"
    case withdraw = "WITHDRAW"
    case suspend = "SUSPEND"
    case release = "RELEASE"

    var title: String {
        switch self {
        case .submit: return "Enviado a revisión"
        case .approve: return "Aprobado para publicar"
        case .reject: return "Devuelto al negocio"
        case .publish: return "Publicado sin indexar"
        case .withdraw: return "Retirado del catálogo externo"
        case .suspend: return "Suspendido por la plataforma"
        case .release: return "Suspensión levantada"
        }
    }

    var symbol: String {
        switch self {
        case .submit: return "paperplane"
        case .approve: return "checkmark.seal"
        case .reject: return "arrow.uturn.backward.circle"
        case .publish: return "eye"
        case .withdraw: return "eye.slash"
        case .suspend: return "pause.circle"
        case .release: return "lock.open"
        }
    }

    func permits(from: String, to: String) -> Bool {
        let pending = "PUBLIC_PENDING_REVIEW"
        let external = [pending, "PUBLIC", "HIDDEN_TEMPORARILY"].contains(from)
        switch self {
        case .submit: return from == "PRIVATE" && to == pending
        case .approve: return from == pending && to == pending
        case .reject: return from == pending && to == "PRIVATE"
        case .publish: return from == pending && to == "PUBLIC"
        case .withdraw: return external && to == "PRIVATE"
        case .suspend: return external && to == "SUSPENDED_BY_PLATFORM"
        case .release: return from == "SUSPENDED_BY_PLATFORM" && to == "PRIVATE"
        }
    }
}

struct CatalogHistoryEvent: Codable, Equatable, Sendable, Identifiable {
    let kind: CatalogHistoryAction
    let version: Int
    let previousVisibility, visibility, occurredAt: String

    var id: String { String(version) + "-" + kind.rawValue }
    var transition: String {
        if kind == .approve { return "Sigue oculto hasta la publicación" }
        let from = AdminCatalogDiscoveryStatus(rawValue: previousVisibility)?.title ?? ""
        let to = AdminCatalogDiscoveryStatus(rawValue: visibility)?.title ?? ""
        return from + " → " + to
    }

    func precedes(_ older: CatalogHistoryEvent) -> Bool {
        if kind == .approve { return older.kind == .submit && version == older.version }
        if kind == .publish { return older.kind == .approve && version - 1 == older.version }
        return version > older.version
    }
}

struct CatalogDiscoveryHistoryPage: Codable, Equatable, Sendable {
    let schemaVersion: Int
    let organizationId, itemId: String
    let version: Int
    let visibility: String
    let readOnly: Bool
    let events: [CatalogHistoryEvent]
    let nextCursor: String?

    func validate(org: String, item: AdminCatalogControlItem, after: String? = nil) throws {
        guard schemaVersion == 1, readOnly, organizationId == org, itemId == item.id,
              AdminCatalogControlWire.id(itemId), version == item.version, version > 0, visibility == item.visibility,
              AdminCatalogDiscoveryStatus(rawValue: visibility) != nil,
              events.count <= 12, after.map(AdminCatalogPriceWire.hash) ?? true,
              after == nil || !events.isEmpty, nextCursor.map(AdminCatalogPriceWire.hash) ?? true,
              nextCursor == nil || (nextCursor != after && events.count == 12)
        else { throw AdminCatalogSubmissionError.invalidResponse }
        var newer: CatalogHistoryEvent?
        for event in events {
            guard event.version >= 2, event.version <= version,
                  event.kind.permits(from: event.previousVisibility, to: event.visibility),
                  AdminCatalogControlWire.timestamp(event.occurredAt) != nil,
                  newer?.precedes(event) ?? true else { throw AdminCatalogSubmissionError.invalidResponse }
            newer = event
        }
        if nextCursor == nil, let tail = events.last, tail.kind == .approve || tail.kind == .publish {
            throw AdminCatalogSubmissionError.invalidResponse
        }
    }
}

@MainActor protocol AdminCatalogDiscoveryHistoryRepository {
    func submissionContext(organizationId: String) throws -> String
    func discoveryHistory(org: String, item: AdminCatalogControlItem, after: String?) async throws -> CatalogDiscoveryHistoryPage
}
