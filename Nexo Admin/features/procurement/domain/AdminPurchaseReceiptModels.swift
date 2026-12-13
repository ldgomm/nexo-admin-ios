//
//  AdminPurchaseReceiptModels.swift
//  Nexo Admin
//
//  Created by José Ruiz on 29/7/26.
//
//  27R.N.4 — Read-only receipt and canonical inventory-effect review domain.
//

import Foundation

enum AdminPurchaseReceiptStatus: String, CaseIterable, Identifiable, Sendable {
    case draft = "DRAFT"
    case confirming = "CONFIRMING"
    case confirmed = "CONFIRMED"
    case cancelled = "CANCELLED"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .draft: return "Borrador"
        case .confirming: return "Confirmando"
        case .confirmed: return "Confirmada"
        case .cancelled: return "Cancelada"
        }
    }

    var systemImage: String {
        switch self {
        case .draft: return "doc.badge.ellipsis"
        case .confirming: return "clock.arrow.circlepath"
        case .confirmed: return "checkmark.circle.fill"
        case .cancelled: return "xmark.octagon.fill"
        }
    }
}

enum AdminPurchaseReceiptStatusFilter: String, CaseIterable, Identifiable, Sendable {
    case all = "ALL"
    case draft = "DRAFT"
    case confirming = "CONFIRMING"
    case confirmed = "CONFIRMED"
    case cancelled = "CANCELLED"

    var id: String { rawValue }
    var apiValue: String? { self == .all ? nil : rawValue }

    var title: String {
        guard self != .all, let status = AdminPurchaseReceiptStatus(rawValue: rawValue) else {
            return "Todos"
        }
        return status.title
    }
}

enum AdminPurchaseReceiptEffectStatus: String, Sendable {
    case notApplicable = "NOT_APPLICABLE"
    case unverifiable = "UNVERIFIABLE"
    case pending = "PENDING"
    case quantityReconciled = "QUANTITY_RECONCILED"

    var title: String {
        switch self {
        case .notApplicable: return "Sin efecto aplicable"
        case .unverifiable: return "Revisión requerida"
        case .pending: return "Pendiente"
        case .quantityReconciled: return "Cantidad conciliada"
        }
    }
}

enum AdminPurchaseReceiptQuantityReconciliationStatus: String, Sendable {
    case noEffectExpected = "NO_EFFECT_EXPECTED"
    case pending = "PENDING"
    case reviewRequired = "REVIEW_REQUIRED"
    case quantityReconciled = "QUANTITY_RECONCILED"

    var title: String {
        switch self {
        case .noEffectExpected: return "Sin efecto esperado"
        case .pending: return "Efecto pendiente"
        case .reviewRequired: return "Revisión requerida"
        case .quantityReconciled: return "Cantidad conciliada"
        }
    }
}

enum AdminPurchaseReceiptValueStatus: String, Sendable {
    case redacted = "REDACTED"
    case notApplicable = "NOT_APPLICABLE"
    case notRecorded = "NOT_RECORDED"
    case pending = "PENDING"
    case valueReconciled = "VALUE_RECONCILED"
    case unverifiable = "UNVERIFIABLE"

    var title: String {
        switch self {
        case .redacted: return "Valor restringido"
        case .notApplicable: return "Valor no aplicable"
        case .notRecorded: return "Valor no registrado"
        case .pending: return "Valor pendiente"
        case .valueReconciled: return "Valor y moneda conciliados"
        case .unverifiable: return "Valor no verificable"
        }
    }
}

enum AdminPurchaseReceiptReconciliationScope: String, Sendable {
    case quantityValueReconciled = "QUANTITY_VALUE_RECONCILED"
    case quantityReconciled = "QUANTITY_RECONCILED"
    case none = "NONE"

    var title: String {
        switch self {
        case .quantityValueReconciled: return "Cantidad, valor y moneda conciliados"
        case .quantityReconciled: return "Solo cantidad conciliada"
        case .none: return "Sin conciliación"
        }
    }
}

struct AdminPurchaseTrackedUnit: Equatable, Sendable {
    let trackingType: String
    let trackingValue: String
    let notes: String?
}

/// Receipt lines retain the item name, SKU and unit. Only a linked order can supply its historical tax profile.
struct AdminReceiptItemSnapshot: Decodable, Equatable, Sendable {
    let catalogItemId: String
    let localName: String
    let sku: String?
    let unitCode: String
    let taxProfileId: String?
    let taxProfileVersion: Int64?
}

