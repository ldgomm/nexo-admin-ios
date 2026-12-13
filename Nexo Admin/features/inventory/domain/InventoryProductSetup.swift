import Foundation

struct SetupStockProduct: Codable, Equatable, Sendable {
    let itemId: String
    let expectedVersion: Int
    let name, itemType, sourceType, activityId, status: String
    let unitCode, unitName: String?
    let unitVersion, scale: Int

    func validate(_ item: AdminCatalogControlItem?, ready: Bool) throws {
        guard AdminCatalogControlWire.id(itemId), expectedVersion>0, !name.isEmpty, name.count<=256,
              AdminCatalogControlWire.id(activityId), (0...12).contains(scale),
              ["IMPORTED","MANUAL","SEED","ADOPTED"].contains(sourceType)
        else { throw AdminCatalogControlError.invalidResponse }
        if ready {
            guard status=="ACTIVE", itemType=="PRODUCT", unitCode?.isEmpty==false, unitName?.isEmpty==false, unitVersion>0
            else { throw AdminCatalogControlError.invalidResponse }
        }
        if let item {
            guard item.id==itemId, item.name==name, item.type==itemType, item.sourceType==sourceType,
                  item.version==expectedVersion, item.status==status, item.activityId==activityId,
                  !ready || (item.effectiveNow && item.unitCode==unitCode)
            else { throw AdminCatalogControlError.invalidResponse }
        }
    }
}

struct SetupStockWarehouse: Codable, Equatable, Identifiable, Sendable {
    let id, name: String
    let version: Int
    let branchId, branchName: String
    let branchDefault: Bool

    func validate(_ branch: String?) throws {
        guard AdminCatalogControlWire.id(id), AdminCatalogControlWire.id(branchId), version>0,
              !name.isEmpty, !branchName.isEmpty, branch==nil || branchId==branch
        else { throw AdminCatalogControlError.invalidResponse }
    }
}

struct InventorySetupPage: Codable, Sendable {
    enum Block: String, Codable, Sendable {
        case configured="CONFIGURED", unit="UNIT", provenance="PROVENANCE", trace="TRACEABILITY", inactive="INACTIVE"
        var description: String {
            switch self {
            case .configured: return "El producto ya tiene una política o una ficha de inventario. Consulta sus saldos y movimientos en Inventario."
            case .inactive: return "Se requiere un producto físico vigente y activo."
            case .unit: return "Revisa la unidad del catálogo y su vigencia antes de configurar inventario."
            case .provenance: return "Revisa la plantilla, la categoría y la familia del producto."
            case .trace: return "Este producto necesita identificar variantes, lotes o series."
            }
        }
    }
    let itemId: String
    let product: SetupStockProduct
    let blocked: Block?
    let after: String
    let warehouses: [SetupStockWarehouse]
    let next: String?

    func validate(item: AdminCatalogControlItem,cursor: String) throws {
        try item.validate()
        try product.validate(item,ready:blocked==nil)
        guard itemId==item.id, after==cursor, after.isEmpty || AdminCatalogControlWire.id(after),
              warehouses.count<=20, blocked==nil || (warehouses.isEmpty && next==nil && after.isEmpty),
              next==nil || (warehouses.count==20 && next==warehouses.last?.id)
        else { throw AdminCatalogControlError.invalidResponse }
        var anchor=after
        for row in warehouses {
            try row.validate(item.branchId)
            guard row.id>anchor else { throw AdminCatalogControlError.invalidResponse }
            anchor=row.id
        }
    }
}

struct InventoryProductSetup: CatalogPolicyImpact {
    static let path = CatalogPolicyPath.inventorySetup
    static let confirmation="ENABLE_EMPTY_STOCK"
    enum Valuation: String, Codable, Sendable, CaseIterable {
        case average="AVERAGE_COST_LIGHT", last="LAST_COST", manual="MANUAL_REFERENCE"
        var title: String {
            switch self {
            case .average: return "Costo promedio"
            case .last: return "Último costo"
            case .manual: return "Referencia manual"
            }
        }
    }
    struct Outcome: Codable, Equatable, Sendable {
        let policyId, balanceId, revisionId: String
        let policyVersion, balanceVersion: Int
        let appliedAt, available, stockStatus: String
        let movementCreated, saleAllowed: Bool
    }
    let itemId: String
    let product: SetupStockProduct
    let warehouse: SetupStockWarehouse
    let threshold: String
    let valuation: Valuation
    let tracking, allowNegative, blockInsufficient: Bool
    let stockStatus, initialQuantity: String
    let createsMovement, changesExistingBalance: Bool
    var allowed: Bool { true }

    static func fields(_ product: SetupStockProduct,_ warehouse: SetupStockWarehouse,
                       _ valuation: Valuation,_ threshold: String) -> [String:String] {
        ["expectedVersion":String(product.expectedVersion),"warehouseId":warehouse.id,"warehouseVersion":String(warehouse.version),
         "unitVersion":String(product.unitVersion),"valuation":valuation.rawValue,"threshold":threshold]
    }
    var input: [String:String] { Self.fields(product,warehouse,valuation,threshold) }

    func validate(item: AdminCatalogControlItem?,at: Date) throws {
        try product.validate(item,ready:true)
        try warehouse.validate(item?.branchId)
        guard itemId==product.itemId, CountWire.unsigned(threshold,scale:product.scale) != nil,
              stockStatus=="OUT_OF_STOCK", initialQuantity=="0", tracking, blockInsufficient,
              !allowNegative, !createsMovement, !changesExistingBalance
        else { throw AdminCatalogControlError.invalidResponse }
    }
    func validate(outcome: Outcome) throws -> Date {
        let ids=Set([outcome.policyId,outcome.balanceId,outcome.revisionId])
        guard ids.count==3, ids.allSatisfy(AdminCatalogQuantityWire.uuid),
              outcome.policyVersion==1, outcome.balanceVersion==1, outcome.available=="0", outcome.stockStatus=="OUT_OF_STOCK",
              !outcome.movementCreated, !outcome.saleAllowed, let date=AdminCatalogControlWire.timestamp(outcome.appliedAt)
        else { throw AdminCatalogControlError.invalidResponse }
        return date
    }
}
