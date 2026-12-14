import Foundation

struct CatalogImportActivation: CatalogPolicyImpact {
    static let path = CatalogPolicyPath.importActivation
    static let confirmation = "ACTIVATE_PRIVATE_PRODUCT"
    enum Blocker: String, Codable, Sendable {
        case sku="DUPLICATE_SKU", name="DUPLICATE_NAME", price="PENDING_PRICE", unit="UNIT_DIMENSION"
        var description: String {
            switch self {
            case .sku: return "Hay otro artículo con el mismo código normalizado."
            case .name: return "Hay otro artículo con el mismo nombre normalizado."
            case .price: return "Revisa primero el cambio de precio programado."
            case .unit: return "La unidad no corresponde a un producto físico."
            }
        }
    }
    struct Outcome: Codable, Equatable, Sendable {
        let version: Int
        let appliedAt, revisionId: String
        let activated: Bool
        let status, visibility: String
        let preservedOtherFields: Bool
    }
    let itemId, name, sku: String
    let expectedVersion: Int
    let itemType, sourceType, branchId, branchName, activityId: String
    let taxProfileId, taxProfileName, unitCode, unitName: String
    let unitVersion: Int
    let amount, currency, originalAmount: String
    let priceChanges: Int
    let categoryChanges: Int?
    let categoryPath: [AdminCatalogClassificationCategory]?
    let batchId: String
    let line: Int
    let registrationAuditId, previousStatus, status, visibility: String
    let stockChanges, externalPublication, undoBatchAvailableAfterActivation: Bool
    let blockers: [Blocker]

    var allowed: Bool { blockers.isEmpty }
    var input: [String:String] { ["expectedVersion":String(expectedVersion)] }

    static func hasHistoryOrDraft(_ item: AdminCatalogControlItem) -> Bool {
        guard item.type=="PRODUCT", item.sourceType=="IMPORTED" else { return false }
        if item.status != "DRAFT" { return true }
        return item.effectiveNow && item.visibility=="PRIVATE" && item.branchId != nil && item.unitCode != nil &&
            item.globalCatalogId==nil && item.templateReference==nil && item.sku != nil
    }

    func validate(item: AdminCatalogControlItem?, at: Date) throws {
        guard itemType=="PRODUCT", sourceType=="IMPORTED", previousStatus=="DRAFT", status=="ACTIVE", visibility=="PRIVATE",
              !stockChanges, !externalPublication, !undoBatchAvailableAfterActivation, expectedVersion>0, expectedVersion<Int.max,
              priceChanges>=0, priceChanges<expectedVersion,
              (categoryChanges ?? 0)==expectedVersion-1-priceChanges,
              unitVersion>0, line>=2, !name.isEmpty, name.count<=256,
              [itemId,branchId,activityId,taxProfileId].allSatisfy(AdminCatalogControlWire.id),
              [batchId,registrationAuditId].allSatisfy({ $0.utf8.count==36 && AdminCatalogPriceWire.uuid($0) }),
              sku.range(of:"^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$",options:.regularExpression) != nil,
              !branchName.isEmpty, !unitCode.isEmpty, !unitName.isEmpty, !taxProfileName.isEmpty,
              currency.range(of:"^[A-Z]{3}$",options:.regularExpression) != nil,
              AdminCatalogControlWire.money(amount) != nil, AdminCatalogControlWire.money(originalAmount) != nil,
              priceChanges>0 || amount==originalAmount, Set(blockers).count==blockers.count
        else { throw AdminCatalogControlError.invalidResponse }
        if let count=categoryChanges {
            guard count>0, let path=categoryPath, (1...17).contains(path.count),
                  Set(path.map(\.id)).count==path.count, path.allSatisfy({ $0.status=="ACTIVE" })
            else { throw AdminCatalogControlError.invalidResponse }
            for level in path {
                do { try level.validate() } catch { throw AdminCatalogControlError.invalidResponse }
            }
        } else if categoryPath != nil {
            throw AdminCatalogControlError.invalidResponse
        }
        if let item {
            guard Self.hasHistoryOrDraft(item), item.id==itemId, item.name==name, item.localName==name, item.sku==sku,
                  item.status==previousStatus, item.version==expectedVersion, item.visibility==visibility,
                  item.branchId==branchId, item.branchName==branchName, item.activityId==activityId, item.unitCode==unitCode,
                  item.priceAmount==amount, item.currency==currency
            else { throw AdminCatalogControlError.invalidResponse }
        }
    }

    func validate(outcome: Outcome) throws -> Date {
        guard allowed, expectedVersion>0, expectedVersion<Int.max, outcome.version==expectedVersion+1,
              outcome.activated, outcome.status==status, outcome.visibility==visibility, outcome.preservedOtherFields,
              outcome.revisionId.utf8.count==36, AdminCatalogPriceWire.uuid(outcome.revisionId),
              let date=AdminCatalogControlWire.timestamp(outcome.appliedAt)
        else { throw AdminCatalogControlError.invalidResponse }
        return date
    }
}