struct AdminPurchaseReceiptLine: Identifiable, Equatable, Sendable {
    let id: String
    let purchaseOrderLineId: String?
    let kind: AdminPurchaseLineKind
    let catalogItemId: String?
    let itemSnapshot: AdminReceiptItemSnapshot?
    let receivedQuantity: AdminPurchaseQuantity
    let acceptedQuantity: Decimal
    let rejectedQuantity: Decimal
    let unitCode: String
    let unitCost: AdminProcurementMoney?
    let warehouseId: String
    let trackedUnits: [AdminPurchaseTrackedUnit]
    let inventoryMovementId: String?
    let notes: String?

    var acceptedQuantityFormatted: String {
        formatted(acceptedQuantity)
    }

    var rejectedQuantityFormatted: String {
        formatted(rejectedQuantity)
    }

    private func formatted(_ value: Decimal) -> String {
        AdminPurchaseQuantity(
            value: value,
            unitCode: unitCode,
            allowsDecimal: receivedQuantity.allowsDecimal
        ).formatted
    }
}

struct AdminPurchaseReceipt: Identifiable, Equatable, Sendable {
    let id: String
    let branchId: String
    let supplierId: String
    let purchaseOrderId: String?
    let receiptNumber: String
    let status: AdminPurchaseReceiptStatus
    let warehouseId: String
    let receivedAt: String
    let lines: [AdminPurchaseReceiptLine]
    let inventoryMovementIds: [String]
    let attachmentIds: [String]
    let notes: String?
    let createdAt: String
    let createdBy: String
    let updatedAt: String
    let updatedBy: String
    let confirmedAt: String?
    let confirmedBy: String?
    let cancelledAt: String?
    let cancelledBy: String?
    let cancellationReason: String?
    let version: Int64

    var orderTolerance: ReceiptOrderTolerance? = nil

    var highLevelEffectTitle: String {
        switch status {
        case .draft, .cancelled: return "Sin efecto de inventario"
        case .confirming: return "Efecto pendiente"
        case .confirmed:
            return inventoryMovementIds.isEmpty ? "Revisión de efecto requerida" : "Con evidencia de inventario"
        }
    }
}

struct AdminPurchaseReceiptPage: Equatable, Sendable {
    let receipts: [AdminPurchaseReceipt]
    let nextCursor: String?
    let hasMore: Bool
}

struct AdminPurchaseReceiptEnvelope: Equatable, Sendable {
    let receipt: AdminPurchaseReceipt
    let requestId: String?
    let idempotencyReplayed: Bool?
}

struct AdminPurchaseReceiptListQuery: Equatable, Sendable {
    let branchId: String?
    let supplierId: String?
    let purchaseOrderId: String?
    let status: AdminPurchaseReceiptStatusFilter
    let receivedFrom: String?
    let receivedTo: String?
    let limit: Int
    let cursor: String?
}

struct AdminPurchaseReceiptInventoryEffectLine: Identifiable, Equatable, Sendable {
    var id: String { receiptLineId }

    let receiptLineId: String
    let kind: AdminPurchaseLineKind
    let catalogItemId: String?
    let receiptAcceptedQuantity: AdminPurchaseQuantity
    let warehouseId: String
    let inventoryMovementId: String?
    let effectStatus: AdminPurchaseReceiptEffectStatus
    let movementType: String?
    let direction: String?
    let movementQuantity: AdminPurchaseQuantity?
    let quantityBefore: Decimal?
    let quantityAfter: Decimal?
    let sourceType: String?
    let sourceId: String?
    let sourceLineId: String?
    let occurredAt: String?
    let createdBy: String?
    let unitCost: AdminProcurementMoney?
    let totalCost: AdminProcurementMoney?
    let valueStatus: AdminPurchaseReceiptValueStatus
}

struct AdminPurchaseReceiptInventoryEffects: Equatable, Sendable {
    let receiptId: String
    let receiptNumber: String
    let receiptStatus: AdminPurchaseReceiptStatus
    let branchId: String
    let supplierId: String
    let purchaseOrderId: String?
    let warehouseId: String
    let quantityStatus: AdminPurchaseReceiptQuantityReconciliationStatus
    let valueStatus: AdminPurchaseReceiptValueStatus
    let costsVisible: Bool
    let limitations: [String]
    let lines: [AdminPurchaseReceiptInventoryEffectLine]
    let requestId: String?

