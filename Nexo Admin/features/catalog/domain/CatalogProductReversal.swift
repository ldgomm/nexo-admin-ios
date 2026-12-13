import Foundation

struct CatalogProductReversal: Codable, Sendable {
    enum State: String, Codable, Sendable {
        case eligible = "ELIGIBLE", blocked = "BLOCKED", reversed = "REVERSED"
    }
    enum Reason: String, CaseIterable, Codable, Sendable {
        case incorrectFile = "INCORRECT_FILE"
        case incorrectDestination = "INCORRECT_DESTINATION"
        case incorrectValues = "INCORRECT_VALUES"

        var title: String {
            switch self {
            case .incorrectFile: return "Archivo equivocado"
            case .incorrectDestination: return "Sucursal o perfil incorrectos"
            case .incorrectValues: return "Datos incorrectos en el CSV"
            }
        }
    }
    struct Row: Codable, Identifiable, Sendable {
        enum Status: String, Codable, Sendable {
            case eligible = "ELIGIBLE", changed = "CHANGED", inUse = "IN_USE", archived = "ARCHIVED"
        }
        let line: Int
        let itemId: String
        let status: Status
        let archiveAuditId: String?
        let revisionId: String?
        var id: Int { line }
    }

    let schemaVersion: Int
    let organizationId: String
    let actorMembershipId: String
    let batchId: String
    let sourceSHA256: String
    let registrationAuditId: String
    let commandId: String
    let reason: Reason
    let state: State
    let rows: [Row]
    let reviewToken: String?
    let reviewedAt: String?
    let auditId: String?

    func validate(original: CatalogImportResult, membership: String, request: CatalogImportRequest, expectedReason: Reason?) throws {
        func uuid(_ id: String) -> Bool { id.utf8.count == 36 && AdminCatalogPriceWire.uuid(id) }
        guard schemaVersion == 1, original.state == .registered, organizationId == original.organizationId,
              registrationAuditId == original.auditId, sourceSHA256 == original.sourceSHA256, batchId == original.batchId,
              uuid(commandId), commandId != batchId, commandId != registrationAuditId, commandId != original.revisionId,
              CatalogImportResult.validID(actorMembershipId), !rows.isEmpty, rows.count == original.rows.count,
              zip(rows, original.rows).allSatisfy({ row, source in row.line == source.line && row.itemId == source.itemId }) else {
            throw AdminCatalogControlError.invalidResponse
        }
        if state == .reversed {
            let audits = rows.compactMap(\.archiveAuditId)
            let revisions = rows.compactMap(\.revisionId)
            guard [.receipt,.reversalPreview,.reverse].contains(request),
                  request != .reverse || (reason == expectedReason && actorMembershipId == membership),
                  reviewToken == nil, reviewedAt == nil, let auditId, let initialRevision = original.revisionId,
                  rows.allSatisfy({ $0.status == .archived }),
                  audits.count == rows.count, revisions.count == rows.count else { throw AdminCatalogControlError.invalidResponse }
            let ids = audits + revisions + [auditId, commandId, registrationAuditId, batchId, initialRevision]
            guard Set(ids).count == ids.count, ids.allSatisfy(uuid) else { throw AdminCatalogControlError.invalidResponse }
            return
        }
        guard request == .reversalPreview, actorMembershipId == membership, reason == expectedReason, auditId == nil,
              rows.allSatisfy({ $0.archiveAuditId == nil && $0.revisionId == nil && $0.status != .archived }) else {
            throw AdminCatalogControlError.invalidResponse
        }
        switch state {
        case .eligible:
            guard let reviewToken, reviewToken.utf8.count == 64, AdminCatalogPriceWire.hash(reviewToken),
                  let reviewedAt, let instant = Int64(reviewedAt), instant > 0, reviewedAt == String(instant),
                  rows.allSatisfy({ $0.status == .eligible }) else { throw AdminCatalogControlError.invalidResponse }
        case .blocked:
            guard reviewToken == nil, reviewedAt == nil, rows.contains(where: { $0.status == .changed || $0.status == .inUse }) else {
                throw AdminCatalogControlError.invalidResponse
            }
        case .reversed: throw AdminCatalogControlError.invalidResponse
        }
    }
}
