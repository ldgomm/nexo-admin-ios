import Foundation

struct CatalogReadReport<Value: Codable & Sendable>: Codable, Sendable {
    let schemaVersion: Int
    let organizationId, actorMembershipId, itemId: String
    let policy: CatalogPolicyPath
    let asOf, impactHash: String
    let readOnly, canConfirm: Bool
    let reviewToken: String?
    let impact: Value

    func check(_ target: CatalogPolicyTarget,path: CatalogPolicyPath,now: Date=Date()) throws -> Date {
        try target.item.validate()
        guard schemaVersion==1, readOnly, !canConfirm, reviewToken==nil, policy==path,
              organizationId==target.organization, actorMembershipId==target.membership, itemId==target.id,
              let time=AdminCatalogControlWire.timestamp(asOf), abs(time.timeIntervalSince(now))<300,
              impactHash.utf8.count==64, AdminCatalogPriceWire.hash(impactHash)
        else { throw AdminCatalogControlError.invalidResponse }
        return time
    }
}

struct CatalogQuantityDependencies: Codable, Equatable, Sendable {
    enum Approval: String, Codable, Sendable {
        case missing="MISSING", defined="DEFINED", ambiguous="AMBIGUOUS", unsupported="UNSUPPORTED"
        var text: String {
            switch self {
            case .missing: return "Falta una política vigente para aprobar ajustes."
            case .defined: return "Hay una política de aprobación independiente. El permiso del responsable se comprueba al actuar."
            case .ambiguous: return "Coinciden varias políticas de aprobación. Revisa sus vigencias."
            case .unsupported: return "La política vigente no permite verificar una aprobación independiente."
            }
        }
    }
    let itemId, status, sourceType, itemType, activityId: String
    let expectedVersion: Int
    let branchId, unitCode: String?
    let unitVersion: Int?
    let unitEffective, hasTemplate, templateEffective: Bool
    let templateVersion: Int?
    let templateUnitCode: String?
    let sourceVersionKnown, sourceVersionMatches, identityMatches, hasFamily, descriptiveUnitFields: Bool
    let explicitComparison, referenceEffective: Bool
    let referenceCode, referenceType: String?
    let referenceVersion: Int?
    let operationalMatches: Int
    let operationalCategory: String?
    let operationalVersion: Int?
    let stockUnitCode: String?
    let tracksInventory: Bool
    let balanceCount, lotCount, trackedUnits: Int
    let stockReferences, saleReferences, purchaseReferences, otherDocuments, conversionReferences, activeRules: Int
    let differentStock, differentSales, differentPurchases: Int?
    let approvalPolicy: Approval
    let approvalVersion: Int?
    let historicalAmounts: String
    let stockChanges, automaticConversion: Bool

    static func input(_ target: CatalogPolicyTarget,unit: CatalogProductUnit?) -> [String:String] {
        ["expectedVersion":String(target.item.version),"referenceCode":unit?.code ?? "",
         "referenceVersion":unit.map { String($0.version) } ?? ""]
    }

    var operationalAdvice: String {
        if referenceCode==nil { return "Selecciona una unidad para comparar sus referencias." }
        if !referenceEffective { return "La unidad de referencia está fuera de vigencia." }
        if operationalMatches==0 { return "No hay una unidad operativa vigente con este código." }
        if operationalMatches>1 { return "Coinciden varias versiones operativas. Revisa sus fechas en Fundamentos." }
        let dimension=["COUNT":"COUNT","WEIGHT":"MASS","VOLUME":"VOLUME","LENGTH":"LENGTH"]
        guard let referenceType, let operationalCategory, dimension[referenceType]==operationalCategory else {
            return "Las dimensiones requieren revisión antes de usar una presentación."
        }
        return "El código y la dimensión coinciden. La cantidad y la vigencia de cada presentación se revisan por separado."
    }

    func validate(_ item: AdminCatalogControlItem,unit: CatalogProductUnit?,at time: Date) throws {
        let invalid=AdminCatalogControlError.invalidResponse
        guard itemId==item.id, status==item.status, sourceType==item.sourceType, itemType==item.type, activityId==item.activityId,
              expectedVersion==item.version, branchId==item.branchId, unitCode==item.unitCode,
              hasTemplate==(item.templateReference != nil), explicitComparison==(unit != nil),
              [unitCode,templateUnitCode,referenceCode,stockUnitCode].compactMap({$0}).allSatisfy(CatalogProductUnit.codeIsValid),
              [unitVersion,templateVersion,referenceVersion,operationalVersion,approvalVersion].compactMap({$0}).allSatisfy({$0>0}),
              (unitCode==nil)==(unitVersion==nil), !unitEffective || unitCode != nil,
              hasTemplate || (templateVersion==nil && !templateEffective && templateUnitCode==nil && !identityMatches),
              !templateEffective || templateVersion != nil, !sourceVersionMatches || (sourceVersionKnown && templateVersion != nil),
              !tracksInventory || stockUnitCode != nil, (approvalPolicy == .defined)==(approvalVersion != nil),
              !stockChanges, !automaticConversion, historicalAmounts=="UNCHANGED" else { throw invalid }
        if let unit {
            try unit.validate(at:time)
            guard referenceEffective, referenceCode==unit.code, referenceType==unit.type, referenceVersion==unit.version else { throw invalid }
        } else {
            guard referenceCode==unitCode, referenceVersion==unitVersion, referenceEffective==unitEffective else { throw invalid }
        }
        guard (referenceCode==nil)==(referenceType==nil), (referenceCode==nil)==(referenceVersion==nil),
              referenceType.map({ ["COUNT","WEIGHT","VOLUME","LENGTH","TIME","SERVICE","CAPACITY","PACKAGE"].contains($0) }) ?? true,
              [balanceCount,lotCount,trackedUnits,stockReferences,saleReferences,purchaseReferences,otherDocuments,
               conversionReferences,activeRules,operationalMatches].allSatisfy({$0>=0}),
              balanceCount<=stockReferences, activeRules<=conversionReferences,
              (operationalMatches==1)==(operationalVersion != nil), (operationalMatches==1)==(operationalCategory != nil),
              referenceCode != nil || operationalMatches==0,
              operationalCategory.map({ ["COUNT","MASS","TIME","AREA","VOLUME","LENGTH","PACKAGING","APPROVED_CUSTOM"].contains($0) }) ?? true
        else { throw invalid }
        for (different,total) in [(differentStock,stockReferences),(differentSales,saleReferences),(differentPurchases,purchaseReferences)] {
            guard (referenceCode==nil)==(different==nil), different.map({ (0...total).contains($0) }) ?? true else { throw invalid }
        }
    }
}

@MainActor enum CatalogQuantityComparison {
    static func read(_ target: CatalogPolicyTarget,from repository: any CatalogPolicyRepository,
                     unit: CatalogProductUnit?) async throws -> CatalogQuantityDependencies {
        func sameContext() throws {
            guard !Task.isCancelled, try repository.context(organizationId:target.organization)==target.session else {
                throw AdminCatalogControlError.contextChanged
            }
        }
        try sameContext()
        let input=CatalogQuantityDependencies.input(target,unit:unit)
        let data=try await repository.catalogPolicy(target,path:.dependencies,operation:.review,body:input,key:nil)
        try sameContext()
        let report=try JSONDecoder().decode(CatalogReadReport<CatalogQuantityDependencies>.self,from:data)
        let time=try report.check(target,path:.dependencies)
        try report.impact.validate(target.item,unit:unit,at:time)
        return report.impact
    }
}
