//
//  AdminCatalogModels.swift
//  Nexo Admin
//
//  Created by José Ruiz on 21/5/26.
//

import Foundation

struct AdminCatalogMoney: Equatable, Sendable {
    let amount: Decimal
    let currency: String

    init(amount: Decimal, currency: String = "USD") {
        self.amount = amount
        self.currency = currency
    }

    static let zero = AdminCatalogMoney(amount: 0)

    var formatted: String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = currency
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 2
        return formatter.string(from: NSDecimalNumber(decimal: amount)) ?? "\(currency) \(amount)"
    }
}

struct AdminCatalogIdentifier: Identifiable, Equatable, Sendable {
    let id: String
    let type: String
    let value: String
    let normalizedValue: String
    let scope: String
    let status: String
    let source: String
    let isPrimary: Bool

    init(
        type: String,
        value: String,
        normalizedValue: String? = nil,
        scope: String = "ORGANIZATION",
        status: String = "ACTIVE",
        source: String = "ORGANIZATION",
        isPrimary: Bool = false
    ) {
        self.id = "\(type.lowercased())_\(value.lowercased())"
        self.type = type
        self.value = value
        self.normalizedValue = normalizedValue ?? value
        self.scope = scope
        self.status = status
        self.source = source
        self.isPrimary = isPrimary
    }
}

struct AdminCatalogMediaAsset: Identifiable, Equatable, Sendable {
    let id: String
    let ownerKind: String
    let url: String
    let mimeType: String
    let status: String
    let isPrimary: Bool
    let sortOrder: Int
    let type: String?
    let role: String?
    let storageProvider: String?
    let bucket: String?
    let objectPath: String?
    let publicUrl: String?
    let signedUrlRequired: Bool?
    let sizeBytes: Int?
    let checksumSha256: String?
    let width: Int?
    let height: Int?
    let altText: String?
}

struct AdminCatalogRelatedItem: Identifiable, Equatable, Sendable {
    let id: String
    let targetItemId: String?
    let relatedItemId: String?
    let relationType: String?
    let priority: Int?
    let type: String?
    let reason: String?
    let sortOrder: Int?
    let status: String?
}

struct AdminCatalogBundleComponent: Equatable, Sendable {
    let catalogItemId: String
    let quantity: String?
    let required: Bool?
    let displayNameOverride: String?
}

struct AdminCatalogPriceListEntry: Equatable, Sendable {
    let priceListId: String?
    let label: String?
    let price: AdminCatalogMoney?
    let kind: String?
    let active: Bool?
}

struct AdminCatalogPromotionEligibility: Equatable, Sendable {
    let eligibleForPromotions: Bool?
    let eligibleForCoupons: Bool?
    let eligibleForBundleOffers: Bool?
    let promotionTags: [String]
}

struct AdminCatalogDiscountPolicy: Equatable, Sendable {
    let discountAllowed: Bool?
    let requiresManagerApproval: Bool?
    let maxManualDiscountPercent: String?
}

struct AdminCatalogBundleDefinition: Equatable, Sendable {
    let kind: String?
    let components: [AdminCatalogBundleComponent]
    let pricingMode: String?
    let inventoryMode: String?
    let isOperationallyReady: Bool?
}

struct AdminCatalogMetadataSnapshot: Equatable, Sendable {
    let rawKeys: [String]
    let priceListEntries: [AdminCatalogPriceListEntry]
    let promotionEligibility: AdminCatalogPromotionEligibility?
    let discountPolicy: AdminCatalogDiscountPolicy?
    let tags: [String]
    let publicTitle: String?
    let publicDescription: String?
    let searchKeywords: [String]
    let isFeatured: Bool?
    let isNewArrival: Bool?
    let isBestSeller: Bool?
    let isPubliclyVisible: Bool?

    init(
        rawKeys: [String] = [],
        priceListEntries: [AdminCatalogPriceListEntry] = [],
        promotionEligibility: AdminCatalogPromotionEligibility? = nil,
        discountPolicy: AdminCatalogDiscountPolicy? = nil,
        tags: [String] = [],
        publicTitle: String? = nil,
        publicDescription: String? = nil,
        searchKeywords: [String] = [],
        isFeatured: Bool? = nil,
        isNewArrival: Bool? = nil,
        isBestSeller: Bool? = nil,
        isPubliclyVisible: Bool? = nil
    ) {
        self.rawKeys = rawKeys
        self.priceListEntries = priceListEntries
        self.promotionEligibility = promotionEligibility
        self.discountPolicy = discountPolicy
        self.tags = tags
        self.publicTitle = publicTitle
        self.publicDescription = publicDescription
        self.searchKeywords = searchKeywords
        self.isFeatured = isFeatured
        self.isNewArrival = isNewArrival
        self.isBestSeller = isBestSeller
        self.isPubliclyVisible = isPubliclyVisible
    }

    static let empty = AdminCatalogMetadataSnapshot(rawKeys: [])
    var hasContent: Bool {
        !rawKeys.isEmpty || !priceListEntries.isEmpty || promotionEligibility != nil || discountPolicy != nil ||
        !tags.isEmpty || publicTitle != nil || publicDescription != nil || !searchKeywords.isEmpty ||
        isFeatured != nil || isNewArrival != nil || isBestSeller != nil || isPubliclyVisible != nil
    }
}

struct AdminCatalogMasterTemplate: Identifiable, Equatable, Sendable {
    let id: String
    let globalCatalogId: String
    let canonicalName: String
    let normalizedName: String
    let type: String
    let status: String
    let productFamilyId: String?
    let variantAttributes: [String: String]
    let identifiers: [AdminCatalogIdentifier]
    let attributes: [String: String]
    let media: [AdminCatalogMediaAsset]

    var primaryIdentifier: String? {
        identifiers.first(where: { $0.isPrimary })?.value ?? identifiers.first?.value
    }
}

struct AdminCatalogLocalItem: Identifiable, Equatable, Sendable {
    let id: String
    let organizationId: String
    let branchId: String?
    let activityId: String
    let templateId: String?
    let globalCatalogId: String?
    let sourceType: String?
    let localName: String
    let displayName: String?
    let shortDescription: String?
    let description: String?
    let publicDescription: String?
    let searchableText: String
    let type: String
    let status: String
    let localPrice: AdminCatalogMoney
    let compareAtPrice: AdminCatalogMoney?
    let cost: AdminCatalogMoney?
    let taxProfileId: String
    let publicDiscoveryStatus: String
    let brandId: String?
    let categoryId: String?
    let unitId: String?
    let productFamilyId: String?
    let parentProductId: String?
    let variantAttributes: [String: String]
    let identifiers: [AdminCatalogIdentifier]
    let attributes: [String: String]
    let media: [AdminCatalogMediaAsset]
    let alternateCodes: [String]
    let tags: [String]
    let relatedItems: [AdminCatalogRelatedItem]
    let bundle: AdminCatalogBundleDefinition?
    let pricingMetadata: AdminCatalogMetadataSnapshot
    let commercialMetadata: AdminCatalogMetadataSnapshot
    let readinessWarnings: [String]
    let canSell: Bool?
    let effectiveStatus: String?

    init(
        id: String,
        organizationId: String,
        branchId: String?,
        activityId: String,
        templateId: String?,
        globalCatalogId: String?,
        sourceType: String? = nil,
        localName: String,
        displayName: String? = nil,
        shortDescription: String? = nil,
        description: String? = nil,
        publicDescription: String? = nil,
        searchableText: String,
        type: String,
        status: String,
        localPrice: AdminCatalogMoney,
        compareAtPrice: AdminCatalogMoney? = nil,
        cost: AdminCatalogMoney? = nil,
        taxProfileId: String,
        publicDiscoveryStatus: String,
        brandId: String? = nil,
        categoryId: String? = nil,
        unitId: String? = nil,
        productFamilyId: String?,
        parentProductId: String? = nil,
        variantAttributes: [String: String],
        identifiers: [AdminCatalogIdentifier],
        attributes: [String: String],
        media: [AdminCatalogMediaAsset],
        alternateCodes: [String] = [],
        tags: [String] = [],
        relatedItems: [AdminCatalogRelatedItem] = [],
        bundle: AdminCatalogBundleDefinition? = nil,
        pricingMetadata: AdminCatalogMetadataSnapshot = .empty,
        commercialMetadata: AdminCatalogMetadataSnapshot = .empty,
        readinessWarnings: [String] = [],
        canSell: Bool? = nil,
        effectiveStatus: String? = nil
    ) {
        self.id = id
        self.organizationId = organizationId
        self.branchId = branchId
        self.activityId = activityId
        self.templateId = templateId
        self.globalCatalogId = globalCatalogId
        self.sourceType = sourceType
        self.localName = localName
        self.displayName = displayName
        self.shortDescription = shortDescription
        self.description = description
        self.publicDescription = publicDescription
        self.searchableText = searchableText
        self.type = type
        self.status = status
        self.localPrice = localPrice
        self.compareAtPrice = compareAtPrice
        self.cost = cost
        self.taxProfileId = taxProfileId
        self.publicDiscoveryStatus = publicDiscoveryStatus
        self.brandId = brandId
        self.categoryId = categoryId
        self.unitId = unitId
        self.productFamilyId = productFamilyId
        self.parentProductId = parentProductId
        self.variantAttributes = variantAttributes
        self.identifiers = identifiers
        self.attributes = attributes
        self.media = media
        self.alternateCodes = alternateCodes
        self.tags = tags
        self.relatedItems = relatedItems
        self.bundle = bundle
        self.pricingMetadata = pricingMetadata
        self.commercialMetadata = commercialMetadata
        self.readinessWarnings = readinessWarnings
        self.canSell = canSell
        self.effectiveStatus = effectiveStatus
    }

    var isActive: Bool { status.uppercased() == "ACTIVE" }
    var isPaused: Bool { status.uppercased() == "PAUSED" }
    var isRemoved: Bool { status.uppercased() == "REMOVED_FROM_ACCOUNT" }
    var hasUsefulPrice: Bool { localPrice.isGreaterThanZero }
    var hasTaxProfile: Bool { taxProfileId.trimmedOrNil != nil }
    var primaryIdentifier: String? {
        identifiers.first(where: { $0.isPrimary })?.value ?? identifiers.first?.value
    }
    var sourceTypeForDiagnostics: AdminCatalogItemSourceType {
        AdminCatalogItemSourceType(rawValue: (sourceType ?? attributes["sourceType"] ?? attributes["source_type"] ?? "").nexoCatalogUpperSnake)
            ?? (templateId?.trimmedOrNil != nil || globalCatalogId?.trimmedOrNil != nil ? .adopted : .unknown)
    }
    var sourceDisplayTitle: String { sourceTypeForDiagnostics.title }
    var sourceSystemImage: String { sourceTypeForDiagnostics.systemImage }
    var templateReferenceText: String {
        templateId?.trimmedOrNil ?? globalCatalogId?.trimmedOrNil ?? "—"
    }
}

