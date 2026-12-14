//
//  AdminSupplierModels.swift
//  Nexo Admin
//
//  Created by José Ruiz on 29/7/26.
//
//  27R.N.2 — Supplier master domain and authorization boundary.
//

import Foundation

enum AdminSupplierStatus: String, CaseIterable, Identifiable, Sendable {
    case active = "ACTIVE"
    case inactive = "INACTIVE"
    case blocked = "BLOCKED"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .active: return "Activo"
        case .inactive: return "Inactivo"
        case .blocked: return "Bloqueado"
        }
    }

    var systemImage: String {
        switch self {
        case .active: return "checkmark.circle.fill"
        case .inactive: return "pause.circle.fill"
        case .blocked: return "xmark.octagon.fill"
        }
    }
}

enum AdminSupplierStatusFilter: String, CaseIterable, Identifiable, Sendable {
    case all = "ALL"
    case active = "ACTIVE"
    case inactive = "INACTIVE"
    case blocked = "BLOCKED"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "Todos"
        case .active: return "Activos"
        case .inactive: return "Inactivos"
        case .blocked: return "Bloqueados"
        }
    }

    var apiValue: String? { self == .all ? nil : rawValue }
}

enum AdminSupplierIdentificationType: String, CaseIterable, Identifiable, Sendable {
    case ruc = "RUC"
    case cedula = "CEDULA"
    case passport = "PASSPORT"
    case foreignTaxId = "FOREIGN_TAX_ID"
    case other = "OTHER"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .ruc: return "RUC"
        case .cedula: return "Cédula"
        case .passport: return "Pasaporte"
        case .foreignTaxId: return "Identificación fiscal extranjera"
        case .other: return "Otra"
        }
    }
}

enum AdminSupplierPaymentTermsMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case immediate = "IMMEDIATE"
    case netDays = "NET_DAYS"
    case custom = "CUSTOM"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .immediate: return "Pago inmediato"
        case .netDays: return "Crédito en días"
        case .custom: return "Condición personalizada"
        }
    }
}

struct AdminSupplierContact: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let role: String?
    let email: String?
    let phone: String?
    let isPrimary: Bool
    let notes: String?
}

struct AdminSupplierPaymentTerms: Equatable, Sendable {
    let mode: AdminSupplierPaymentTermsMode
    let netDays: Int?
    let label: String?
    let notes: String?

    var title: String {
        switch mode {
        case .immediate:
            return "Pago inmediato"
        case .netDays:
            return "Crédito a \(netDays ?? 0) días"
        case .custom:
            return label ?? "Condición personalizada"
        }
    }
}

struct AdminSupplier: Identifiable, Equatable, Sendable {
    let id: String
    let legalName: String
    let tradeName: String?
    let identificationType: AdminSupplierIdentificationType?
    let identificationNumber: String?
    let email: String?
    let phone: String?
    let address: String?
    let categories: [String]
    let contacts: [AdminSupplierContact]?
    let paymentTerms: AdminSupplierPaymentTerms
    let defaultCurrency: String
    let status: AdminSupplierStatus
    let notes: String?
    let createdAt: String
    let createdBy: String
    let updatedAt: String
    let updatedBy: String
    let version: Int64

    var displayName: String { tradeName?.trimmedOrNil ?? legalName }
    var secondaryName: String? { displayName == legalName ? nil : legalName }
    var sensitiveFieldsAvailable: Bool { contacts != nil }
}

struct AdminSupplierPage: Equatable, Sendable {
    let suppliers: [AdminSupplier]
    let nextCursor: String?
    let hasMore: Bool
}

struct AdminSupplierMutationResult: Equatable, Sendable {
    let supplier: AdminSupplier
    let requestId: String?
    let idempotencyReplayed: Bool?
}

struct AdminSupplierListQuery: Equatable, Sendable {
    let query: String?
    let status: AdminSupplierStatusFilter
    let category: String?
    let limit: Int
    let cursor: String?
}

struct AdminSupplierContactInput: Identifiable, Equatable, Sendable {
    let localId: UUID
    var serverId: String?
    var name: String
    var role: String
    var email: String
    var phone: String
    var isPrimary: Bool
    var notes: String

    var id: UUID { localId }

    init(
        localId: UUID = UUID(),
        serverId: String? = nil,
        name: String = "",
        role: String = "",
        email: String = "",
        phone: String = "",
        isPrimary: Bool = false,
        notes: String = ""
    ) {
        self.localId = localId
        self.serverId = serverId
        self.name = name
        self.role = role
        self.email = email
        self.phone = phone
        self.isPrimary = isPrimary
        self.notes = notes
    }
}

struct AdminSupplierWriteInput: Equatable, Sendable {
    var legalName: String
    var tradeName: String
    var identificationType: AdminSupplierIdentificationType?
    var identificationNumber: String
    var email: String
    var phone: String
    var address: String
    var categories: [String]
    var contacts: [AdminSupplierContactInput]
    var paymentTermsMode: AdminSupplierPaymentTermsMode
    var netDays: Int?
    var paymentTermsLabel: String
    var paymentTermsNotes: String
    var notes: String
    var expectedVersion: Int64?
    let idempotencyKey: String
    var importSource: SupplierImportSource? = nil
    var profileApproval: SupplierEditApproval? = nil
}

