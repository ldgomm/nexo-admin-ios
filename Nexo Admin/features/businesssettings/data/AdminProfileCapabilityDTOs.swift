//
//  AdminProfileCapabilityDTOs.swift
//  Nexo Admin
//
//  Created by José Ruiz on 8/9/26.
//

import Foundation

struct AdminBusinessProfilesResponseDTO: Decodable, Sendable {
    let organizationId: String
    let businessProfiles: [AdminGovernanceBusinessProfileDTO]
}

struct AdminGovernanceBusinessProfileDTO: Decodable, Sendable {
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
    let capabilityBundle: AdminGovernanceCapabilityBundleReferenceDTO
    let issueCount: Int
    let validOperationalContext: Bool
}

struct AdminGovernanceCapabilityBundleReferenceDTO: Decodable, Sendable {
    let id: String
    let bundleCode: String
    let displayName: String
    let status: String
}

struct AdminCapabilityBundlesResponseDTO: Decodable, Sendable {
    let organizationId: String
    let capabilityBundles: [AdminGovernanceCapabilityBundleDTO]
}

struct AdminGovernanceCapabilityBundleDTO: Decodable, Sendable {
    let id: String
    let bundleCode: String
    let displayName: String
    let status: String
    let version: Int
    let effectiveFrom: String
    let effectiveTo: String?
    let memberCount: Int
    let requiredMemberCount: Int
}

struct AdminCapabilitiesResponseDTO: Decodable, Sendable {
    let organizationId: String
    let capabilities: [AdminGovernanceCapabilityDTO]
}

struct AdminGovernanceCapabilityDTO: Decodable, Sendable {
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
}

struct AdminProfileCapabilityReadinessDTO: Decodable, Sendable {
    let organizationId: String
    let ready: Bool
    let overallStatus: String
    let generatedAt: String
    let businessProfiles: AdminProfileCapabilityReadinessAggregateDTO
    let capabilities: AdminProfileCapabilityReadinessAggregateDTO
}

struct AdminProfileCapabilityReadinessAggregateDTO: Decodable, Sendable {
    let total: Int
    let ready: Int
    let blocked: Int
}

struct AdminBusinessProfileHistoryResponseDTO: Decodable, Sendable {
    let organizationId: String
    let businessProfileId: String
    let profileCode: String
    let history: [AdminProfileCapabilityHistoryEntryDTO]
}

struct AdminCapabilityHistoryResponseDTO: Decodable, Sendable {
    let organizationId: String
    let capabilityId: String
    let capabilityCode: String
    let history: [AdminProfileCapabilityHistoryEntryDTO]
}

struct AdminProfileCapabilityHistoryEntryDTO: Decodable, Sendable {
    let id: String
    let priorStatus: String?
    let resultingStatus: String
    let effectiveAt: String
    let changedAt: String
    let changedBy: String
    let reason: String
}

struct AdminProfileCapabilityLifecycleRequestDTO: Encodable, Sendable {
    let requestedStatus: String
    let reason: String
    let effectiveAt: String?
}

struct AdminProfileCapabilityLifecycleResultDTO: Decodable, Sendable {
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