enum AdminCatalogItemSourceType: String, Equatable, Sendable, CaseIterable {
    case manual = "MANUAL"
    case adopted = "ADOPTED"
    case imported = "IMPORTED"
    case seed = "SEED"
    case unknown = "UNKNOWN"

    var title: String {
        switch self {
        case .manual: "Manual"
        case .adopted: "Adoptado"
        case .imported: "Importado"
        case .seed: "Seed"
        case .unknown: "Sin origen"
        }
    }

    var systemImage: String {
        switch self {
        case .manual: "pencil"
        case .adopted: "doc.on.doc"
        case .imported: "tray.and.arrow.down"
        case .seed: "leaf"
        case .unknown: "questionmark.circle"
        }
    }
}

enum AdminCatalogDiagnosticsStatus: String, Equatable, Sendable {
    case ready
    case review
    case incomplete

    var title: String {
        switch self {
        case .ready: "Catálogo listo"
        case .review: "Revisar catálogo"
        case .incomplete: "Catálogo incompleto"
        }
    }

    var systemImage: String {
        switch self {
        case .ready: "checkmark.seal.fill"
        case .review: "exclamationmark.triangle.fill"
        case .incomplete: "xmark.octagon.fill"
        }
    }
}

struct AdminCatalogDiagnostics: Equatable, Sendable {
    let totalItems: Int
    let activeItems: Int
    let pausedItems: Int
    let removedItems: Int
    let adoptedItems: Int
    let seedItems: Int
    let manualItems: Int
    let importedItems: Int
    let unknownSourceItems: Int
    let missingPriceItems: Int
    let missingTaxProfileItems: Int
    let duplicateNameItems: Int
    let duplicateIdentifierItems: Int
    let pendingRequests: Int

    var status: AdminCatalogDiagnosticsStatus {
        if totalItems == 0 || activeItems == 0 || missingPriceItems > 0 || missingTaxProfileItems > 0 {
            return .incomplete
        }
        if pausedItems > 0 || removedItems > 0 || unknownSourceItems > 0 || duplicateNameItems > 0 || duplicateIdentifierItems > 0 || pendingRequests > 0 {
            return .review
        }
        return .ready
    }

    var score: Int {
        guard totalItems > 0 else { return 0 }
        var value = 100
        if activeItems == 0 { value -= 35 }
        value -= min(35, missingTaxProfileItems * 12)
        value -= min(25, missingPriceItems * 10)
        value -= min(15, duplicateNameItems * 5)
        value -= min(15, duplicateIdentifierItems * 5)
        value -= min(10, unknownSourceItems * 3)
        value -= min(10, pendingRequests * 2)
        return max(0, min(100, value))
    }

    var blockers: [String] {
        var values: [String] = []
        if totalItems == 0 { values.append("El negocio no tiene productos/servicios privados.") }
        if activeItems == 0 && totalItems > 0 { values.append("No hay productos activos para vender.") }
        if missingPriceItems > 0 { values.append("Hay \(missingPriceItems) ítem(s) sin precio operativo válido.") }
        if missingTaxProfileItems > 0 { values.append("Hay \(missingTaxProfileItems) ítem(s) sin tax profile local.") }
        return values
    }

    var warnings: [String] {
        var values: [String] = []
        if pausedItems > 0 { values.append("Hay \(pausedItems) ítem(s) pausado(s).") }
        if removedItems > 0 { values.append("Hay \(removedItems) copia(s) removida(s) del negocio.") }
        if unknownSourceItems > 0 { values.append("Hay \(unknownSourceItems) ítem(s) sin origen claro: manual, adoptado, seed o importado.") }
        if duplicateNameItems > 0 { values.append("Hay \(duplicateNameItems) ítem(s) con nombres duplicados o muy similares.") }
        if duplicateIdentifierItems > 0 { values.append("Hay \(duplicateIdentifierItems) ítem(s) con identificadores duplicados.") }
        if pendingRequests > 0 { values.append("Hay \(pendingRequests) solicitud(es) pendientes de catálogo.") }
        return values
    }

    var sourceSummary: String {
        "\(adoptedItems) adoptados · \(seedItems) seed · \(manualItems) manuales · \(importedItems) importados"
    }

    static func from(items: [AdminCatalogLocalItem], pendingRequests: Int) -> AdminCatalogDiagnostics {
        let visibleItems = items.filter { !$0.isRemoved }
        let sources = Dictionary(grouping: items, by: { $0.sourceTypeForDiagnostics })
        return AdminCatalogDiagnostics(
            totalItems: items.count,
            activeItems: items.filter(\.isActive).count,
            pausedItems: items.filter(\.isPaused).count,
            removedItems: items.filter(\.isRemoved).count,
            adoptedItems: sources[.adopted]?.count ?? 0,
            seedItems: sources[.seed]?.count ?? 0,
            manualItems: sources[.manual]?.count ?? 0,
            importedItems: sources[.imported]?.count ?? 0,
            unknownSourceItems: sources[.unknown]?.count ?? 0,
            missingPriceItems: visibleItems.filter { !$0.hasUsefulPrice }.count,
            missingTaxProfileItems: visibleItems.filter { !$0.hasTaxProfile }.count,
            duplicateNameItems: duplicateCount(visibleItems.map { $0.localName.nexoCatalogComparableKey }),
            duplicateIdentifierItems: duplicateCount(visibleItems.flatMap { $0.identifiers.map { $0.normalizedValue.nexoCatalogComparableKey } }),
            pendingRequests: pendingRequests
        )
    }

    private static func duplicateCount(_ keys: [String]) -> Int {
        Dictionary(grouping: keys.filter { !$0.isEmpty }, by: { $0 })
            .values
            .filter { $0.count > 1 }
            .reduce(0) { $0 + $1.count }
    }
}

struct AdminCatalogRequest: Identifiable, Equatable, Sendable {
    let id: String
    let organizationId: String
    let requestedByUserId: String
    let requestedName: String
    let requestedType: String
    let description: String?
    let suggestedCategoryId: String?
    let suggestedTaxProfileCode: String?
    let identifiers: [AdminCatalogIdentifier]
    let status: String
    let reviewedByUserId: String?
    let reviewedAt: String?
    let reviewReason: String?
    let linkedTemplateId: String?
    let adminMessage: String?
    let createdAt: String
    let updatedAt: String
    let version: Int
}

struct AdminCatalogPriceHistoryEntry: Identifiable, Equatable, Sendable {
    let id: String
    let organizationId: String
    let catalogItemId: String
    let oldPrice: AdminCatalogMoney
    let newPrice: AdminCatalogMoney
    let changedByUserId: String
    let reason: String
    let changedAt: String
}

struct AdminCatalogSummary: Equatable, Sendable {
    let localItems: [AdminCatalogLocalItem]
    let masterTemplates: [AdminCatalogMasterTemplate]
    let requests: [AdminCatalogRequest]
}

struct AdminCatalogSearchInput: Equatable, Sendable {
    var query: String = ""
    var identifier: String = ""
    var type: String = ""
    var statuses: String = ""
    var limit: Int = 50
}

struct SaveAdminCatalogLocalItemInput: Equatable, Sendable {
    let id: String
    var localName: String?
    var localPrice: AdminCatalogMoney?
    var taxProfileCode: String?
    var identifiers: [AdminCatalogIdentifier]?
    var status: String?
    var reason: String
}

struct CopyAdminCatalogTemplateInput: Equatable, Sendable {
    var templateId: String
    var branchId: String?
    var activityId: String
    var localPrice: AdminCatalogMoney
    var taxProfileCode: String
    var reason: String
}

struct CreateAdminCatalogRequestInput: Equatable, Sendable {
    var requestedName: String
    var requestedType: String
    var description: String?
    var suggestedCategoryId: String?
    var suggestedTaxProfileCode: String?
    var identifiers: [AdminCatalogIdentifier]
}

struct AdminCatalogActionInput: Equatable, Sendable {
    let id: String
    let reason: String
}

extension AdminCatalogMoney {
    var isGreaterThanZero: Bool {
        amount > Decimal.zero
    }
}

private extension String {
    var nexoCatalogUpperSnake: String {
        trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "-", with: "_")
            .replacingOccurrences(of: " ", with: "_")
            .uppercased()
    }

    var nexoCatalogComparableKey: String {
        trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .lowercased()
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
    }
}

extension AdminCatalogLocalItem {
    var v1cIdentifierSummary: String {
        let primary = primaryIdentifier?.trimmedOrNil
        let extraCount = max(0, identifiers.count - (primary == nil ? 0 : 1))
        if let primary, extraCount > 0 { return "\(primary) + \(extraCount) identificadores" }
        if let primary { return primary }
        return "Sin identificadores avanzados"
    }

    var v1cTagSummary: String {
        if !tags.isEmpty { return tags.prefix(5).joined(separator: ", ") }
        return v1cAttributeValue(for: ["tags", "searchTags", "search_tags", "searchKeywords", "search_keywords", "keywords"])
        ?? "Sin tags visibles"
    }

    var v1cMediaSummary: String {
        if !media.isEmpty { return "\(media.count) asset(s) de media registrados" }
        if let value = v1cAttributeValue(for: ["primaryImageUrl", "primary_image_url", "imageUrl", "image_url", "media", "images", "objectPath", "object_path"]) {
            return "Metadata presente: \(value)"
        }
        return "Sin media; carga de archivos queda pendiente"
    }

    var v1cRelatedSummary: String {
        if !relatedItems.isEmpty { return "\(relatedItems.count) relacionado(s) preparados" }
        return v1cAttributeValue(for: ["relatedItems", "related_items", "accessories", "compatibleWith", "compatible_with", "crossSell", "cross_sell"])
        ?? "Sin relacionados configurados"
    }

    var v1cBundleSummary: String {
        let upperType = type.uppercased()
        if let bundle {
            let kind = bundle.kind?.trimmedOrNil ?? upperType
            let count = bundle.components.count
            let ready = bundle.isOperationallyReady == true ? "listo operativo" : "metadata preparada"
            return "\(kind.v1cReadableSnake): \(ready) · \(count) componente(s); sin descuento de componentes todavía"
        }
        if ["KIT", "COMBO", "PACK", "PACKAGE", "SERVICE_PACKAGE"].contains(upperType) {
            return "\(upperType.v1cReadableSnake): metadata comercial; sin descuento de componentes todavía"
        }
        if let value = v1cAttributeValue(for: ["bundle", "components", "combo"]) {
            return "Metadata preparada: \(value)"
        }
        return "No configurado como pack/combo"
    }

    var v1cCommercialSummary: String {
        if pricingMetadata.hasContent || commercialMetadata.hasContent || compareAtPrice != nil {
            return "Metadata comercial/precio preparada; sin motor de promociones automáticas"
        }
        return v1cAttributeValue(for: ["pricingMetadata", "pricing_metadata", "commercialMetadata", "commercial_metadata", "promotionReady", "promotion_ready", "compareAtPrice", "compare_at_price", "offer", "discountReadiness"])
        ?? "Preparado para metadata; sin motor de promociones automáticas"
    }

