//
//  AdminProfileCapabilityMapper.swift
//  Nexo Admin
//
//  Created by José Ruiz on 8/9/26.
//

import Foundation

enum AdminProfileCapabilityMapper {
    static func map(_ dto: AdminGovernanceBusinessProfileDTO) -> AdminGovernanceBusinessProfile {
        AdminGovernanceBusinessProfile(
            id: dto.id,
            profileCode: dto.profileCode,
            displayName: dto.displayName,
            status: dto.status,
            version: dto.version,
            configurationOnly: dto.configurationOnly,
            effectiveFrom: dto.effectiveFrom,
            effectiveTo: dto.effectiveTo,
            createdAt: dto.createdAt,
            definitionStatus: dto.definitionStatus,
            capabilityBundle: AdminGovernanceCapabilityBundleReference(
                id: dto.capabilityBundle.id,
                bundleCode: dto.capabilityBundle.bundleCode,
                displayName: dto.capabilityBundle.displayName,
                status: dto.capabilityBundle.status
            ),
            issueCount: dto.issueCount,
            validOperationalContext: dto.validOperationalContext
        )
    }

    static func map(_ dto: AdminGovernanceCapabilityBundleDTO) -> AdminGovernanceCapabilityBundle {
        AdminGovernanceCapabilityBundle(
            id: dto.id,
            bundleCode: dto.bundleCode,
            displayName: dto.displayName,
            status: dto.status,
            version: dto.version,
            effectiveFrom: dto.effectiveFrom,
            effectiveTo: dto.effectiveTo,
            memberCount: dto.memberCount,
            requiredMemberCount: dto.requiredMemberCount
        )
    }

    static func map(_ dto: AdminGovernanceCapabilityDTO) -> AdminGovernanceCapability {
        AdminGovernanceCapability(
            id: dto.id,
            capabilityCode: dto.capabilityCode,
            ownerDomain: dto.ownerDomain,
            status: dto.status,
            version: dto.version,
            implementationRef: dto.implementationRef,
            migrationRef: dto.migrationRef,
            permissionRef: dto.permissionRef,
            countryGateRef: dto.countryGateRef,
            professionalGateRef: dto.professionalGateRef,
            accountingGateRef: dto.accountingGateRef,
            uiVisible: dto.uiVisible,
            effectiveFrom: dto.effectiveFrom,
            effectiveTo: dto.effectiveTo,
            issueCount: dto.issueCount,
            ready: dto.ready,
            dependencyCount: dto.dependencyCount,
            gateCount: dto.gateCount,
            readyGateCount: dto.readyGateCount
        )
    }

    static func map(_ dto: AdminProfileCapabilityReadinessAggregateDTO) -> AdminProfileCapabilityReadinessAggregate {
        AdminProfileCapabilityReadinessAggregate(total: dto.total, ready: dto.ready, blocked: dto.blocked)
    }

    static func map(_ dto: AdminProfileCapabilityReadinessDTO) -> AdminProfileCapabilityReadiness {
        AdminProfileCapabilityReadiness(
            organizationId: dto.organizationId,
            ready: dto.ready,
            overallStatus: dto.overallStatus,
            generatedAt: dto.generatedAt,
            businessProfiles: map(dto.businessProfiles),
            capabilities: map(dto.capabilities)
        )
    }

    static func map(_ dto: AdminProfileCapabilityHistoryEntryDTO) -> AdminProfileCapabilityHistoryEntry {
        AdminProfileCapabilityHistoryEntry(
            id: dto.id,
            priorStatus: dto.priorStatus,
            resultingStatus: dto.resultingStatus,
            effectiveAt: dto.effectiveAt,
            changedAt: dto.changedAt,
            changedBy: dto.changedBy,
            reason: dto.reason
        )
    }

    static func map(_ dto: AdminProfileCapabilityLifecycleResultDTO) -> AdminProfileCapabilityLifecycleResult {
        AdminProfileCapabilityLifecycleResult(
            organizationId: dto.organizationId,
            resourceType: dto.resourceType,
            resourceId: dto.resourceId,
            resourceCode: dto.resourceCode,
            resourceStatus: dto.resourceStatus,
            planId: dto.planId,
            planStatus: dto.planStatus,
            result: dto.result,
            reason: dto.reason,
            effectiveAt: dto.effectiveAt,
            requestedAt: dto.requestedAt,
            appliedAt: dto.appliedAt,
            idempotencyReplayed: dto.idempotencyReplayed
        )
    }
}
