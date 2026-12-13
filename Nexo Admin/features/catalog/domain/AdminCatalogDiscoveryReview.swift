import Foundation

enum AdminCatalogDiscoveryStatus: String, CaseIterable {
    case privateItem = "PRIVATE"
    case pendingReview = "PUBLIC_PENDING_REVIEW"
    case publicItem = "PUBLIC"
    case hidden = "HIDDEN_TEMPORARILY"
    case suspended = "SUSPENDED_BY_PLATFORM"
    case archived = "ARCHIVED"

    var title: String {
        switch self {
        case .privateItem: return "Privada"
        case .pendingReview: return "Pendiente de revisión"
        case .publicItem: return "Pública"
        case .hidden: return "Oculta temporalmente"
        case .suspended: return "Suspendida por la plataforma"
        case .archived: return "Archivada"
        }
    }
}

struct AdminCatalogDiscoveryReview {
    let pending: [AdminCatalogControlItem]
    let hasMore: Bool

    init(items: [AdminCatalogControlItem], hasMore: Bool) {
        self.pending = items.filter { $0.visibility == AdminCatalogDiscoveryStatus.pendingReview.rawValue }
        self.hasMore = hasMore
    }

    var emptyMessage: String? {
        guard pending.isEmpty else { return nil }
        if hasMore { return "Todavía no aparecen pendientes en las páginas consultadas." }
        return "No se encontraron productos pendientes de revisión externa en esta consulta."
    }
}