    var v1cCostMarginSummary: String {
        if cost != nil { return "Costo/margen presente; dato sensible solo con permisos" }
        if v1cAttributeValue(for: ["cost", "unitCost", "unit_cost", "margin", "marginPercent", "margin_percent", "costAmount"]) != nil {
            return "Metadata sensible presente; valores solo con permisos"
        }
        return "Costo/margen permission-gated; no expuesto sin permiso"
    }

    var v1cSellabilitySummary: String {
        if let canSell { return canSell ? "Vendible por backend; sale preview confirma totales" : "No vendible por backend" }
        if let effectiveStatus = effectiveStatus?.trimmedOrNil { return "Estado efectivo backend: \(effectiveStatus.readableSnakeCase)" }
        if isActive && hasUsefulPrice && hasTaxProfile { return "Vendible por backend si sale preview confirma" }
        if !isActive { return "No vendible: estado \(status.readableSnakeCase)" }
        if !hasUsefulPrice { return "No vendible: falta precio útil" }
        if !hasTaxProfile { return "No vendible: falta tax profile" }
        return "Requiere revisión"
    }

    private func v1cAttributeValue(for keys: [String]) -> String? {
        for key in keys {
            if let direct = attributes[key]?.trimmedOrNil { return direct }
            let folded = key.lowercased()
            if let match = attributes.first(where: { $0.key.lowercased() == folded })?.value.trimmedOrNil { return match }
        }
        return nil
    }
}

private extension String {
    var v1cReadableSnake: String {
        replacingOccurrences(of: "_", with: " ")
            .lowercased()
            .capitalized
    }
}

// E337 canonical catalogue consultation
import Foundation

enum AdminCatalogControlError: Error, LocalizedError {
    case invalidResponse, contextChanged, unavailable, rejected(Int)
    var errorDescription: String? {
        switch self {
        case .contextChanged: return "La sesión o el negocio cambió. Vuelve a consultar el catálogo."
        case .invalidResponse: return "No se pudo verificar la información del catálogo. Actualiza e inténtalo otra vez."
        case .unavailable: return "No se pudo conectar. Inténtalo otra vez."
        case .rejected(let code):
            switch code {
            case 401: return "Tu sesión terminó. Inicia sesión otra vez."
            case 403: return "Tu usuario no tiene permiso para esta consulta."
            case 409: return "El producto ya no está disponible para esta consulta. Actualiza el catálogo."
            default: return "No se pudo completar la consulta. Revisa la búsqueda e inténtalo otra vez."
            }
        }
    }
}
enum AdminCatalogControlWire {
    static func id(_ value: String) -> Bool {
        value.range(of: "^[A-Za-z0-9][A-Za-z0-9_.:-]{0,127}$", options: .regularExpression) != nil
    }
    static func money(_ value: String) -> Decimal? {
        guard value.range(of: "^[0-9]{1,32}(\\.[0-9]{1,6})?$", options: .regularExpression) != nil else { return nil }
        return Decimal(string: value, locale: Locale(identifier: "en_US_POSIX"))
    }
    static func timestamp(_ value: String) -> Date? {
        guard value.range(of: "^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}\\.[0-9]{6}Z$", options: .regularExpression) != nil else { return nil }
        let f=ISO8601DateFormatter(); f.formatOptions=[.withInternetDateTime,.withFractionalSeconds]
        return f.date(from:value)
    }
    static func day(_ value: String) -> Bool {
        let f=DateFormatter(); f.locale=Locale(identifier:"en_US_POSIX"); f.timeZone=TimeZone(secondsFromGMT:0)
        f.calendar=Calendar(identifier:.gregorian); f.dateFormat="yyyy-MM-dd"; f.isLenient=false
        return f.date(from:value).map { f.string(from:$0)==value } ?? false
    }
}
struct AdminCatalogControlItem: Decodable, Equatable, Identifiable, Sendable {
    let id: String; let name: String; let localName: String; let sku: String?
    let type: String; let status: String; let sourceType: String; let version: Int
    let priceAmount: String; let currency: String; let branchId: String?; let branchName: String?
    let activityId: String; let activityName: String; let unitCode: String?
    let templateReference: String?; let globalCatalogId: String?; let visibility: String
    let validFrom: String; let validUntil: String?; let effectiveNow: Bool; let updatedAt: String
    var priceText: String { "\(currency) \(priceAmount)" }
    var statusTitle: String {
        ["DRAFT":"Borrador","ACTIVE":"Activo","PAUSED":"Pausado","OUT_OF_STOCK":"Sin stock", "ARCHIVED":"Archivado","REMOVED_FROM_ACCOUNT":"Retirado"][status] ?? status
    }
    var sourceTitle: String { ["MANUAL":"Manual","ADOPTED":"Adoptado","IMPORTED":"Importado","SEED":"Inicial"][sourceType] ?? sourceType }
    func validate() throws {
        guard AdminCatalogControlWire.id(id), !name.isEmpty, name.count<=256, !localName.isEmpty, localName.count<=256,
              ["PRODUCT","SERVICE","PACKAGE","RENTAL","FEE","PART","LABOR","KIT","COMBO"].contains(type),
              ["DRAFT","ACTIVE","PAUSED","OUT_OF_STOCK","ARCHIVED","REMOVED_FROM_ACCOUNT"].contains(status),
              ["MANUAL","ADOPTED","IMPORTED","SEED"].contains(sourceType), version>0,
              AdminCatalogControlWire.money(priceAmount) != nil,
              currency.range(of:"^[A-Z]{3}$",options:.regularExpression) != nil,
              AdminCatalogControlWire.id(activityId), !activityName.isEmpty,
              branchId.map(AdminCatalogControlWire.id) ?? true, (branchId == nil) == (branchName == nil),
              AdminCatalogControlWire.day(validFrom), AdminCatalogControlWire.timestamp(updatedAt) != nil,
              AdminCatalogDiscoveryStatus(rawValue: visibility) != nil,
              sourceType != "ADOPTED" || templateReference != nil else { throw AdminCatalogControlError.invalidResponse }
        if let end=validUntil { guard AdminCatalogControlWire.day(end), end>validFrom else { throw AdminCatalogControlError.invalidResponse } }
    }
}
struct AdminCatalogControlPrice: Decodable, Equatable, Identifiable, Sendable {
    let id: String; let oldAmount: String; let newAmount: String; let currency: String; let reason: String; let changedAt: String
    func validate() throws {
        guard AdminCatalogControlWire.id(id), AdminCatalogControlWire.money(oldAmount) != nil,
              AdminCatalogControlWire.money(newAmount) != nil, currency.range(of:"^[A-Z]{3}$",options:.regularExpression) != nil,
              !reason.isEmpty, reason.count<=2048, AdminCatalogControlWire.timestamp(changedAt) != nil else { throw AdminCatalogControlError.invalidResponse }
    }
}
struct AdminCatalogControlPage: Decodable, Equatable, Sendable {
    let schemaVersion: Int; let organizationId: String; let actorMembershipId: String
    let readOnly: Bool; let canMutate: Bool; let canViewPriceHistory: Bool
    let items: [AdminCatalogControlItem]; let hasMore: Bool; let nextCursor: String?
    let priceHistory: [AdminCatalogControlPrice]; let priceHistoryTruncated: Bool
    func validate(organization: String, item: String?=nil, after: String?=nil, limit: Int=25) throws {
        guard schemaVersion==1, readOnly, !canMutate, !organization.isEmpty, organizationId==organization,
              !actorMembershipId.isEmpty, (1...50).contains(limit), items.count<=limit,
              Set(items.map(\.id)).count==items.count, priceHistory.count<=20,
              Set(priceHistory.map(\.id)).count==priceHistory.count,
              canViewPriceHistory || (priceHistory.isEmpty && !priceHistoryTruncated),
              !priceHistoryTruncated || priceHistory.count==20,
              hasMore ? (items.count==limit && nextCursor==items.last?.id) : nextCursor==nil else { throw AdminCatalogControlError.invalidResponse }
        if let item { guard items.count==1, items[0].id==item, !hasMore, after==nil else { throw AdminCatalogControlError.invalidResponse } }
        else { guard priceHistory.isEmpty, !priceHistoryTruncated else { throw AdminCatalogControlError.invalidResponse } }
        for value in items { try value.validate(); if let after { guard value.id>after else { throw AdminCatalogControlError.invalidResponse } } }
        for (a,b) in zip(items,items.dropFirst()) { guard a.id<b.id else { throw AdminCatalogControlError.invalidResponse } }
        for value in priceHistory { try value.validate() }
        for (a,b) in zip(priceHistory,priceHistory.dropFirst()) { guard a.changedAt>=b.changedAt else { throw AdminCatalogControlError.invalidResponse } }
    }
}
@MainActor protocol AdminCatalogControlRepository {
    func context(organizationId: String) throws -> String
    func read(organizationId: String, item: String?, query: String, after: String?) async throws -> AdminCatalogControlPage
}

// E338 reviewed current-price commands
import Foundation

