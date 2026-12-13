import Foundation

struct CountPresentation: Codable, Identifiable, Equatable, Sendable {
    let packagingId, conversionId, productId, code, factor: String
    let sourceId, sourceCode, targetId, targetCode, unitCode: String
    let version, sourceVersion, targetVersion, unitVersion, scale: Int
    let roundingMode, validFrom, validUntil: String
    var id: String { packagingId }
    var equation: String { "1 "+sourceCode+" = "+factor+" "+unitCode+" · v"+String(version) }
    func matches(_ b: PhysicalCountBalance) -> Bool {
        b.unitCode==unitCode && b.unitVersion==unitVersion && b.scale>=scale
    }
    func validate(product: String, at: Date, current: Bool) throws {
        let ids=[packagingId,conversionId,sourceId,targetId]
        let interval=try AdminCatalogQuantityWire.interval(validFrom,validUntil)
        guard productId==product,ids.allSatisfy(AdminCatalogQuantityWire.uuid),Set(ids).count==4,
              [version,sourceVersion,targetVersion,unitVersion].allSatisfy({$0>0}),
              AdminCatalogQuantityWire.matches(code,"^[A-Z][A-Z0-9_]{0,31}$"),
              AdminCatalogQuantityWire.matches(sourceCode,"^[A-Z0-9][A-Z0-9._-]{0,31}$"),
              AdminCatalogQuantityWire.matches(unitCode,"^[a-z][a-z0-9._-]{0,31}$"),
              targetCode==unitCode.uppercased(),targetCode != sourceCode,
              let value=CountWire.unsigned(factor,scale:scale),value>0,
              ["UNNECESSARY","HALF_UP","HALF_EVEN","DOWN","UP"].contains(roundingMode),
              !current || AdminCatalogQuantityWire.contains(interval,at)
        else { throw AdminCatalogControlError.invalidResponse }
    }
}

struct CountMeasurement: Codable, Equatable, Sendable {
    let packageCount: Int
    let presentation: CountPresentation
    var input: [String:String] {
        ["packageCount":String(packageCount),"packagingId":presentation.id,"conversionId":presentation.conversionId]
    }
    var total: String? {
        guard (1...999999).contains(packageCount), var factor=CountWire.unsigned(presentation.factor,scale:presentation.scale),
              factor>0 else { return nil }
        var packages=Decimal(packageCount)
        var result=Decimal.zero
        guard NSDecimalMultiply(&result,&factor,&packages,.plain) == .noError else { return nil }
        let text=NSDecimalNumber(decimal:result).stringValue
        return CountWire.unsigned(text,scale:presentation.scale)==result ? text : nil
    }
    func validate(product: String,balance: PhysicalCountBalance,amount: String,at: Date,current: Bool) throws {
        try presentation.validate(product:product,at:at,current:current)
        guard total==amount, !current || presentation.matches(balance) else { throw AdminCatalogControlError.invalidResponse }
    }
}