    func corresponds(to receipt: AdminPurchaseReceipt) -> Bool {
        guard receipt.id == receiptId, receipt.receiptNumber == receiptNumber, receipt.status == receiptStatus,
              receipt.branchId == branchId, receipt.supplierId == supplierId, receipt.purchaseOrderId == purchaseOrderId,
              receipt.warehouseId == warehouseId, !lines.isEmpty, lines.count == receipt.lines.count,
              Set(lines.map(\.receiptLineId)).count == lines.count, Set(receipt.lines.map(\.id)).count == receipt.lines.count else { return false }
        let rows = Dictionary(uniqueKeysWithValues: receipt.lines.map { ($0.id,$0) })
        return lines.allSatisfy { effect in
            guard let row = rows[effect.receiptLineId], row.kind == effect.kind, row.catalogItemId == effect.catalogItemId,
                  row.warehouseId == effect.warehouseId, row.acceptedQuantity == effect.receiptAcceptedQuantity.value,
                  row.unitCode == effect.receiptAcceptedQuantity.unitCode else { return false }
            if effect.effectStatus == .unverifiable { return true }
            return row.inventoryMovementId == effect.inventoryMovementId
        }
    }

    var reconciliationScope: AdminPurchaseReceiptReconciliationScope {
        switch (quantityStatus, valueStatus) {
        case (.quantityReconciled, .valueReconciled):
            return .quantityValueReconciled
        case (.quantityReconciled, _):
            return .quantityReconciled
        default:
            return .none
        }
    }

    var movementValueOrCurrencyNotRecorded: Bool {
        limitations.contains("MOVEMENT_VALUE_OR_CURRENCY_NOT_RECORDED")
    }

    var trackedUnitEffectIsOutsideContract: Bool {
        limitations.contains("TRACKED_UNIT_EFFECT_NOT_RECONCILED_BY_THIS_CONTRACT")
    }
}

enum AdminPurchaseReceiptAccess {
    static func canView(_ permissions: Set<String>) -> Bool {
        permissions.contains("business.full_access") || PermissionSet(permissions).can(PermissionCatalog.purchaseReceiptsView)
    }

    static func canViewInventoryEffects(_ permissions: Set<String>) -> Bool {
        let permissionSet = PermissionSet(permissions)
        return permissions.contains("business.full_access") || (permissionSet.can(PermissionCatalog.purchaseReceiptsView)
            && permissionSet.can(PermissionCatalog.inventoryView))
    }

    static func canViewCosts(_ permissions: Set<String>) -> Bool {
        permissions.contains("business.full_access") || PermissionSet(permissions).can(PermissionCatalog.purchaseOrdersCostView)
    }

    static func canViewAudit(_ permissions: Set<String>) -> Bool {
        permissions.contains("business.full_access") || PermissionSet(permissions).can(PermissionCatalog.procurementAuditView)
    }
}

/// Keep the typed fraction intact when converting a local offset to the server's UTC filter.
struct AdminReceiptFilterInstant {
    let wire: String
    let sortKey: String

    init?(_ input: String) {
        let pattern = #"^([0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2})(?:\.([0-9]{1,9}))?(Z|[+-][0-9]{2}:[0-9]{2})\z"#
        guard input.utf8.count <= 35, let expression = try? NSRegularExpression(pattern: pattern),
              let match = expression.firstMatch(in:input,range:NSRange(input.startIndex...,in:input)),
              let dateRange = Range(match.range(at:1),in:input), let zoneRange = Range(match.range(at:3),in:input) else { return nil }
        let stamp = String(input[dateRange])
        let fraction = Range(match.range(at:2),in:input).map { String(input[$0]) } ?? ""
        let zone = String(input[zoneRange])
        var offset = 0
        if zone != "Z" {
            guard let hours = Int(zone.dropFirst().prefix(2)), let minutes = Int(zone.suffix(2)),
                  hours <= 18, minutes < 60, hours < 18 || minutes == 0 else { return nil }
            offset = (hours * 3600 + minutes * 60) * (zone.hasPrefix("-") ? -1 : 1)
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier:"en_US_POSIX")
        formatter.calendar = Calendar(identifier:.gregorian)
        formatter.timeZone = TimeZone(secondsFromGMT:0)
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        formatter.isLenient = false
        guard !stamp.hasPrefix("0000"), let civil = formatter.date(from:stamp), formatter.string(from:civil) == stamp else { return nil }
        let utc = formatter.string(from:civil.addingTimeInterval(TimeInterval(-offset)))
        guard utc.count == 19 else { return nil }
        wire = utc + (fraction.isEmpty ? "" : "." + fraction) + "Z"
        sortKey = utc + "." + fraction + String(repeating:"0", count:9-fraction.count)
    }
}