enum AdminCatalogPriceError: Error, LocalizedError {
    case invalidProposal, invalidResponse, contextChanged, unavailable, rejected(Int)
    var errorDescription: String? {
        switch self {
        case .invalidProposal: return "Escribe un precio válido y un motivo de al menos tres caracteres."
        case .invalidResponse: return "No se pudo verificar la respuesta."
        case .contextChanged: return "La sesión o el negocio cambió. Vuelve a consultar el producto."
        case .unavailable: return "No se pudo conectar. Inténtalo otra vez."
        case .rejected(let code):
            switch code {
            case 401: return "Tu sesión terminó. Inicia sesión otra vez."
            case 403: return "Tu usuario no tiene permiso para cambiar este precio."
            case 409: return "El producto o la vista previa cambió. Actualiza el catálogo y revisa de nuevo."
            case 429: return "Hay demasiadas vistas previas pendientes. Espera unos minutos."
            default: return "No se pudo preparar el cambio. Revisa los datos e inténtalo otra vez."
            }
        }
    }
    var knownRejection: Bool {
        if case .rejected(let code)=self { return [400,401,403,409,413,415,429].contains(code) }
        return false
    }
}
enum AdminCatalogPriceWire {
    static func uuid(_ s:String)->Bool { s.range(of:"^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$",options:.regularExpression) != nil }
    static func hash(_ s:String)->Bool { s.range(of:"^[0-9a-f]{64}$",options:.regularExpression) != nil }
    // String arithmetic preserves all 38 significant digits without binary floating point.
    static func amount(_ s:String)->String? {
        guard s.range(of:"^[0-9]{1,32}(\\.[0-9]{1,6})?$",options:.regularExpression) != nil else { return nil }
        let parts=s.split(separator:".",omittingEmptySubsequences:false)
        let whole=String(parts[0].drop(while: { $0=="0" }));let fraction=parts.count==2 ? String(parts[1]) : ""
        return (whole.isEmpty ? "0" : whole)+"."+fraction+String(repeating:"0",count:6-fraction.count)
    }
    static func inputAmount(_ s:String)->String? { amount(s.trimmingCharacters(in:.whitespaces).replacingOccurrences(of:",",with:".")) }
    static func reason(_ s:String)->Bool { (3...2048).contains(s.count) && s==s.trimmingCharacters(in:.whitespacesAndNewlines) && !s.unicodeScalars.contains(where:CharacterSet.controlCharacters.contains) }
}
struct AdminCatalogPriceProposal: Codable, Equatable, Sendable {
    let expectedVersion:Int;let newAmount:String;let currency:String;let reason:String
    func validate() throws {
        guard expectedVersion>0,expectedVersion<Int.max,AdminCatalogPriceWire.amount(newAmount) != nil,
              currency.range(of:"^[A-Z]{3}$",options:.regularExpression) != nil,AdminCatalogPriceWire.reason(reason) else { throw AdminCatalogPriceError.invalidProposal }
    }
}
struct AdminCatalogPriceCandidate: Codable, Equatable, Sendable {
    let itemId:String;let name:String;let expectedVersion:Int;let nextVersion:Int
    let oldAmount:String;let newAmount:String;let currency:String;let reason:String;let effectiveMode:String
    let sourceHash:String;let scopeHash:String
    func validate() throws {
        guard AdminCatalogControlWire.id(itemId),!name.isEmpty,name.count<=256,expectedVersion>0,expectedVersion<Int.max,nextVersion==expectedVersion+1,
              let old=AdminCatalogPriceWire.amount(oldAmount),let new=AdminCatalogPriceWire.amount(newAmount),old != new,
              old==oldAmount,new==newAmount,currency.range(of:"^[A-Z]{3}$",options:.regularExpression) != nil,
              AdminCatalogPriceWire.reason(reason),effectiveMode=="ON_CONFIRMATION",AdminCatalogPriceWire.hash(sourceHash),AdminCatalogPriceWire.hash(scopeHash) else { throw AdminCatalogPriceError.invalidResponse }
    }
}
struct AdminCatalogPricePreview: Codable, Equatable, Sendable {
    let schemaVersion:Int;let organizationId:String;let previewId:String;let previewHash:String;let expiresAt:String
    let candidate:AdminCatalogPriceCandidate;let priceApplied:Bool
    func validate(organization:String,item:AdminCatalogControlItem,proposal:AdminCatalogPriceProposal,now:Date=Date()) throws {
        try candidate.validate();try proposal.validate()
        guard schemaVersion==1,organizationId==organization,!priceApplied,AdminCatalogPriceWire.uuid(previewId),AdminCatalogPriceWire.hash(previewHash),
              let expiry=AdminCatalogControlWire.timestamp(expiresAt),expiry>now,expiry.timeIntervalSince(now)<=330,
              candidate.itemId==item.id,candidate.expectedVersion==item.version,candidate.expectedVersion==proposal.expectedVersion,
              candidate.oldAmount==AdminCatalogPriceWire.amount(item.priceAmount),candidate.newAmount==AdminCatalogPriceWire.amount(proposal.newAmount),
              candidate.currency==item.currency,candidate.currency==proposal.currency,candidate.reason==proposal.reason else { throw AdminCatalogPriceError.invalidResponse }
    }
}
struct AdminCatalogPriceReceipt: Codable, Equatable, Sendable {
    let schemaVersion:Int;let organizationId:String;let itemId:String;let previewId:String;let previewHash:String;let requestKey:String
    let commandId:String;let auditId:String;let priceHistoryId:String;let catalogRevision:String;let catalogRevisionId:String
    let previousVersion:Int;let version:Int;let oldAmount:String;let newAmount:String;let currency:String;let reason:String
    let effectiveMode:String;let effectiveAt:String;let priceApplied:Bool
    func validate(organization:String,preview:AdminCatalogPricePreview,key:String) throws {
        let c=preview.candidate;try c.validate()
        guard schemaVersion==1,organizationId==organization,organizationId==preview.organizationId,priceApplied,
              itemId==c.itemId,previewId==preview.previewId,previewHash==preview.previewHash,requestKey==key,
              AdminCatalogPriceWire.uuid(key),AdminCatalogPriceWire.uuid(commandId),AdminCatalogPriceWire.uuid(auditId),AdminCatalogPriceWire.uuid(catalogRevisionId),
              AdminCatalogControlWire.id(priceHistoryId),catalogRevision.range(of:"^price:[1-9][0-9]*:[0-9a-f]{32}$",options:.regularExpression) != nil,
              previousVersion==c.expectedVersion,version==c.nextVersion,oldAmount==c.oldAmount,newAmount==c.newAmount,currency==c.currency,reason==c.reason,
              effectiveMode=="ON_CONFIRMATION",AdminCatalogControlWire.timestamp(effectiveAt) != nil else { throw AdminCatalogPriceError.invalidResponse }
    }
}
@MainActor protocol AdminCatalogPriceRepository {
    func context(organizationId:String) throws -> String
    func preview(organizationId:String,item:AdminCatalogControlItem,proposal:AdminCatalogPriceProposal) async throws -> AdminCatalogPricePreview
    func confirm(organizationId:String,itemId:String,preview:AdminCatalogPricePreview,key:String) async throws -> AdminCatalogPriceReceipt
}

// E339 reviewed template adoption
import Foundation

enum AdminCatalogAdoptionError: Error, LocalizedError {
    case invalidProposal,invalidResponse,contextChanged,unavailable,rejected(Int)
    var errorDescription:String? {
        switch self {
        case .invalidProposal:return "Selecciona una sucursal y un perfil, escribe el precio y un motivo."
        case .invalidResponse:return "No se pudo verificar la respuesta."
        case .contextChanged:return "La sesión o el negocio cambió. Vuelve a abrir el catálogo."
        case .unavailable:return "No se pudo conectar. Inténtalo otra vez."
        case .rejected(let code):
            switch code {
            case 401:return "Tu sesión terminó. Inicia sesión otra vez."
            case 403:return "No tienes permiso o la configuración del negocio ya no está disponible."
            case 409:return "La plantilla cambió, ya fue adoptada o la revisión venció. Actualiza el catálogo."
            case 429:return "Hay demasiadas revisiones pendientes. Espera unos minutos."
            default:return "No se pudo preparar la adopción. Revisa los datos."
            }
        }
    }
    var knownRejection:Bool { if case .rejected(let code)=self { return [400,401,403,409,413,415,429].contains(code) };return false }
}
struct AdminCatalogMasterItem:Codable,Equatable,Identifiable,Sendable {
    let id:String;let name:String;let version:Int;let unitName:String;let alreadyAdopted:Bool
}
struct AdminCatalogAdoptionBranch:Codable,Equatable,Identifiable,Sendable { let id:String;let name:String;let activityId:String }
struct AdminCatalogAdoptionProfile:Codable,Equatable,Identifiable,Sendable { let id:String;let name:String }
struct AdminCatalogAdoptionOptions:Codable,Equatable,Sendable {
    let schemaVersion:Int;let organizationId:String;let currency:String;let items:[AdminCatalogMasterItem];let nextCursor:String?
    let branches:[AdminCatalogAdoptionBranch];let taxProfiles:[AdminCatalogAdoptionProfile]
    func validate(organization:String,after:String="") throws {
        guard schemaVersion==1,organizationId==organization,currency.range(of:"^[A-Z]{3}$",options:.regularExpression) != nil,
              items.count<=25,branches.count<=100,taxProfiles.count<=100,
              Set(items.map(\.id)).count==items.count,Set(branches.map(\.id)).count==branches.count,Set(taxProfiles.map(\.id)).count==taxProfiles.count,
              items.allSatisfy({ AdminCatalogControlWire.id($0.id) && $0.id>after && !$0.name.isEmpty && $0.name.count<=256 && $0.version>0 && !$0.unitName.isEmpty }),
              items.map(\.id)==items.map(\.id).sorted(),
              branches.allSatisfy({ AdminCatalogControlWire.id($0.id) && AdminCatalogControlWire.id($0.activityId) && !$0.name.isEmpty }),
              taxProfiles.allSatisfy({ AdminCatalogControlWire.id($0.id) && !$0.name.isEmpty }),
              nextCursor==nil || (items.count==25 && nextCursor==items.last?.id) else { throw AdminCatalogAdoptionError.invalidResponse }
    }
}
struct AdminCatalogAdoptionProposal:Codable,Equatable,Sendable {
    let expectedVersion:Int;let branchId:String;let taxProfileId:String;let newAmount:String;let currency:String;let reason:String
    func validate() throws {
        guard expectedVersion>0,AdminCatalogControlWire.id(branchId),AdminCatalogControlWire.id(taxProfileId),
              AdminCatalogPriceWire.amount(newAmount) != nil,currency.range(of:"^[A-Z]{3}$",options:.regularExpression) != nil,
              AdminCatalogPriceWire.reason(reason) else { throw AdminCatalogAdoptionError.invalidProposal }
    }
}
struct AdminCatalogAdoptionCandidate:Codable,Equatable,Sendable {
    let templateId:String;let name:String;let expectedVersion:Int;let globalCatalogId:String;let unitName:String
    let branchId:String;let branchName:String;let activityId:String;let taxProfileId:String;let taxProfileName:String
    let newAmount:String;let currency:String;let reason:String;let status:String;let visibility:String;let sourceHash:String;let scopeHash:String
    func validate() throws {
        guard [templateId,branchId,activityId,taxProfileId].allSatisfy(AdminCatalogControlWire.id),expectedVersion>0,
              !name.isEmpty,name.count<=256,!globalCatalogId.isEmpty,globalCatalogId.count<=128,!unitName.isEmpty,!branchName.isEmpty,!taxProfileName.isEmpty,
              AdminCatalogPriceWire.amount(newAmount)==newAmount,currency.range(of:"^[A-Z]{3}$",options:.regularExpression) != nil,
              AdminCatalogPriceWire.reason(reason),status=="DRAFT",visibility=="PRIVATE",
              AdminCatalogPriceWire.hash(sourceHash),AdminCatalogPriceWire.hash(scopeHash) else { throw AdminCatalogAdoptionError.invalidResponse }
    }
}
struct AdminCatalogAdoptionPreview:Codable,Equatable,Sendable {
    let schemaVersion:Int;let organizationId:String;let previewId:String;let previewHash:String;let expiresAt:String
    let candidate:AdminCatalogAdoptionCandidate;let adopted:Bool
    func validate(organization:String,item:AdminCatalogMasterItem,proposal:AdminCatalogAdoptionProposal,now:Date=Date()) throws {
        try candidate.validate();try proposal.validate()
        guard schemaVersion==1,organizationId==organization,!adopted,!item.alreadyAdopted,
              AdminCatalogPriceWire.uuid(previewId),AdminCatalogPriceWire.hash(previewHash),
              let expiry=AdminCatalogControlWire.timestamp(expiresAt),expiry>now,expiry.timeIntervalSince(now)<=330,
              candidate.templateId==item.id,candidate.name==item.name,candidate.unitName==item.unitName,
              candidate.expectedVersion==item.version,candidate.expectedVersion==proposal.expectedVersion,
              candidate.branchId==proposal.branchId,candidate.taxProfileId==proposal.taxProfileId,
              candidate.newAmount==AdminCatalogPriceWire.amount(proposal.newAmount),candidate.currency==proposal.currency,candidate.reason==proposal.reason else {
            throw AdminCatalogAdoptionError.invalidResponse
        }
    }
}
struct AdminCatalogAdoptionReceipt:Codable,Equatable,Sendable {
    let schemaVersion:Int;let organizationId:String;let itemId:String;let templateId:String;let previewId:String;let previewHash:String;let requestKey:String
    let commandId:String;let auditId:String;let catalogRevision:String;let catalogRevisionId:String;let version:Int
    let candidate:AdminCatalogAdoptionCandidate;let effectiveAt:String;let adopted:Bool
    func validate(organization:String,preview:AdminCatalogAdoptionPreview,key:String) throws {
        try candidate.validate()
        guard schemaVersion==1,organizationId==organization,organizationId==preview.organizationId,adopted,version==1,candidate==preview.candidate,
              itemId.range(of:"^item_[0-9a-f]{32}$",options:.regularExpression) != nil,templateId==candidate.templateId,
              previewId==preview.previewId,previewHash==preview.previewHash,requestKey==key,
              [key,commandId,auditId,catalogRevisionId].allSatisfy(AdminCatalogPriceWire.uuid),
              catalogRevision.range(of:"^adoption:[1-9][0-9]*:[0-9a-f]{32}$",options:.regularExpression) != nil,
              AdminCatalogControlWire.timestamp(effectiveAt) != nil else { throw AdminCatalogAdoptionError.invalidResponse }
    }
}
@MainActor protocol AdminCatalogAdoptionRepository {
    func context(organizationId:String) throws -> String
    func options(organizationId:String,after:String) async throws -> AdminCatalogAdoptionOptions
    func preview(organizationId:String,item:AdminCatalogMasterItem,proposal:AdminCatalogAdoptionProposal) async throws -> AdminCatalogAdoptionPreview
    func confirm(organizationId:String,itemId:String,preview:AdminCatalogAdoptionPreview,key:String) async throws -> AdminCatalogAdoptionReceipt
}

