import Foundation

struct CatalogUnitAssignment: CatalogPolicyImpact {
    static let path=CatalogPolicyPath.unit
    static let confirmation="ASSIGN"
    struct Outcome: Codable, Equatable, Sendable {
        let version: Int
        let revisionId: String
        let appliedAt: String
        let unitAssigned: Bool
        let unitCode: String
        let preservedOtherFields: Bool
    }
    enum Blocker: String, Codable, Equatable, Sendable {
        case same="SAME_UNIT", provenance="PROVENANCE", visibility="VISIBILITY", dimension="DIMENSION"
        case inUse="UNIT_IN_USE", stock="STOCK_UNIT", sale="SALE_UNIT", purchase="PURCHASE_UNIT"
        case document="DOCUMENT_REVIEW", conversion="CONVERSION_REVIEW", price="PENDING_PRICE"
        var text: String {
            switch self {
            case .same: return "Ya es la unidad del artículo."
            case .provenance: return "La plantilla, procedencia o atributos del artículo requieren conservar la unidad."
            case .visibility: return "La asignación requiere un artículo privado."
            case .dimension: return "La dimensión de la unidad es incompatible con el artículo."
            case .inUse: return "Solo se puede sustituir la unidad en un borrador manual sin uso."
            case .stock: return "La unidad de inventario es diferente."
            case .sale: return "Hay ventas o documentos con otra unidad."
            case .purchase: return "La unidad difiere de la registrada en compras."
            case .document: return "Hay documentos que requieren revisar la correspondencia de unidades."
            case .conversion: return "El artículo tiene conversiones vinculadas que deben conservarse."
            case .price: return "Resuelve primero el precio pendiente."
            }
        }
    }
    let itemId: String
    let expectedVersion: Int
    let itemType: String
    let sourceType: String
    let activityId: String
    let branchId: String?
    let status: String
    let previousCode: String?
    let unit: CatalogProductUnit
    let decimalScale: Int
    let stockReferences: Int
    let saleReferences: Int
    let purchaseReferences: Int
    let otherDocuments: Int
    let conversionReferences: Int
    let historicalAmounts: String
    let stockChanges: Bool
    let automaticConversion: Bool
    let blockers: [Blocker]
    var allowed: Bool { blockers.isEmpty }
    var input: [String:String] { Self.proposal(expectedVersion,unit) }

    static func proposal(_ version: Int,_ unit: CatalogProductUnit) -> [String:String] {
        ["expectedVersion":String(version),"unitCode":unit.code,"unitVersion":String(unit.version)]
    }

    func validate(item: AdminCatalogControlItem?,at date: Date) throws {
        try unit.validate(at:date)
        let invalid=AdminCatalogControlError.invalidResponse
        guard AdminCatalogControlWire.id(itemId), AdminCatalogControlWire.id(activityId),
              branchId.map(AdminCatalogControlWire.id) ?? true,
              expectedVersion>0, expectedVersion<Int.max, (0...12).contains(decimalScale),
              !stockChanges, !automaticConversion, historicalAmounts=="UNCHANGED",
              [stockReferences,saleReferences,purchaseReferences,otherDocuments,conversionReferences].allSatisfy({ $0>=0 }),
              ["ACTIVE","DRAFT","PAUSED","OUT_OF_STOCK"].contains(status),
              previousCode.map(CatalogProductUnit.codeIsValid) ?? true,
              Set(blockers).count==blockers.count, blockers.contains(.same)==(previousCode==unit.code),
              blockers.contains(.conversion)==(conversionReferences>0),
              blockers.contains(.document)==(otherDocuments>0),
              !blockers.contains(.stock) || stockReferences>0, !blockers.contains(.purchase) || purchaseReferences>0,
              !blockers.contains(.sale) || saleReferences>0 else { throw invalid }
        if let item {
            guard item.id==itemId, item.type==itemType, item.sourceType==sourceType, item.version==expectedVersion,
                  item.activityId==activityId, item.branchId==branchId, item.unitCode==previousCode,
                  item.status==status, item.effectiveNow, (item.visibility=="PRIVATE" || blockers.contains(.visibility))
            else { throw invalid }
        }
        if allowed {
            let compatible=(["PRODUCT","PART"].contains(itemType) && ["COUNT","WEIGHT","VOLUME","LENGTH","CAPACITY"].contains(unit.type)) ||
                (["SERVICE","LABOR"].contains(itemType) && ["SERVICE","TIME"].contains(unit.type))
            guard compatible, ["MANUAL","SEED"].contains(sourceType),
                  previousCode==nil || (status=="DRAFT" && sourceType=="MANUAL" &&
                    [stockReferences,purchaseReferences,saleReferences].allSatisfy({ $0==0 })) else { throw invalid }
        }
    }

    func validate(outcome: Outcome) throws -> Date {
        guard outcome.unitAssigned, outcome.unitCode==unit.code, outcome.preservedOtherFields, expectedVersion<Int.max,
              outcome.version==expectedVersion+1, outcome.revisionId.utf8.count==36, AdminCatalogPriceWire.uuid(outcome.revisionId),
              let date=AdminCatalogControlWire.timestamp(outcome.appliedAt) else { throw AdminCatalogControlError.invalidResponse }
        return date
    }
}
