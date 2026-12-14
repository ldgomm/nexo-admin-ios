import Foundation

enum SupplierLinkFailure: String, LocalizedError, Sendable {
    case profile = "SUPPLIER_LINK_PROFILE"
    case linked = "SUPPLIER_LINK_ALREADY_LINKED"
    case children = "SUPPLIER_LINK_HAS_LINKS"
    case blocked = "SUPPLIER_LINK_PRIOR_DECISION"
    case identifiers = "SUPPLIER_LINK_IDENTIFIERS"
    case archived = "SUPPLIER_LINK_ARCHIVED"
    case ambiguous = "SUPPLIER_LINK_AMBIGUOUS"

    var errorDescription: String? {
        switch self {
        case .profile: return "Revisa los estados, el tipo de proveedor y la moneda de las fichas."
        case .linked: return "Estas fichas ya tienen un vínculo. Consulta el proveedor principal."
        case .children: return "Esta ficha ya es la principal de otros proveedores."
        case .blocked: return "Una decisión anterior exige mantener estas fichas separadas."
        case .identifiers: return "Las identificaciones no coinciden. Revisa los datos antes de seguir."
        case .archived: return "La ficha está vinculada y se conserva para consulta. Usa el proveedor principal."
        case .ambiguous: return "No se pudo comprobar el proveedor principal."
        }
    }
}

struct SupplierLinkPage: Codable, Equatable, Sendable {
    let source: SupplierMatchSummary
    let primary: SupplierMatchSummary
    let aliases: [SupplierMatchSummary]
    let nextCursor: String?
    var isAlias: Bool { source.id != primary.id }

    func verify(id: String, cursor: String?) throws {
        guard source.id == id, source.valid, primary.valid,
              isAlias ? source.status == "INACTIVE" : primary == source,
              aliases.count <= SupplierMatchPage.limit, Set(aliases.map(\.id)).count == aliases.count,
              aliases.allSatisfy({ $0.valid && $0.status == "INACTIVE" && $0.id != primary.id && ($0.id != id || $0 == source) }),
              aliases.map(\.id) == aliases.map(\.id).sorted() else { throw SupplierMatchFailure.invalid }
        if let cursor {
            guard let after = SupplierMatchPage.after(cursor), aliases.first.map({ $0.id > after }) ?? true
            else { throw SupplierMatchFailure.invalid }
        } else if isAlias && nextCursor == nil && !aliases.contains(source) { throw SupplierMatchFailure.invalid }
        if let nextCursor {
            guard aliases.count == SupplierMatchPage.limit, SupplierMatchPage.after(nextCursor) == aliases.last?.id,
                  cursor == nil || nextCursor.prefix(64) == cursor?.prefix(64) else { throw SupplierMatchFailure.invalid }
        }
    }
}

struct SupplierReferenceCounts: Codable, Equatable, Sendable {
    let orders: Int
    let receipts: Int
    let documents: Int
    let payables: Int
    let payments: Int
    let imports: Int
    let provenance: Int
    var valid: Bool { [orders, receipts, documents, payables, payments, imports, provenance].allSatisfy { $0 >= 0 } }
}

struct SupplierLinkRequest: Encodable, Equatable, Sendable {
    let candidate: String
    let reviewToken: String
    let confirmation: String?
    let impactToken: String?

    init(_ pair: SupplierMatchCandidate) throws {
        guard pair.state == .pending, pair.supplier.valid, pair.supplier.status == "ACTIVE",
              let token = pair.reviewToken, SupplierSeparation.validToken(token) else { throw SupplierLinkFailure.profile }
        candidate = pair.id
        reviewToken = token
        confirmation = nil
        impactToken = nil
    }

    init(confirming plan: SupplierLinkPreview, row: AdminSupplier, pair: SupplierMatchCandidate) throws {
        try plan.verify(row: row, pair: pair)
        candidate = pair.id
        reviewToken = plan.reviewToken
        confirmation = "SAME_SUPPLIER_VERIFIED"
        impactToken = plan.impactToken
    }
}

struct SupplierLinkPreview: Codable, Equatable, Sendable {
    let source: SupplierMatchSummary
    let primary: SupplierMatchSummary
    let reviewToken: String
    let impactToken: String
    let previousLinks: Int
    let sourceReferences: SupplierReferenceCounts
    let primaryReferences: SupplierReferenceCounts
    let movesReferences: Bool

    func verify(row: AdminSupplier, pair: SupplierMatchCandidate) throws {
        guard source.valid, source.matches(row), row.status == .inactive, primary == pair.supplier, source.id != primary.id,
              !movesReferences, sourceReferences.valid, primaryReferences.valid, previousLinks >= 0,
              reviewToken == (try SupplierLinkRequest(pair)).reviewToken, SupplierSeparation.validToken(impactToken)
        else { throw SupplierMatchFailure.invalid }
    }
}

struct SupplierLinkReceipt: Codable, Equatable, Sendable {
    let source: String
    let candidate: String
    let reviewToken: String
    let impactToken: String
    let decisionId: UUID
    let decision: String
    let idempotencyReplayed: Bool

    func verify(id: String, command: SupplierLinkRequest) throws {
        guard id == source, candidate != source, command.candidate == candidate,
              reviewToken == command.reviewToken, command.confirmation == "SAME_SUPPLIER_VERIFIED",
              impactToken == command.impactToken, decision == "MERGED" else { throw SupplierMatchFailure.invalid }
    }
}

protocol SupplierLinkSource: Sendable {
    func supplierLinks(id: String, cursor: String?, origin: APICommandContext) async throws -> SupplierLinkPage
    func previewLink(id: String, request: SupplierLinkRequest, origin: APICommandContext) async throws -> SupplierLinkPreview
    func confirmLink(id: String, request: SupplierLinkRequest, key: UUID, origin: APICommandContext) async throws -> SupplierLinkReceipt
}

extension SupplierLinkSource {
    func supplierLinks(id: String, cursor: String?, origin: APICommandContext) async throws -> SupplierLinkPage {
        throw AppError.forbidden
    }
    func previewLink(id: String, request: SupplierLinkRequest, origin: APICommandContext) async throws -> SupplierLinkPreview {
        throw AppError.forbidden
    }
    func confirmLink(id: String, request: SupplierLinkRequest, key: UUID, origin: APICommandContext) async throws -> SupplierLinkReceipt {
        throw AppError.forbidden
    }
}