// E340 reviewed operational publication
import Foundation

enum AdminCatalogPublicationError:Error,LocalizedError {
    case invalidProposal,invalidResponse,contextChanged,unavailable,rejected(Int)
    var errorDescription:String? {
        switch self {
        case .invalidProposal:return "Selecciona un borrador adoptado y escribe un motivo de al menos tres caracteres."
        case .invalidResponse:return "No se pudo verificar la respuesta."
        case .contextChanged:return "La sesión o el negocio cambió. Vuelve a consultar el producto."
        case .unavailable:return "No se pudo conectar. Inténtalo otra vez."
        case .rejected(let code):
            switch code {
            case 401:return "Tu sesión terminó. Inicia sesión otra vez."
            case 403:return "No tienes permiso o la configuración del negocio ya no está disponible."
            case 409:return "El producto o su configuración cambió. Actualiza el catálogo y revisa de nuevo."
            case 429:return "Hay demasiadas revisiones pendientes. Espera unos minutos."
            default:return "No se pudo preparar la activación. Revisa los datos."
            }
        }
    }
    var knownRejection:Bool { if case .rejected(let code)=self { return [400,401,403,409,413,415,429].contains(code) };return false }
}
struct AdminCatalogPublicationProposal:Codable,Equatable,Sendable {
    let expectedVersion:Int;let reason:String
    func validate() throws {
        guard expectedVersion>0,expectedVersion<Int.max,AdminCatalogPriceWire.reason(reason) else { throw AdminCatalogPublicationError.invalidProposal }
    }
}
struct AdminCatalogPublicationCandidate:Codable,Equatable,Sendable {
    let itemId:String;let name:String;let expectedVersion:Int;let nextVersion:Int
    let templateId:String;let templateVersion:Int;let unitName:String;let branchId:String;let branchName:String;let activityId:String
    let taxProfileId:String;let taxProfileName:String;let amount:String;let currency:String;let reason:String
    let previousStatus:String;let status:String;let visibility:String;let effectiveMode:String;let sourceHash:String;let scopeHash:String
    func validate() throws {
        guard [itemId,templateId,branchId,activityId,taxProfileId].allSatisfy(AdminCatalogControlWire.id),
              !name.isEmpty,name.count<=256,expectedVersion>0,expectedVersion<Int.max,nextVersion==expectedVersion+1,templateVersion>0,
              !unitName.isEmpty,!branchName.isEmpty,!taxProfileName.isEmpty,AdminCatalogPriceWire.amount(amount)==amount,
              currency.range(of:"^[A-Z]{3}$",options:.regularExpression) != nil,AdminCatalogPriceWire.reason(reason),
              previousStatus=="DRAFT",status=="ACTIVE",visibility=="PRIVATE",effectiveMode=="ON_CONFIRMATION",
              AdminCatalogPriceWire.hash(sourceHash),AdminCatalogPriceWire.hash(scopeHash) else { throw AdminCatalogPublicationError.invalidResponse }
    }
}
struct AdminCatalogPublicationPreview:Codable,Equatable,Sendable {
    let schemaVersion:Int;let organizationId:String;let previewId:String;let previewHash:String;let expiresAt:String
    let candidate:AdminCatalogPublicationCandidate;let published:Bool
    func validate(organization:String,item:AdminCatalogControlItem,proposal:AdminCatalogPublicationProposal,now:Date=Date()) throws {
        try candidate.validate();try proposal.validate()
        guard schemaVersion==1,organizationId==organization,!published,AdminCatalogPriceWire.uuid(previewId),AdminCatalogPriceWire.hash(previewHash),
              let expiry=AdminCatalogControlWire.timestamp(expiresAt),expiry>now,expiry.timeIntervalSince(now)<=330,
              item.status=="DRAFT",item.sourceType=="ADOPTED",item.visibility=="PRIVATE",item.effectiveNow,
              candidate.itemId==item.id,candidate.name==item.localName,candidate.expectedVersion==item.version,candidate.expectedVersion==proposal.expectedVersion,
              candidate.amount==AdminCatalogPriceWire.amount(item.priceAmount),candidate.currency==item.currency,candidate.reason==proposal.reason,
              candidate.branchId==item.branchId,candidate.activityId==item.activityId else { throw AdminCatalogPublicationError.invalidResponse }
    }
}
struct AdminCatalogPublicationReceipt:Codable,Equatable,Sendable {
    let schemaVersion:Int;let organizationId:String;let itemId:String;let previewId:String;let previewHash:String;let requestKey:String
    let commandId:String;let auditId:String;let catalogRevision:String;let catalogRevisionId:String
    let previousVersion:Int;let version:Int;let candidate:AdminCatalogPublicationCandidate;let effectiveAt:String;let published:Bool
    func validate(organization:String,preview:AdminCatalogPublicationPreview,key:String) throws {
        try candidate.validate()
        guard schemaVersion==1,organizationId==organization,organizationId==preview.organizationId,published,candidate==preview.candidate,
              itemId==candidate.itemId,previousVersion==candidate.expectedVersion,version==candidate.nextVersion,
              previewId==preview.previewId,previewHash==preview.previewHash,requestKey==key,
              [key,commandId,auditId,catalogRevisionId].allSatisfy(AdminCatalogPriceWire.uuid),
              catalogRevision.range(of:"^publication:[1-9][0-9]*:[0-9a-f]{32}$",options:.regularExpression) != nil,
              AdminCatalogControlWire.timestamp(effectiveAt) != nil else { throw AdminCatalogPublicationError.invalidResponse }
    }
}
@MainActor protocol AdminCatalogPublicationRepository {
    func context(organizationId:String) throws -> String
    func preview(organizationId:String,item:AdminCatalogControlItem,proposal:AdminCatalogPublicationProposal) async throws -> AdminCatalogPublicationPreview
    func confirm(organizationId:String,itemId:String,preview:AdminCatalogPublicationPreview,key:String) async throws -> AdminCatalogPublicationReceipt
}

// E341 reviewed operational retirement
import Foundation

