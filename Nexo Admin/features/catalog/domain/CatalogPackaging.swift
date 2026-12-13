import Foundation

struct CatalogPackagingDraft: Equatable {
    var code=""
    var barcode=""
    var quantity=""
    var selection: String?
    var start=Date().addingTimeInterval(86400)
    var end=Date().addingTimeInterval(86400*365)

    static func valid(code: String,barcode: String,quantity: String) -> Bool {
        AdminCatalogQuantityWire.matches(code,"^[A-Z][A-Z0-9_]{0,31}$") &&
        (barcode.isEmpty || AdminCatalogQuantityWire.matches(barcode,"^[0-9]{8,14}$")) &&
        AdminCatalogQuantityWire.matches(quantity,"^(0|[1-9][0-9]{0,17})(\\.[0-9]{1,12})?$") &&
        AdminCatalogQuantityWire.decimal(quantity) != nil
    }

    func input(_ item: AdminCatalogControlItem,unit: AdminCatalogQuantityUnit,now: Date=Date()) throws -> [String:String] {
        try item.validate()
        try unit.validate(asOf:now)
        let amount=quantity.replacingOccurrences(of:",",with:".")
        let from=CatalogFuturePriceInput.stamp(start), until=CatalogFuturePriceInput.stamp(end)
        guard item.status=="ACTIVE", item.effectiveNow, item.unitCode != nil,
              ["PRODUCT","PART","KIT"].contains(item.type), unit.category=="PACKAGING",
              unit.id==selection, unit.effectiveNow, unit.decimalScale==0,
              Self.valid(code:code,barcode:barcode,quantity:amount),
              let a=CatalogFuturePriceInput.instant(from), let b=CatalogFuturePriceInput.instant(until),
              now<a, a<b, b.timeIntervalSince(now)<=3660*86400,
              unit.validUntil.map({ (AdminCatalogControlWire.timestamp($0) ?? .distantPast)>=b }) ?? true
        else { throw AdminCatalogControlError.invalidResponse }
        return ["expectedVersion":String(item.version),"code":code,"barcode":barcode,"packagingUnitId":unit.id,
                "containedQuantity":amount,"validFrom":from,"validUntil":until]
    }
}

struct CatalogPackaging: CatalogPolicyImpact {
    static let path=CatalogPolicyPath.packaging
    static let confirmation="DEFINE_PACKAGING"
    static let minimumReason=8

    struct Unit: Codable, Equatable, Sendable {
        let id: String
        let code: String
        let category: String
        let version: Int
        let decimalScale: Int
        var valid: Bool {
            AdminCatalogQuantityWire.uuid(id) && AdminCatalogQuantityWire.matches(code,"^[A-Z0-9][A-Z0-9._-]{0,31}$") &&
            ["COUNT","VOLUME","LENGTH","MASS","AREA","TIME","PACKAGING","APPROVED_CUSTOM"].contains(category) &&
            version>0 && (0...12).contains(decimalScale)
        }
        func matches(_ unit: AdminCatalogQuantityUnit) -> Bool {
            id==unit.id && code==unit.code && category==unit.category && version==unit.version && decimalScale==unit.decimalScale
        }
    }
    struct Base: Codable, Equatable, Sendable {
        let id: String
        let code: String
        let type: String
        let version: Int
        let decimalScale: Int
        let allowsDecimal: Bool
    }
    struct Outcome: Codable, Equatable, Sendable {
        let appliedAt: String
        let productVersion: Int
        let code: String
        let packageVersion: Int
        let configurationApplied: Bool
        let historicalAmounts: String
        let revisionId: String
        let packagingId: String
        let conversionId: String
        let snapshotId: String
        let commandId: String
        let definitionAuditId: String
        let definitionHash: String
    }
    enum Blocker: String, Codable, Sendable {
        case commercial="COMMERCIAL_UNIT", operational="OPERATIONAL_UNIT", packaging="PACKAGING_UNIT"
        case dimension="DIMENSION", precision="PRECISION", stock="STOCK_UNIT", overlap="OVERLAP", rule="RULE_VERSION"
        var advice: String {
            switch self {
            case .commercial: return "La unidad comercial debe cubrir todo el periodo."
            case .operational: return "Se necesita una sola unidad operativa vigente con el código de la unidad comercial."
            case .packaging: return "Elige una presentación vigente con cantidades enteras y una versión inequívoca."
            case .dimension: return "Las unidades representan magnitudes diferentes."
            case .precision: return "La cantidad exigiría redondear. Revisa los decimales de ambas unidades."
            case .stock: return "Hay registros de inventario en otra unidad."
            case .overlap: return "Hay otra presentación o conversión en esas fechas."
            case .rule: return "Esa versión de conversión ya existe. Revisa el código de la presentación anterior."
            }
        }
    }
    let itemId, itemType, activityId: String
    let branchId: String?
    let expectedVersion, previousVersion, packageVersion: Int
    let code, containedQuantity, barcode, validFrom, validUntil: String
    let catalogUnit: Base?
    let packagingUnit: Unit
    let containedUnit: Unit?
    let stockReferences, saleReferences, purchaseReferences, otherDocuments, conversionReferences: Int
    let stockChanges, automaticConversion: Bool
    let historicalAmounts: String
    let blockers: [Blocker]
    var allowed: Bool { blockers.isEmpty }
    var input: [String:String] {
        ["expectedVersion":String(expectedVersion),"code":code,"barcode":barcode,"containedQuantity":containedQuantity,
         "packagingUnitId":packagingUnit.id,"validFrom":validFrom,"validUntil":validUntil]
    }
    var equation: String { "1 "+packagingUnit.code+" = "+containedQuantity+" "+(containedUnit?.code ?? "sin unidad compatible") }

