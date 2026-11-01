//
//  AdminProfileCapabilityModels.swift
//  Nexo Admin
//
//  Created by José Ruiz on 8/9/26.
//

import Foundation

struct AdminGovernanceBusinessProfile: Identifiable, Equatable, Sendable {
    let id: String
    let profileCode: String
    let displayName: String
    let status: String
    let version: Int
    let configurationOnly: Bool
    let effectiveFrom: String
    let effectiveTo: String?
    let createdAt: String
    let definitionStatus: String
    let capabilityBundle: AdminGovernanceCapabilityBundleReference
    let issueCount: Int
    let validOperationalContext: Bool

    var statusTitle: String { status.readableSnakeCase }
}

struct AdminGovernanceCapabilityBundleReference: Equatable, Sendable {
    let id: String
    let bundleCode: String
    let displayName: String
    let status: String
}

struct AdminGovernanceCapabilityBundle: Identifiable, Equatable, Sendable {
    let id: String
    let bundleCode: String
    let displayName: String
    let status: String
    let version: Int
    let effectiveFrom: String
    let effectiveTo: String?
    let memberCount: Int
    let requiredMemberCount: Int

    var statusTitle: String { status.readableSnakeCase }
}

struct AdminGovernanceCapability: Identifiable, Equatable, Sendable {
    let id: String
    let capabilityCode: String
    let ownerDomain: String
    let status: String
    let version: Int
    let implementationRef: String
    let migrationRef: String
    let permissionRef: String
    let countryGateRef: String
    let professionalGateRef: String?
    let accountingGateRef: String
    let uiVisible: Bool
    let effectiveFrom: String
    let effectiveTo: String?
    let issueCount: Int
    let ready: Bool
    let dependencyCount: Int
    let gateCount: Int
    let readyGateCount: Int

    var statusTitle: String { status.readableSnakeCase }
}

struct AdminProfileCapabilityReadinessAggregate: Equatable, Sendable {
    let total: Int
    let ready: Int
    let blocked: Int
}

struct AdminProfileCapabilityReadiness: Equatable, Sendable {
    let organizationId: String
    let ready: Bool
    let overallStatus: String
    let generatedAt: String
    let businessProfiles: AdminProfileCapabilityReadinessAggregate
    let capabilities: AdminProfileCapabilityReadinessAggregate
}

struct AdminProfileCapabilityHistoryEntry: Identifiable, Equatable, Sendable {
    let id: String
    let priorStatus: String?
    let resultingStatus: String
    let effectiveAt: String
    let changedAt: String
    let changedBy: String
    let reason: String
}

struct AdminProfileCapabilityLifecycleResult: Equatable, Sendable {
    let organizationId: String
    let resourceType: String
    let resourceId: String
    let resourceCode: String
    let resourceStatus: String
    let planId: String
    let planStatus: String
    let result: String
    let reason: String
    let effectiveAt: String
    let requestedAt: String
    let appliedAt: String?
    let idempotencyReplayed: Bool
}

struct AdminProfileCapabilityAuthorization: Equatable, Sendable {
    let permissions: Set<String>

    init(permissions: Set<String>) {
        self.permissions = Set(permissions.map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        })
    }

    var canViewBusinessProfiles: Bool { grants("business_profiles.view") }
    var canManageBusinessProfiles: Bool { grants("business_profiles.lifecycle.manage") }
    var canViewCapabilities: Bool { grants("capabilities.view") }
    var canManageCapabilities: Bool { grants("capabilities.lifecycle.manage") }
    var canViewReadiness: Bool { canViewBusinessProfiles && canViewCapabilities }
    var canReadAnything: Bool { canViewBusinessProfiles || canViewCapabilities }

    private func grants(_ permission: String) -> Bool {
        permissions.contains("*")
            || permissions.contains("admin.full_access")
            || permissions.contains("business.full_access")
            || permissions.contains(permission)
    }
}

enum AdminProfileCapabilityLoadState: Equatable, Sendable {
    case idle
    case loading
    case loaded
    case forbidden(String)
    case failed(String)
}

enum AdminGovernanceResourceKind: String, Equatable, Sendable {
    case businessProfile
    case capability
}

struct AdminGovernanceResourceReference: Equatable, Sendable {
    let kind: AdminGovernanceResourceKind
    let id: String
    let code: String
    let displayName: String
}

struct AdminProfileCapabilityPendingMutation: Identifiable, Equatable, Sendable {
    let id: UUID
    let resource: AdminGovernanceResourceReference
    let requestedStatus: String
    let reason: String
    let effectiveAt: String?
    let idempotencyKey: String
}

struct AdminProfileCapabilityReadBack: Equatable, Sendable {
    let lifecycle: AdminProfileCapabilityLifecycleResult
    let refreshedStatus: String
    let historyCount: Int
}

enum AdminProfileCapabilityContractError: LocalizedError, Equatable, Sendable {
    case inconsistentOrganization
    case invalidResourceReadBack
    case invalidReason
    case invalidStatus
    case lastOperationalContext
    case permissionDenied

    var errorDescription: String? {
        switch self {
        case .inconsistentOrganization:
            "Server devolvió organizaciones distintas en una misma lectura."
        case .invalidResourceReadBack:
            "Server confirmó la operación, pero el read-back no devolvió el recurso esperado."
        case .invalidReason:
            "Ingresa un motivo de 1 a 500 caracteres."
        case .invalidStatus:
            "El estado solicitado no pertenece al contrato del recurso."
        case .lastOperationalContext:
            "No se puede desactivar el último perfil que mantiene un contexto operativo válido."
        case .permissionDenied:
            "Tu sesión no tiene permiso efectivo para realizar esta operación."
        }
    }
}