enum AdminCatalogArchiveError:Error,LocalizedError {
    case invalidProposal,invalidResponse,contextChanged,unavailable,rejected(Int)
    var errorDescription:String? {
        switch self {
        case .invalidProposal:return "Selecciona un producto disponible para retirar y escribe un motivo de al menos tres caracteres."
        case .invalidResponse:return "No se pudo verificar la respuesta."
        case .contextChanged:return "La sesión o el negocio cambió. Vuelve a consultar el producto."
        case .unavailable:return "No se pudo conectar. Inténtalo otra vez."
        case .rejected(let code):
            switch code {
            case 401:return "Tu sesión terminó. Inicia sesión otra vez."
            case 403:return "No tienes permiso para retirar este producto."
            case 409:return "El producto cambió o requiere otra forma de retiro. Actualiza el catálogo y revisa su estado."
            case 429:return "Hay demasiadas revisiones pendientes. Espera unos minutos."
            default:return "No se pudo preparar el retiro. Revisa los datos."
            }
        }
    }
    var knownRejection:Bool { if case .rejected(let code)=self { return [400,401,403,409,413,415,429].contains(code) };return false }
}
enum AdminCatalogArchiveWire {
    static let statuses=["DRAFT","ACTIVE","PAUSED","OUT_OF_STOCK"]
    static func canReview(_ item:AdminCatalogControlItem)->Bool {
        statuses.contains(item.status) && ["PRODUCT","SERVICE"].contains(item.type) && item.visibility=="PRIVATE"
    }
}
struct AdminCatalogArchiveProposal:Codable,Equatable,Sendable {
    let expectedVersion:Int;let reason:String
    func validate() throws {
        guard expectedVersion>0,expectedVersion<Int.max,AdminCatalogPriceWire.reason(reason) else { throw AdminCatalogArchiveError.invalidProposal }
    }
}
struct AdminCatalogArchiveCandidate:Codable,Equatable,Sendable {
    let itemId:String;let name:String;let expectedVersion:Int;let nextVersion:Int
    let branchId:String?;let branchName:String?;let activityId:String
    let amount:String;let currency:String;let reason:String
    let previousStatus:String;let status:String;let visibility:String;let effectiveMode:String;let sourceHash:String;let scopeHash:String
    var previousStatusTitle:String { ["DRAFT":"Borrador","ACTIVE":"Activo","PAUSED":"Pausado","OUT_OF_STOCK":"Sin stock"][previousStatus] ?? previousStatus }
    func validate() throws {
        guard [itemId,activityId].allSatisfy(AdminCatalogControlWire.id),
              branchId.map(AdminCatalogControlWire.id) ?? true,(branchId == nil)==(branchName == nil),
              branchName.map({ !$0.isEmpty }) ?? true,
              !name.isEmpty,name.count<=256,expectedVersion>0,expectedVersion<Int.max,nextVersion==expectedVersion+1,
              AdminCatalogPriceWire.amount(amount)==amount,currency.range(of:"^[A-Z]{3}$",options:.regularExpression) != nil,
              AdminCatalogPriceWire.reason(reason),AdminCatalogArchiveWire.statuses.contains(previousStatus),
              status=="ARCHIVED",visibility=="PRIVATE",effectiveMode=="ON_CONFIRMATION",
              AdminCatalogPriceWire.hash(sourceHash),AdminCatalogPriceWire.hash(scopeHash) else { throw AdminCatalogArchiveError.invalidResponse }
    }
}
struct AdminCatalogArchivePreview:Codable,Equatable,Sendable {
    let schemaVersion:Int;let organizationId:String;let previewId:String;let previewHash:String;let expiresAt:String
    let candidate:AdminCatalogArchiveCandidate;let archived:Bool
    func validate(organization:String,item:AdminCatalogControlItem,proposal:AdminCatalogArchiveProposal,now:Date=Date()) throws {
        try candidate.validate();try proposal.validate()
        guard schemaVersion==1,organizationId==organization,!archived,AdminCatalogPriceWire.uuid(previewId),AdminCatalogPriceWire.hash(previewHash),
              let expiry=AdminCatalogControlWire.timestamp(expiresAt),expiry>now,expiry.timeIntervalSince(now)<=330,
              AdminCatalogArchiveWire.canReview(item),candidate.previousStatus==item.status,
              candidate.itemId==item.id,candidate.name==item.localName,candidate.expectedVersion==item.version,candidate.expectedVersion==proposal.expectedVersion,
              candidate.amount==AdminCatalogPriceWire.amount(item.priceAmount),candidate.currency==item.currency,candidate.reason==proposal.reason,
              candidate.branchId==item.branchId,candidate.branchName==item.branchName,candidate.activityId==item.activityId else { throw AdminCatalogArchiveError.invalidResponse }
    }
}
struct AdminCatalogArchiveReceipt:Codable,Equatable,Sendable {
    let schemaVersion:Int;let organizationId:String;let itemId:String;let previewId:String;let previewHash:String;let requestKey:String
    let commandId:String;let auditId:String;let catalogRevision:String;let catalogRevisionId:String
    let previousVersion:Int;let version:Int;let candidate:AdminCatalogArchiveCandidate;let effectiveAt:String;let archived:Bool
    func validate(organization:String,preview:AdminCatalogArchivePreview,key:String) throws {
        try candidate.validate()
        guard schemaVersion==1,organizationId==organization,organizationId==preview.organizationId,archived,candidate==preview.candidate,
              itemId==candidate.itemId,previousVersion==candidate.expectedVersion,version==candidate.nextVersion,
              previewId==preview.previewId,previewHash==preview.previewHash,requestKey==key,
              [key,commandId,auditId,catalogRevisionId].allSatisfy(AdminCatalogPriceWire.uuid),
              catalogRevision.range(of:"^archive:[1-9][0-9]*:[0-9a-f]{32}$",options:.regularExpression) != nil,
              AdminCatalogControlWire.timestamp(effectiveAt) != nil else { throw AdminCatalogArchiveError.invalidResponse }
    }
}
@MainActor protocol AdminCatalogArchiveRepository {
    func context(organizationId:String) throws -> String
    func preview(organizationId:String,item:AdminCatalogControlItem,proposal:AdminCatalogArchiveProposal) async throws -> AdminCatalogArchivePreview
    func confirm(organizationId:String,itemId:String,preview:AdminCatalogArchivePreview,key:String) async throws -> AdminCatalogArchiveReceipt
}

// Canonical category references and tenant usage
import Foundation

struct AdminCatalogCategoryAncestor:Codable,Equatable,Identifiable,Sendable {
    let id:String;let name:String;let status:String;let parentId:String?;let version:Int
    func validate() throws {
        guard AdminCatalogControlWire.id(id),!name.isEmpty,name.count<=256,
              AdminCatalogCategory.statuses.contains(status),version>0,
              parentId.map(AdminCatalogControlWire.id) ?? true else { throw AdminCatalogControlError.invalidResponse }
    }
}
struct AdminCatalogCategory:Codable,Equatable,Identifiable,Sendable {
    static let statuses=["DRAFT","ACTIVE","PAUSED","ARCHIVED"]
    let id:String;let code:String;let name:String;let description:String?;let status:String;let version:Int
    let parentId:String?;let ancestors:[AdminCatalogCategoryAncestor];let hierarchyState:String;let activePath:Bool
    let assignedItemCount:Int;let updatedAt:String
    var statusTitle:String { ["DRAFT":"Borrador","ACTIVE":"Activa","PAUSED":"Pausada","ARCHIVED":"Archivada"][status] ?? status }
    var hierarchyTitle:String {
        switch hierarchyState {
        case "VALID":return activePath ? "Jerarquía activa" : "Contiene categorías inactivas"
        case "CYCLE":return "Jerarquía circular: requiere revisión"
        case "DEPTH_LIMIT":return "Jerarquía demasiado extensa: requiere revisión"
        default:return "Falta una categoría superior: requiere revisión"
        }
    }
    func validate() throws {
        guard AdminCatalogControlWire.id(id),!code.isEmpty,code.count<=128,!name.isEmpty,name.count<=256,
              description.map({$0.count<=1024}) ?? true,Self.statuses.contains(status),version>0,assignedItemCount>=0,
              AdminCatalogControlWire.timestamp(updatedAt) != nil,ancestors.count<=16,
              Set(ancestors.map(\.id)).count==ancestors.count,!ancestors.contains(where:{$0.id==id}),
              parentId.map(AdminCatalogControlWire.id) ?? true,
              ["VALID","CYCLE","DEPTH_LIMIT","MISSING_PARENT"].contains(hierarchyState) else { throw AdminCatalogControlError.invalidResponse }
        for a in ancestors { try a.validate() }
        if let first=ancestors.first { guard parentId==first.id else { throw AdminCatalogControlError.invalidResponse } }
        for (a,b) in zip(ancestors,ancestors.dropFirst()) { guard a.parentId==b.id else { throw AdminCatalogControlError.invalidResponse } }
        let tail=ancestors.last?.parentId ?? (ancestors.isEmpty ? parentId : nil)
        switch hierarchyState {
        case "VALID":guard tail==nil else { throw AdminCatalogControlError.invalidResponse }
        case "CYCLE":guard let tail,Set(ancestors.map(\.id)+[id]).contains(tail) else { throw AdminCatalogControlError.invalidResponse }
        case "DEPTH_LIMIT":guard ancestors.count==16,let tail,!Set(ancestors.map(\.id)+[id]).contains(tail) else { throw AdminCatalogControlError.invalidResponse }
        default:break
        }
        guard activePath==(hierarchyState=="VALID" && status=="ACTIVE" && ancestors.allSatisfy({$0.status=="ACTIVE"})) else { throw AdminCatalogControlError.invalidResponse }
    }
}
struct AdminCatalogCategoryPage:Codable,Equatable,Sendable {
    let schemaVersion:Int;let organizationId:String;let actorMembershipId:String
    let readOnly:Bool;let canMutate:Bool;let referenceScope:String;let usageScope:String
    let items:[AdminCatalogCategory];let hasMore:Bool;let nextCursor:String?
    func validate(organization:String,item:String?=nil,after:String?=nil,limit:Int=25) throws {
        guard schemaVersion==1,readOnly,!canMutate,!organization.isEmpty,organizationId==organization,
              AdminCatalogControlWire.id(actorMembershipId),referenceScope=="PLATFORM",usageScope=="ORGANIZATION",
              (1...50).contains(limit),items.count<=limit,Set(items.map(\.id)).count==items.count,
              hasMore ? (items.count==limit && nextCursor==items.last?.id) : nextCursor==nil else { throw AdminCatalogControlError.invalidResponse }
        if let item { guard items.count==1,items[0].id==item,!hasMore,after==nil else { throw AdminCatalogControlError.invalidResponse } }
        for value in items { try value.validate();if let after { guard value.id>after else { throw AdminCatalogControlError.invalidResponse } } }
        for (a,b) in zip(items,items.dropFirst()) { guard a.id<b.id else { throw AdminCatalogControlError.invalidResponse } }
    }
}
@MainActor protocol AdminCatalogCategoryRepository {
    func context(organizationId:String) throws -> String
    func read(organizationId:String,item:String?,query:String,after:String?) async throws -> AdminCatalogCategoryPage
}

// Reviewed category assignment for simple manual items
import Foundation

enum AdminCatalogClassificationError:Error,LocalizedError {
    case conflict(CatalogCategoryConflict)
    case invalidProposal,invalidResponse,contextChanged,unavailable,rejected(Int)
    var errorDescription:String? {
        switch self {
        case .conflict(let problem):return problem.title
        case .invalidProposal:return "Selecciona un producto privado compatible, una categoría activa y un motivo de al menos tres caracteres."
        case .invalidResponse:return "No se pudo verificar la respuesta."
        case .contextChanged:return "La sesión o el negocio cambió. Vuelve a consultar el producto."
        case .unavailable:return "No se pudo conectar. Inténtalo otra vez."
        case .rejected(let code):
            switch code {
            case 401:return "Tu sesión terminó. Inicia sesión otra vez."
            case 403:return "No tienes permiso para cambiar la categoría de este producto."
            case 409:return "Actualiza el producto. Comprueba que la categoría acepte sus atributos y que la plantilla siga vigente."
            case 429:return "Hay demasiadas revisiones pendientes. Espera unos minutos."
            default:return "No se pudo preparar el cambio de categoría. Revisa los datos."
            }
        }
    }
    var knownRejection:Bool {
        if case .conflict=self { return true }
        if case .rejected(let code)=self { return [400,401,403,409,413,415,429].contains(code) }
        return false
    }
}
enum AdminCatalogClassificationWire {
    static let statuses=["DRAFT","ACTIVE","PAUSED","OUT_OF_STOCK"]
    static func canReview(_ item:AdminCatalogControlItem)->Bool {
        guard statuses.contains(item.status), ["PRODUCT","SERVICE"].contains(item.type), item.visibility=="PRIVATE" else { return false }
        switch item.sourceType {
        case "MANUAL","IMPORTED": return item.templateReference==nil && item.globalCatalogId==nil
        case "ADOPTED":
            guard item.status != "DRAFT",let ref=item.templateReference,let global=item.globalCatalogId else { return false }
            return AdminCatalogPriceWire.uuid(ref) && !global.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && global.count<=128
        default: return false
        }
    }
}
struct AdminCatalogClassificationPreservation:Codable,Equatable,Sendable {
    let sourceType:String
    let templateReference:String?
    let globalCatalogId:String?
    let templateVersion:String?
    let attributeCount:Int
    let requiredCount:Int
    let policyHash:String