    func validate(item: AdminCatalogControlItem?,at date: Date) throws {
        let invalid=AdminCatalogControlError.invalidResponse
        guard AdminCatalogControlWire.id(itemId), AdminCatalogControlWire.id(activityId), branchId.map(AdminCatalogControlWire.id) ?? true,
              ["PRODUCT","PART","KIT"].contains(itemType), expectedVersion>0, expectedVersion<Int.max,
              (0...999999999).contains(previousVersion), packageVersion==previousVersion+1,
              CatalogPackagingDraft.valid(code:code,barcode:barcode,quantity:containedQuantity),
              let amount=AdminCatalogQuantityWire.decimal(containedQuantity),
              let a=CatalogFuturePriceInput.instant(validFrom), let b=CatalogFuturePriceInput.instant(validUntil),
              date<a, a<b, b.timeIntervalSince(date)<=3660*86400,
              historicalAmounts=="UNCHANGED", !stockChanges, !automaticConversion,
              [stockReferences,saleReferences,purchaseReferences,otherDocuments,conversionReferences].allSatisfy({$0>=0}),
              Set(blockers).count==blockers.count, !blockers.contains(.stock) || stockReferences>0,
              packagingUnit.valid, packagingUnit.category=="PACKAGING",
              packagingUnit.decimalScale==0 || blockers.contains(.packaging),
              (catalogUnit==nil)==blockers.contains(.commercial),
              containedUnit?.valid ?? blockers.contains(.operational) else { throw invalid }
        if let item {
            guard item.id==itemId, item.type==itemType, item.activityId==activityId, item.branchId==branchId,
                  item.version==expectedVersion, item.status=="ACTIVE", item.effectiveNow,
                  catalogUnit==nil || item.unitCode==catalogUnit?.code else { throw invalid }
        }
        if let base=catalogUnit {
            guard AdminCatalogControlWire.id(base.id), CatalogProductUnit.codeIsValid(base.code), base.version>0,
                  (0...12).contains(base.decimalScale) else { throw invalid }
            if let target=containedUnit {
                let types=["COUNT":"COUNT","WEIGHT":"MASS","LENGTH":"LENGTH","VOLUME":"VOLUME"]
                let fraction=amount.split(separator:".").dropFirst().first?.count ?? 0
                let fits=fraction<=target.decimalScale && fraction<=base.decimalScale && (base.allowsDecimal || fraction==0)
                guard target.code==base.code.uppercased(),
                      (types[base.type] != target.category || target.id==packagingUnit.id)==blockers.contains(.dimension),
                      fits != blockers.contains(.precision) else { throw invalid }
            }
        } else if containedUnit != nil { throw invalid }
    }

    func validate(outcome x: Outcome) throws -> Date {
        let refs=[x.revisionId,x.packagingId,x.conversionId,x.snapshotId,x.commandId,x.definitionAuditId]
        guard x.productVersion==expectedVersion, x.code==code, x.packageVersion==packageVersion,
              x.configurationApplied, x.historicalAmounts=="UNCHANGED",
              refs.allSatisfy(AdminCatalogQuantityWire.uuid), Set(refs).count==refs.count,
              x.definitionHash.utf8.count==64, AdminCatalogPriceWire.hash(x.definitionHash),
              let at=AdminCatalogControlWire.timestamp(x.appliedAt) else { throw AdminCatalogControlError.invalidResponse }
        return at
    }
}


struct CatalogPackagingDirectory {
    var units=[AdminCatalogQuantityUnit]()
    var latest=[String:AdminCatalogPackagingLevel]()

    @MainActor static func load(_ target: CatalogPolicyTarget,from repository: any AdminCatalogQuantityRepository) async throws -> Self {
        let org=target.organization
        var result=Self()
        for mode: AdminCatalogQuantityMode in [.units,.packaging(target.id)] {
            var cursor: String?
            var product: AdminCatalogQuantityProduct?
            repeat {
                guard !Task.isCancelled, try repository.context(organizationId:org)==target.session else {
                    throw AdminCatalogControlError.contextChanged
                }
                let page=try await repository.read(organizationId:org,mode:mode,query:"",after:cursor)
                try page.validate(organization:org,mode:mode,after:cursor)
                guard !Task.isCancelled, try repository.context(organizationId:org)==target.session,
                      page.actorMembershipId==target.membership else { throw AdminCatalogControlError.contextChanged }
                if let item=page.product {
                    guard item.version==target.item.version, item.status==target.item.status, item.catalogUnit?.code==target.item.unitCode,
                          product==nil || product==item else { throw AdminCatalogControlError.invalidResponse }
                    product=item
                }
                result.units+=page.units.filter { $0.effectiveNow && $0.category=="PACKAGING" && $0.decimalScale==0 }
                for package in page.packaging {
                    if (result.latest[package.code]?.version ?? 0)<package.version { result.latest[package.code]=package }
                }
                cursor=page.nextCursor
            } while cursor != nil
        }
        result.units.sort { ($0.code,$0.version)<($1.code,$1.version) }
        return result
    }
}
