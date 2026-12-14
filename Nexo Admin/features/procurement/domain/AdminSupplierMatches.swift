import Foundation

enum SupplierMatchFailure: LocalizedError, Equatable {
    case changed, invalid
    var errorDescription: String? {
        switch self {
        case .changed: return "La coincidencia ha cambiado. Vuelve a consultar las fichas antes de decidir."
        case .invalid: return "No se pudo comprobar la coincidencia. Vuelve a cargar la revisión."
        }
    }
}

struct SupplierMatchSummary: Codable, Identifiable, Sendable, Equatable {
    let id: String
    let name: String
    let status: String
    let version: Int64

    static func validID(_ id: String) -> Bool {
        id.range(of: #"^sup_[A-Za-z0-9][A-Za-z0-9._-]{0,123}\z"#, options: .regularExpression) != nil
    }
    var valid: Bool {
        Self.validID(id) && AdminSupplierStatus(rawValue: status) != nil && version > 0 && name.trimmedOrNil != nil
    }
    func matches(_ row: AdminSupplier) -> Bool {
        id == row.id && version == row.version && name == row.legalName && status == row.status.rawValue
    }
}

enum SupplierMatchSignal: String, Codable, Sendable {
    case name = "SAME_NAME", email = "SHARED_EMAIL", identifier = "SAME_IDENTIFIER"
    var title: String {
        switch self {
        case .name: return "Coincide el nombre"
        case .email: return "Comparten un correo"
        case .identifier: return "Coincide la identificación"
        }
    }
}

struct SupplierMatchCandidate: Codable, Identifiable, Sendable, Equatable {
    enum State: String, Codable, Sendable {
        case pending = "PENDING", separate = "KEPT_SEPARATE", previous = "PREVIOUS_DECISION"
    }
    let supplier: SupplierMatchSummary
    let signals: [SupplierMatchSignal]
    let state: State
    let reviewToken: String?
    var id: String { supplier.id }
    var reasons: [SupplierSeparation.Reason] {
        signals.contains(.email) ? [.distinct, .shared] : [.distinct]
    }
    var reviewed: Self {
        .init(supplier: supplier, signals: signals, state: .separate, reviewToken: nil)
    }
}

struct SupplierMatchPage: Codable, Sendable, Equatable {
    static let limit = 30
    let source: SupplierMatchSummary
    let candidates: [SupplierMatchCandidate]
    let nextCursor: String?
    let sensitiveVisible: Bool
    let canDecide: Bool

    func verify(id: String, cursor: String?) throws {
        guard source.valid, source.id == id, !canDecide || sensitiveVisible, candidates.count <= Self.limit,
              Set(candidates.map(\.id)).count == candidates.count,
              candidates.map(\.id) == candidates.map(\.id).sorted() else { throw SupplierMatchFailure.invalid }
        for row in candidates {
            guard row.id != id, row.supplier.valid, !row.signals.isEmpty,
                  Set(row.signals).count == row.signals.count,
                  sensitiveVisible || row.signals == [.name] else { throw SupplierMatchFailure.invalid }
            if row.state == .pending && canDecide {
                guard let token = row.reviewToken, SupplierSeparation.validToken(token) else { throw SupplierMatchFailure.invalid }
            } else if row.reviewToken != nil { throw SupplierMatchFailure.invalid }
        }
        if let cursor {
            guard let previous = SupplierMatchPage.after(cursor),
                  candidates.first.map({ $0.id > previous }) ?? true else { throw SupplierMatchFailure.invalid }
        }
        if let nextCursor {
            guard candidates.count == Self.limit, Self.after(nextCursor) == candidates.last?.id,
                  cursor == nil || cursor?.prefix(64) == nextCursor.prefix(64) else { throw SupplierMatchFailure.invalid }
        }
    }

    static func after(_ cursor: String) -> String? {
        let pieces = cursor.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        guard pieces.count == 2, SupplierSeparation.validToken(pieces[0]), SupplierMatchSummary.validID(pieces[1]) else { return nil }
        return pieces[1]
    }
}

struct SupplierSeparation: Encodable, Sendable, Equatable {
    enum Reason: String, Codable, Sendable {
        case distinct = "CONFIRMED_DISTINCT", shared = "SHARED_CONTACT_CONFIRMED"
        var title: String {
            self == .distinct ? "Verifiqué que son proveedores distintos" : "Verifiqué que son distintos y comparten un correo"
        }
    }
    let candidate: String
    let reviewToken: String
    let reason: Reason
    static func validToken(_ value: String) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
    init(_ row: SupplierMatchCandidate, reason: Reason) throws {
        guard row.state == .pending, row.supplier.valid, row.reasons.contains(reason),
              let token = row.reviewToken, Self.validToken(token) else { throw SupplierMatchFailure.invalid }
        self.candidate = row.id
        self.reviewToken = token
        self.reason = reason
    }
}

struct SupplierSeparationReceipt: Codable, Sendable, Equatable {
    let source: String
    let candidate: String
    let reviewToken: String
    let reason: SupplierSeparation.Reason
    let decisionId: UUID
    let decision: String
    let idempotencyReplayed: Bool
    func verify(id: String, command: SupplierSeparation) throws {
        guard source == id, source != candidate, candidate == command.candidate,
              reviewToken == command.reviewToken, reason == command.reason, decision == "KEPT_SEPARATE"
        else { throw SupplierMatchFailure.invalid }
    }
}

protocol SupplierMatchSource: SupplierLinkSource {
    func supplierMatches(id: String, cursor: String?, origin: APICommandContext) async throws -> SupplierMatchPage
    func keepSeparate(id: String, command: SupplierSeparation, key: UUID, origin: APICommandContext) async throws -> SupplierSeparationReceipt
}

extension SupplierMatchSource {
    func supplierMatches(id: String, cursor: String?, origin: APICommandContext) async throws -> SupplierMatchPage {
        throw AppError.forbidden
    }
    func keepSeparate(id: String, command: SupplierSeparation, key: UUID, origin: APICommandContext) async throws -> SupplierSeparationReceipt {
        throw AppError.forbidden
    }
}