    func validate(status:String) throws {
        guard requiredCount>=0,attributeCount>=requiredCount,AdminCatalogPriceWire.hash(policyHash) else {
            throw AdminCatalogClassificationError.invalidResponse
        }
        switch sourceType {
        case "MANUAL","IMPORTED":
            guard templateReference==nil,globalCatalogId==nil,templateVersion==nil else { throw AdminCatalogClassificationError.invalidResponse }
        case "ADOPTED":
            guard status != "DRAFT",let ref=templateReference,AdminCatalogPriceWire.uuid(ref),
                  let global=globalCatalogId,!global.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,global.count<=128,
                  let version=templateVersion,let number=Int(version),number>0,String(number)==version else {
                throw AdminCatalogClassificationError.invalidResponse
            }
        default: throw AdminCatalogClassificationError.invalidResponse
        }
    }
}
struct AdminCatalogClassificationProposal:Codable,Equatable,Sendable {
    let expectedVersion:Int;let categoryId:String;let categoryVersion:Int;let reason:String
    var preserveSource:String? = nil
    func validate() throws {
        if let source=preserveSource,!["MANUAL","IMPORTED","ADOPTED"].contains(source) {
            throw AdminCatalogClassificationError.invalidProposal
        }
        guard expectedVersion>0,expectedVersion<Int.max,AdminCatalogControlWire.id(categoryId),categoryVersion>0,AdminCatalogPriceWire.reason(reason) else { throw AdminCatalogClassificationError.invalidProposal }
    }
}
struct AdminCatalogClassificationCategory:Codable,Equatable,Sendable {
    let id:String;let code:String;let name:String;let status:String;let version:Int
    func validate() throws {
        guard AdminCatalogControlWire.id(id),!code.isEmpty,code.count<=128,!name.isEmpty,name.count<=256,
              AdminCatalogCategory.statuses.contains(status),version>0 else { throw AdminCatalogClassificationError.invalidResponse }
    }
}
struct AdminCatalogClassificationCandidate:Codable,Equatable,Sendable {
    let itemId:String;let name:String;let expectedVersion:Int;let nextVersion:Int
    let branchId:String?;let branchName:String?;let activityId:String
    let amount:String;let currency:String;let reason:String
    let status:String;let visibility:String;let effectiveMode:String;let sourceHash:String;let scopeHash:String;let categoryHash:String
    let previousCategory:AdminCatalogClassificationCategory?;let category:AdminCatalogClassificationCategory;let categoryPath:[AdminCatalogClassificationCategory]
    var preservation:AdminCatalogClassificationPreservation? = nil
    func validate() throws {
        try preservation?.validate(status:status)
        guard [itemId,activityId].allSatisfy(AdminCatalogControlWire.id),
              branchId.map(AdminCatalogControlWire.id) ?? true,(branchId == nil)==(branchName == nil),
              branchName.map({ !$0.isEmpty }) ?? true,
              !name.isEmpty,name.count<=256,expectedVersion>0,expectedVersion<Int.max,nextVersion==expectedVersion+1,
              AdminCatalogPriceWire.amount(amount)==amount,currency.range(of:"^[A-Z]{3}$",options:.regularExpression) != nil,
              AdminCatalogPriceWire.reason(reason),AdminCatalogClassificationWire.statuses.contains(status),
              category.status=="ACTIVE",visibility=="PRIVATE",effectiveMode=="ON_CONFIRMATION",
              AdminCatalogPriceWire.hash(sourceHash),AdminCatalogPriceWire.hash(scopeHash),AdminCatalogPriceWire.hash(categoryHash),
              !categoryPath.isEmpty,categoryPath.count<=17,categoryPath.first==category,
              Set(categoryPath.map(\.id)).count==categoryPath.count,categoryPath.allSatisfy({$0.status=="ACTIVE"}),
              previousCategory?.id != category.id else { throw AdminCatalogClassificationError.invalidResponse }
        try category.validate();try previousCategory?.validate();for value in categoryPath { try value.validate() }
    }
}
struct AdminCatalogClassificationPreview:Codable,Equatable,Sendable {
    let schemaVersion:Int;let organizationId:String;let previewId:String;let previewHash:String;let expiresAt:String
    let candidate:AdminCatalogClassificationCandidate;let assigned:Bool
    func validate(organization:String,item:AdminCatalogControlItem,proposal:AdminCatalogClassificationProposal,now:Date=Date()) throws {
        try candidate.validate();try proposal.validate()
        if let source=proposal.preserveSource {
            guard source==item.sourceType,let detail=candidate.preservation,detail.sourceType==source,
                  detail.templateReference==item.templateReference,detail.globalCatalogId==item.globalCatalogId else {
                throw AdminCatalogClassificationError.invalidResponse
            }
        } else {
            guard item.sourceType=="MANUAL",candidate.preservation==nil else { throw AdminCatalogClassificationError.invalidResponse }
        }
        guard schemaVersion==1,organizationId==organization,!assigned,AdminCatalogPriceWire.uuid(previewId),AdminCatalogPriceWire.hash(previewHash),
              let expiry=AdminCatalogControlWire.timestamp(expiresAt),expiry>now,expiry.timeIntervalSince(now)<=330,
              AdminCatalogClassificationWire.canReview(item),candidate.status==item.status,
              candidate.category.id==proposal.categoryId,candidate.category.version==proposal.categoryVersion,
              candidate.itemId==item.id,candidate.name==item.localName,candidate.expectedVersion==item.version,candidate.expectedVersion==proposal.expectedVersion,
              candidate.amount==AdminCatalogPriceWire.amount(item.priceAmount),candidate.currency==item.currency,candidate.reason==proposal.reason,
              candidate.branchId==item.branchId,candidate.branchName==item.branchName,candidate.activityId==item.activityId else { throw AdminCatalogClassificationError.invalidResponse }
    }
}
struct AdminCatalogClassificationReceipt:Codable,Equatable,Sendable {
    let schemaVersion:Int;let organizationId:String;let itemId:String;let previewId:String;let previewHash:String;let requestKey:String
    let commandId:String;let auditId:String;let catalogRevision:String;let catalogRevisionId:String
    let previousVersion:Int;let version:Int;let candidate:AdminCatalogClassificationCandidate;let effectiveAt:String;let assigned:Bool
    func validate(organization:String,preview:AdminCatalogClassificationPreview,key:String) throws {
        try candidate.validate()
        guard schemaVersion==1,organizationId==organization,organizationId==preview.organizationId,assigned,candidate==preview.candidate,
              itemId==candidate.itemId,previousVersion==candidate.expectedVersion,version==candidate.nextVersion,
              previewId==preview.previewId,previewHash==preview.previewHash,requestKey==key,
              [key,commandId,auditId,catalogRevisionId].allSatisfy(AdminCatalogPriceWire.uuid),
              catalogRevision.range(of:"^category:[1-9][0-9]*:[0-9a-f]{32}$",options:.regularExpression) != nil,
              AdminCatalogControlWire.timestamp(effectiveAt) != nil else { throw AdminCatalogClassificationError.invalidResponse }
    }
}
@MainActor protocol AdminCatalogClassificationRepository {
    func context(organizationId:String) throws -> String
    func preview(organizationId:String,item:AdminCatalogControlItem,proposal:AdminCatalogClassificationProposal) async throws -> AdminCatalogClassificationPreview
    func confirm(organizationId:String,itemId:String,preview:AdminCatalogClassificationPreview,key:String) async throws -> AdminCatalogClassificationReceipt
}

// Canonical quantity definitions and product packaging consultation
import Foundation

enum AdminCatalogQuantityMode:Equatable,Sendable {
    case units,unit(String),packaging(String),packagingPreview(String,Int)
    var key:String { switch self { case .units:return "units";case .unit(let id):return "unit:"+id;case .packaging(let id):return "packaging:"+id;case .packagingPreview(let id,let count):return "packaging:"+id+":"+String(count) } }
    var isDetail:Bool { if case .unit = self { return true };return false }
    var isPackaging:Bool {
        switch self { case .packaging, .packagingPreview:return true;default:return false }
    }
    var packageCount:Int? {
        if case .packagingPreview(_,let count) = self { return count }
        return nil
    }
    var path:String { switch self { case .units:return "/api/v1/admin/catalog/control/units";case .unit(let id):return "/api/v1/admin/catalog/control/units/"+id;case .packaging(let id),.packagingPreview(let id,_):return "/api/v1/admin/catalog/control/items/"+id+"/packaging" } }
    func validate() throws {
        switch self {
        case .units:break
        case .unit(let id):guard AdminCatalogQuantityWire.uuid(id) else { throw AdminCatalogControlError.invalidResponse }
        case .packaging(let id):guard AdminCatalogControlWire.id(id) else { throw AdminCatalogControlError.invalidResponse }
        case .packagingPreview(let id,let count):
            guard AdminCatalogControlWire.id(id), (1...999999).contains(count) else { throw AdminCatalogControlError.invalidResponse }
        }
    }
}
enum AdminCatalogQuantityWire {
    static func packageCount(_ text:String) -> Int? {
        guard matches(text, "^[1-9][0-9]{0,5}$") else { return nil }
        return Int(text)
    }
    static func matches(_ s:String,_ pattern:String)->Bool { !s.isEmpty && s.range(of:pattern,options:.regularExpression)==(s.startIndex..<s.endIndex) }
    static func uuid(_ s:String)->Bool { matches(s,"^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$") }
    // Preserve all 38 digits as text; never pass quantities through binary floating point.
    static func decimal(_ s:String)->String? {
        guard matches(s,"^(0|[1-9][0-9]{0,25})(\\.[0-9]{1,12})?$") else { return nil }
        var value=s
        if value.contains(".") { while value.last=="0" { value.removeLast() };if value.last=="." { value.removeLast() } }
        return value=="0" ? nil : value
    }
    static func interval(_ from:String,_ until:String?) throws -> (Date,Date?) {
        guard let start=AdminCatalogControlWire.timestamp(from) else { throw AdminCatalogControlError.invalidResponse }
        if let until { guard let end=AdminCatalogControlWire.timestamp(until),end>start else { throw AdminCatalogControlError.invalidResponse };return (start,end) }
        return (start,nil)
    }
    static func contains(_ range:(Date,Date?),_ date:Date)->Bool { range.0<=date && (range.1.map {$0>date} ?? true) }
}
struct AdminCatalogQuantityUnit:Codable,Equatable,Identifiable,Sendable {
    let id:String;let code:String;let category:String;let symbol:String;let decimalScale:Int;let roundingMode:String
    let status:String;let version:Int;let validFrom:String;let validUntil:String?;let effectiveNow:Bool
    var statusTitle:String { ["DRAFT":"Borrador","ACTIVE":"Activa","INACTIVE":"Inactiva","SUPERSEDED":"Sustituida"][status] ?? status }
    var categoryTitle:String { ["MASS":"Masa","VOLUME":"Volumen","LENGTH":"Longitud","AREA":"Área","TIME":"Tiempo","COUNT":"Cantidad","PACKAGING":"Presentación","APPROVED_CUSTOM":"Personalizada"][category] ?? category }
    var roundingTitle:String { ["UNNECESSARY":"Sin redondeo","HALF_UP":"Mitad hacia arriba","HALF_EVEN":"Mitad al par","DOWN":"Hacia cero","UP":"Lejos de cero"][roundingMode] ?? roundingMode }
    func validate(asOf:Date) throws {
        let range=try AdminCatalogQuantityWire.interval(validFrom,validUntil)
        guard AdminCatalogQuantityWire.uuid(id),AdminCatalogQuantityWire.matches(code,"^[A-Z0-9][A-Z0-9._-]{0,31}$"),
              !symbol.isEmpty,symbol.count<=32,(0...12).contains(decimalScale),version>0,
              ["MASS","VOLUME","LENGTH","AREA","TIME","COUNT","PACKAGING","APPROVED_CUSTOM"].contains(category),
              ["UNNECESSARY","HALF_UP","HALF_EVEN","DOWN","UP"].contains(roundingMode),
              ["DRAFT","ACTIVE","INACTIVE","SUPERSEDED"].contains(status),
              effectiveNow==(status=="ACTIVE" && AdminCatalogQuantityWire.contains(range,asOf)) else { throw AdminCatalogControlError.invalidResponse }
    }
}
struct AdminCatalogQuantityConversion:Codable,Equatable,Sendable {
    let id:String;let fromUnitId:String;let toUnitId:String;let factor:String;let version:Int
    let scopeType:String?;let productId:String?;let validFrom:String;let validUntil:String?
    func validate() throws {
        _=try AdminCatalogQuantityWire.interval(validFrom,validUntil)
        guard [id,fromUnitId,toUnitId].allSatisfy(AdminCatalogQuantityWire.uuid),fromUnitId != toUnitId,
              AdminCatalogQuantityWire.decimal(factor) != nil,version>0,
              scopeType.map({!$0.isEmpty && $0.count<=128}) ?? true,productId.map(AdminCatalogControlWire.id) ?? true else { throw AdminCatalogControlError.invalidResponse }
    }
}
struct AdminCatalogQuantityProduct:Codable,Equatable,Sendable {
    struct CatalogUnit:Codable,Equatable,Sendable {
        let id:String;let code:String;let name:String;let symbol:String?;let status:String;let version:Int
    }
    let id:String;let name:String;let status:String;let version:Int;let catalogUnit:CatalogUnit?
    func validate(id expected:String) throws {
        guard id==expected,AdminCatalogControlWire.id(id),!name.isEmpty,name.count<=256,version>0,
              ["DRAFT","ACTIVE","PAUSED","OUT_OF_STOCK","ARCHIVED"].contains(status) else { throw AdminCatalogControlError.invalidResponse }
        if let u=catalogUnit {
            guard AdminCatalogControlWire.id(u.id),!u.code.isEmpty,u.code.count<=128,!u.name.isEmpty,u.name.count<=256,
                  u.version>0,["ACTIVE","INACTIVE","ARCHIVED"].contains(u.status),u.symbol.map({$0.count<=32}) ?? true else { throw AdminCatalogControlError.invalidResponse }
        }
    }
}
struct AdminCatalogPackagingCalculation:Codable,Equatable,Sendable {
    enum Status:String,Codable,Sendable { case ready="READY", unavailable="UNAVAILABLE", roundingRequired="ROUNDING_REQUIRED", outOfRange="OUT_OF_RANGE", precisionLimit="PRECISION_LIMIT" }
    let status:Status
    let amount:String?

