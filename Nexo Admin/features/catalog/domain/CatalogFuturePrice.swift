import Foundation

struct CatalogFuturePriceInput: Equatable, Sendable {
    let expectedVersion: Int
    let newAmount: String
    let currency: String
    let effectiveAt: String

    static func stamp(_ date: Date) -> String {
        ISO8601DateFormatter().string(from: date)
    }
    static func instant(_ value: String) -> Date? {
        guard value.utf8.count == 20, let d = ISO8601DateFormatter().date(from: value), stamp(d) == value else { return nil }
        return d
    }
    static func make(item: AdminCatalogControlItem, amount: String, date: Date, now: Date = Date()) throws -> Self {
        try item.validate()
        let time = stamp(date)
        guard let at = instant(time), at > now, item.effectiveNow, item.version < Int.max,
              ["ACTIVE","PAUSED","OUT_OF_STOCK","DRAFT"].contains(item.status),
              !amount.unicodeScalars.contains(where:CharacterSet.controlCharacters.contains),
              let value = AdminCatalogPriceWire.inputAmount(amount),
              value != AdminCatalogPriceWire.amount(item.priceAmount) else { throw AdminCatalogPriceError.invalidProposal }
        return Self(expectedVersion: item.version, newAmount: value, currency: item.currency, effectiveAt: time)
    }
    var body: [String:String] {
        ["expectedVersion":String(expectedVersion),"newAmount":newAmount,"currency":currency,"effectiveAt":effectiveAt]
    }
}

struct CatalogFuturePrice: Codable, Sendable {
    enum Blocker: String, Codable, Sendable {
        case item = "ITEM_VALIDITY", branch = "BRANCH_VALIDITY", unit = "UNIT_VALIDITY", profile = "PROFILE_VALIDITY"
        var advice: String {
            switch self {
            case .item: return "El producto estará fuera de vigencia."
            case .branch: return "No habrá una sucursal vigente para la actividad del producto."
            case .unit: return "La unidad del catálogo estará fuera de vigencia."
            case .profile: return "La tarifa o el perfil fiscal estarán fuera de vigencia."
            }
        }
    }
    struct Impact: Codable, Sendable, Equatable {
        let organizationId: String
        let itemId: String
        let activityId: String
        let branchId: String?
        let expectedVersion: Int
        let status: String
        let oldAmount: String
        let newAmount: String
        let currency: String
        let effectiveAt: String
        let timeZone: String
        let branchCount: Int
        let catalogAffected: Bool
        let newSalesUsePrice: Bool
        let taxPackActive: Bool
        let stockCheck: String
        let historicalAmounts: String
        let stockChanges: Bool
        let blockers: [Blocker]
    }
    let schemaVersion: Int
    let actorMembershipId: String
    let asOf: String
    let state: String
    let impact: Impact
    let impactHash: String
    let readOnly: Bool
    let priceApplied: Bool
    let scheduleCreated: Bool
    let reviewToken: String?

    func validate(organization: String, membership: String, item: AdminCatalogControlItem,
                  input: CatalogFuturePriceInput, now: Date = Date()) throws {
        let x = impact
        try item.validate()
        guard schemaVersion == 1, readOnly, !priceApplied, !scheduleCreated,
              reviewToken.map({ state == "PROJECTED" && $0.utf8.count == 64 && AdminCatalogPriceWire.hash($0) }) ?? true,
              actorMembershipId == membership, !membership.isEmpty, AdminCatalogControlWire.id(membership),
              !organization.isEmpty, x.organizationId == organization, x.itemId == item.id,
              x.activityId == item.activityId, x.branchId == item.branchId,
              x.status == item.status, item.effectiveNow, x.expectedVersion == item.version, x.expectedVersion == input.expectedVersion,
              x.oldAmount == AdminCatalogPriceWire.amount(item.priceAmount), x.oldAmount != x.newAmount,
              x.newAmount == input.newAmount, AdminCatalogPriceWire.amount(x.newAmount) == x.newAmount,
              x.currency == input.currency, x.currency == item.currency,
              impactHash.utf8.count == 64, AdminCatalogPriceWire.hash(impactHash),
              x.effectiveAt == input.effectiveAt, TimeZone(identifier:x.timeZone) != nil,
              let check = CatalogFuturePriceInput.instant(asOf), let future = CatalogFuturePriceInput.instant(x.effectiveAt),
              abs(check.timeIntervalSince(now)) < 300, future > check, future > now else {
            throw AdminCatalogPriceError.invalidResponse
        }
        let date = String(x.effectiveAt.prefix(10))
        let expires = date < item.validFrom || item.validUntil.map { date >= $0 } == true
        let valid = x.blockers.isEmpty
        guard x.branchCount >= 0, x.branchId == nil || x.branchCount <= 1,
              Set(x.blockers).count == x.blockers.count, x.blockers.contains(.item) == expires,
              x.blockers.contains(.branch) == (x.branchCount == 0),
              state == (valid ? "PROJECTED" : "BLOCKED"), x.catalogAffected == valid,
              x.newSalesUsePrice == (valid && x.status == "ACTIVE" && x.taxPackActive),
              x.stockCheck == (item.type == "PRODUCT" ? "AT_SALE" : "NOT_TRACKED"),
              x.historicalAmounts == "UNCHANGED", !x.stockChanges else { throw AdminCatalogPriceError.invalidResponse }
    }
}

@MainActor protocol AdminFuturePriceRepository {
    func context(organizationId: String) throws -> String
    func projectPrice(organization: String, itemId: String, input: CatalogFuturePriceInput) async throws -> CatalogFuturePrice
}