struct AdminSupplierStatusInput: Equatable, Sendable {
    let status: AdminSupplierStatus
    let reason: String
    let expectedVersion: Int64
    let idempotencyKey: String
    var origin: APICommandContext? = nil
}

enum AdminSupplierAccess {
    static func canView(_ permissions: Set<String>) -> Bool {
        PermissionSet(permissions).can(PermissionCatalog.suppliersView) || permissions.contains("business.full_access")
    }

    static func canViewSensitive(_ permissions: Set<String>) -> Bool {
        canView(permissions) && (PermissionSet(permissions).can(PermissionCatalog.suppliersSensitiveView) || permissions.contains("business.full_access"))
    }

    static func canCreate(_ permissions: Set<String>) -> Bool {
        canView(permissions) && (PermissionSet(permissions).can(PermissionCatalog.suppliersCreate) || permissions.contains("business.full_access"))
    }

    static func canUpdate(_ permissions: Set<String>) -> Bool {
        canViewSensitive(permissions) && (PermissionSet(permissions).can(PermissionCatalog.suppliersUpdate) || permissions.contains("business.full_access"))
    }

    static func canManageStatus(_ permissions: Set<String>) -> Bool {
        canView(permissions) && (PermissionSet(permissions).can(PermissionCatalog.suppliersStatusManage) || permissions.contains("business.full_access"))
    }
}

protocol AdminSupplierContextProviding: Sendable {
    func supplierReadContext() throws -> APICommandContext?
}

extension AdminSupplierContextProviding {
    func supplierReadContext() throws -> APICommandContext? { nil }
}

protocol AdminSupplierRepository: AdminSupplierContextProviding, SupplierMatchSource {
    func reviewProfile(_ draft: AdminSupplierProfileDraft, origin: APICommandContext) async throws -> AdminSupplierProfileReview
    func reviewTerms(id: String, draft: AdminSupplierTermsDraft, origin: APICommandContext) async throws -> AdminSupplierTermsReview
    func applyTerms(id: String, draft: AdminSupplierTermsDraft, key: String, origin: APICommandContext) async throws -> AdminSupplierMutationResult

    func previewStatus(id: String, input: AdminSupplierStatusInput) async throws -> AdminSupplierStatusReview
    func listSuppliers(query: AdminSupplierListQuery) async throws -> AdminSupplierPage
    func getSupplier(id: String) async throws -> AdminSupplier
    func reviewSupplier(_ input: AdminSupplierWriteInput) async throws -> AdminSupplierRegistrationReview
    func reviewSupplier(_ input: AdminSupplierWriteInput, origin: APICommandContext) async throws -> AdminSupplierRegistrationReview
    func registerImportRow(_ input: AdminSupplierWriteInput, origin: APICommandContext) async throws -> SupplierImportReceipt
    func importReversal(_ request: SupplierImportReversalRequest, origin: APICommandContext, operation: SupplierImportReversalOperation) async throws -> SupplierImportReversalDecision
    func createSupplier(_ input: AdminSupplierWriteInput, reviewToken: String?) async throws -> AdminSupplierMutationResult
    func createSupplier(_ input: AdminSupplierWriteInput) async throws -> AdminSupplierMutationResult
    func updateSupplier(id: String, input: AdminSupplierWriteInput) async throws -> AdminSupplierMutationResult
    func changeSupplierStatus(id: String, input: AdminSupplierStatusInput) async throws -> AdminSupplierMutationResult
}

struct AdminSupplierRegistrationReview: Decodable, Equatable, Sendable {
    enum Decision: String, Decodable, Sendable { case clear = "CLEAR", reviewName = "REVIEW_NAME", identityConflict = "IDENTITY_CONFLICT" }
    struct Match: Decodable, Equatable, Identifiable, Sendable { let id: String; let name: String }
    let decision: Decision
    let matchCount: Int
    let matches: [Match]
    let reviewToken: String?
    var importStatus: SupplierImportStatus? = nil

    func validate() throws {
        switch decision {
        case .clear, .identityConflict:
            guard matchCount == 0, matches.isEmpty, reviewToken == nil else { throw AdminSupplierRegistrationError.invalidResponse }
        case .reviewName:
            guard matchCount > 0, matches.count == min(matchCount, 5), Set(matches.map(\.id)).count == matches.count,
                  matches.allSatisfy({ !$0.name.isEmpty && $0.id.hasPrefix("sup_") }),
                  let token = reviewToken, token.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil else {
                throw AdminSupplierRegistrationError.invalidResponse
            }
        }
    }
}

enum AdminSupplierRegistrationError: Error, LocalizedError {
    case nameReview, identityConflict, manualReview, keyReused, invalidDraft, invalidResponse
    var errorDescription: String? {
        switch self {
        case .nameReview: return "Hay proveedores con el mismo nombre. Revisa las coincidencias antes de crear otro."
        case .identityConflict: return "La identificación ya está registrada en esta organización. Revisa el registro antes de continuar."
        case .manualReview: return "El alta requiere revisión. Consulta con quien administra los proveedores."
        case .keyReused: return "Ya se registró otra solicitud con esta clave. Vuelve al directorio y comprueba el alta."
        case .invalidDraft: return "Revisa los datos del proveedor, la identificación y las condiciones de pago."
        case .invalidResponse: return "No se pudo verificar la respuesta del registro de proveedores."
        }
    }
}