    func validate(for row:AdminCatalogPackagingLevel) throws {
        guard row.effectiveNow == (status != .unavailable) else { throw AdminCatalogControlError.invalidResponse }
        if status == .ready {
            guard let amount, let target=row.containedUnit,
                  amount=="0" || AdminCatalogQuantityWire.decimal(amount)==amount else { throw AdminCatalogControlError.invalidResponse }
            let fraction = amount.split(separator:".").dropFirst().first
            guard (fraction?.count ?? 0) <= target.decimalScale else { throw AdminCatalogControlError.invalidResponse }
        } else {
            guard amount==nil, status != .roundingRequired || row.containedUnit?.roundingMode=="UNNECESSARY",
                  status != .precisionLimit || row.containedUnit?.roundingMode=="HALF_EVEN" else { throw AdminCatalogControlError.invalidResponse }
        }
    }
}
struct AdminCatalogPackagingLevel:Codable,Equatable,Identifiable,Sendable {
    let calculation:AdminCatalogPackagingCalculation?
    let id:String;let code:String;let productId:String;let version:Int
    let packagingUnitId:String;let containedUnitId:String;let conversionId:String
    let packagingUnit:AdminCatalogQuantityUnit?;let containedUnit:AdminCatalogQuantityUnit?
    let containedQuantity:String;let conversion:AdminCatalogQuantityConversion?;let barcode:String?
    let validFrom:String;let validUntil:String;let issues:[String];let effectiveNow:Bool
    var quantityTitle:String { AdminCatalogQuantityWire.decimal(containedQuantity) ?? containedQuantity }
    var issueTitles:[String] { issues.map { ["MISSING_REFERENCE":"Falta una definición relacionada.","CONVERSION_SCOPE":"La conversión no corresponde al producto.","CONVERSION_UNITS":"La conversión usa otras unidades.","FACTOR_MISMATCH":"La cantidad y el factor no coinciden.","DIMENSION_MISMATCH":"Las dimensiones no son compatibles.","PERIOD_MISMATCH":"Las vigencias no cubren la presentación."][$0] ?? $0 } }
    func validate(product expected:String,asOf:Date) throws {
        let period=try AdminCatalogQuantityWire.interval(validFrom,validUntil)
        guard [id,packagingUnitId,containedUnitId,conversionId].allSatisfy(AdminCatalogQuantityWire.uuid),
              packagingUnitId != containedUnitId,productId==expected,!code.isEmpty,code.count<=128,version>0,
              AdminCatalogQuantityWire.decimal(containedQuantity) != nil,
              barcode.map({AdminCatalogQuantityWire.matches($0,"^[0-9]{8,14}$")}) ?? true else { throw AdminCatalogControlError.invalidResponse }
        if let s=packagingUnit { try s.validate(asOf:asOf);guard s.id==packagingUnitId else { throw AdminCatalogControlError.invalidResponse } }
        if let t=containedUnit { try t.validate(asOf:asOf);guard t.id==containedUnitId else { throw AdminCatalogControlError.invalidResponse } }
        if let c=conversion { try c.validate();guard c.id==conversionId else { throw AdminCatalogControlError.invalidResponse } }
        var expectedIssues:[String]=[]
        if packagingUnit==nil || containedUnit==nil || conversion==nil { expectedIssues.append("MISSING_REFERENCE") }
        if let c=conversion {
            if c.scopeType != "CATALOG_ITEM" || c.productId != productId { expectedIssues.append("CONVERSION_SCOPE") }
            if c.fromUnitId != packagingUnitId || c.toUnitId != containedUnitId { expectedIssues.append("CONVERSION_UNITS") }
            if AdminCatalogQuantityWire.decimal(c.factor) != AdminCatalogQuantityWire.decimal(containedQuantity) { expectedIssues.append("FACTOR_MISMATCH") }
        }
        if let s=packagingUnit,let t=containedUnit,s.category != "PACKAGING" || ["PACKAGING","APPROVED_CUSTOM"].contains(t.category) { expectedIssues.append("DIMENSION_MISMATCH") }
        var ranges:[(Date,Date?)]=[]
        if let s=packagingUnit { ranges.append(try AdminCatalogQuantityWire.interval(s.validFrom,s.validUntil)) }
        if let t=containedUnit { ranges.append(try AdminCatalogQuantityWire.interval(t.validFrom,t.validUntil)) }
        if let c=conversion { ranges.append(try AdminCatalogQuantityWire.interval(c.validFrom,c.validUntil)) }
        if ranges.contains(where:{$0.0>period.0 || ($0.1.map {$0<period.1!} ?? false)}) { expectedIssues.append("PERIOD_MISMATCH") }
        let conversionCurrent=try conversion.map { AdminCatalogQuantityWire.contains(try AdminCatalogQuantityWire.interval($0.validFrom,$0.validUntil),asOf) } ?? false
        guard issues==expectedIssues,effectiveNow==(issues.isEmpty && AdminCatalogQuantityWire.contains(period,asOf) && packagingUnit?.effectiveNow==true && containedUnit?.effectiveNow==true && conversionCurrent) else { throw AdminCatalogControlError.invalidResponse }
    }
}
struct AdminCatalogQuantityPage:Codable,Equatable,Sendable {
    let packageCount:Int?
    let schemaVersion:Int;let organizationId:String;let actorMembershipId:String
    let readOnly:Bool;let canMutate:Bool;let kind:String;let asOf:String
    let units:[AdminCatalogQuantityUnit];let packaging:[AdminCatalogPackagingLevel];let product:AdminCatalogQuantityProduct?
    let hasMore:Bool;let nextCursor:String?
    var ids:[String] { kind=="UNITS" ? units.map(\.id) : packaging.map(\.id) }
    func validate(organization:String,mode:AdminCatalogQuantityMode = .units,after:String?=nil,limit:Int=25) throws {
        try mode.validate()
        guard schemaVersion==1,readOnly,!canMutate,packageCount==mode.packageCount,!organization.isEmpty,organizationId==organization,
              AdminCatalogControlWire.id(actorMembershipId),let timestamp=AdminCatalogControlWire.timestamp(asOf),
              kind==(mode.isPackaging ? "PACKAGING" : "UNITS"),(1...50).contains(limit),ids.count<=limit,
              Set(ids).count==ids.count,hasMore ? (ids.count==limit && nextCursor==ids.last) : nextCursor==nil else { throw AdminCatalogControlError.invalidResponse }
        if let after { guard AdminCatalogQuantityWire.uuid(after),ids.allSatisfy({$0>after}) else { throw AdminCatalogControlError.invalidResponse } }
        for (a,b) in zip(ids,ids.dropFirst()) { guard a<b else { throw AdminCatalogControlError.invalidResponse } }
        switch mode {
        case .units,.unit:
            guard product==nil,packaging.isEmpty else { throw AdminCatalogControlError.invalidResponse }
            for u in units { try u.validate(asOf:timestamp) }
            if case .unit(let id)=mode { guard ids==[id],!hasMore,after==nil else { throw AdminCatalogControlError.invalidResponse } }
        case .packaging(let id),.packagingPreview(let id,_):
            guard units.isEmpty,let product else { throw AdminCatalogControlError.invalidResponse }
            try product.validate(id:id)
            for p in packaging {
                try p.validate(product:id,asOf:timestamp)
                guard (p.calculation != nil) == (packageCount != nil) else { throw AdminCatalogControlError.invalidResponse }
                try p.calculation?.validate(for:p)
            }
        }
    }
}
@MainActor protocol AdminCatalogQuantityRepository {
    func context(organizationId:String) throws -> String
    func read(organizationId:String,mode:AdminCatalogQuantityMode,query:String,after:String?) async throws -> AdminCatalogQuantityPage
}