extension AdminSupplierRepository {
    func reviewProfile(_ draft: AdminSupplierProfileDraft, origin: APICommandContext) async throws -> AdminSupplierProfileReview {
        throw SupplierEditError.locked
    }

    func reviewTerms(id: String, draft: AdminSupplierTermsDraft, origin: APICommandContext) async throws -> AdminSupplierTermsReview {
        throw AdminSupplierTermsError.invalidResponse
    }

    func applyTerms(id: String, draft: AdminSupplierTermsDraft, key: String, origin: APICommandContext) async throws -> AdminSupplierMutationResult {
        throw AdminSupplierTermsError.invalidResponse
    }


    func previewStatus(id: String, input: AdminSupplierStatusInput) async throws -> AdminSupplierStatusReview {
        throw AdminSupplierStatusError.invalidResponse
    }

    func reviewSupplier(_ input: AdminSupplierWriteInput) async throws -> AdminSupplierRegistrationReview {
        throw AdminSupplierRegistrationError.invalidResponse
    }

    func reviewSupplier(_ input: AdminSupplierWriteInput, origin: APICommandContext) async throws -> AdminSupplierRegistrationReview {
        throw AdminSupplierRegistrationError.invalidResponse
    }

    func importReversal(_ request: SupplierImportReversalRequest, origin: APICommandContext, operation: SupplierImportReversalOperation) async throws -> SupplierImportReversalDecision {
        throw AdminSupplierRegistrationError.invalidResponse
    }

    func registerImportRow(_ input: AdminSupplierWriteInput, origin: APICommandContext) async throws -> SupplierImportReceipt {
        throw AdminSupplierRegistrationError.invalidResponse
    }

    func createSupplier(_ input: AdminSupplierWriteInput, reviewToken: String?) async throws -> AdminSupplierMutationResult {
        guard reviewToken == nil else { throw AdminSupplierRegistrationError.invalidResponse }
        return try await createSupplier(input)
    }
}

struct AdminSupplierStatusReview: Decodable, Equatable, Sendable {
    let supplierId: String
    let previousStatus: String
    let status: String
    let expectedVersion: Int64
}

enum AdminSupplierStatusError: Error, Equatable, LocalizedError {
    case outdated, unchanged, keyReused, invalidInput, invalidResponse
    var errorDescription: String? {
        switch self {
        case .outdated, .unchanged: return "La ficha cambió. Cierra este formulario y revisa la versión actualizada."
        case .keyReused: return "Esta solicitud ya se utilizó para otro cambio. Vuelve a abrir la ficha."
        case .invalidInput: return "Revisa el estado y escribe un motivo de hasta 1000 caracteres."
        case .invalidResponse: return "No se pudo verificar el cambio de estado del proveedor."
        }
    }
}

struct AdminOrderTerms: Codable, Equatable, Sendable {
    let mode: AdminSupplierPaymentTermsMode
    let netDays: Int?
    let label: String?

    var title: String {
        if mode == .netDays, netDays == nil { return mode.title }
        return AdminSupplierPaymentTerms(mode: mode, netDays: netDays, label: label, notes: nil).title
    }

    var validDraft: Bool {
        switch mode {
        case .immediate: return netDays == 0 && label == nil
        case .netDays: return netDays.map { (1...365).contains($0) } == true && label == nil
        case .custom: return netDays == nil && label?.trimmedOrNil != nil && (label?.utf16.count ?? 0) <= 256
        }
    }
}

struct AdminSupplierTermsDraft: Encodable, Equatable, Sendable {
    let terms: AdminOrderTerms
    let reason: String
    let expectedVersion: Int64
}

struct AdminSupplierTermsReview: Decodable, Equatable, Sendable {
    let supplierId: String
    let previousTerms: AdminOrderTerms
    let terms: AdminOrderTerms
    let expectedVersion: Int64

    func matches(id: String, draft: AdminSupplierTermsDraft) -> Bool {
        supplierId == id && expectedVersion == draft.expectedVersion && terms == draft.terms && previousTerms != terms
    }
}

enum AdminSupplierTermsError: Error, Equatable, LocalizedError {
    case outdated, unchanged, invalidInput, keyReused, invalidResponse
    var errorDescription: String? {
        switch self {
        case .outdated: return "La ficha cambió. Revisa las condiciones vigentes antes de confirmar."
        case .unchanged: return "El proveedor ya tiene estas condiciones de pago."
        case .invalidInput: return "Revisa la modalidad, el plazo y el motivo del cambio."
        case .keyReused: return "Esta solicitud ya se utilizó. Vuelve a revisar las condiciones."
        case .invalidResponse: return "No se pudo verificar la respuesta sobre las condiciones de pago."
        }
    }
}
