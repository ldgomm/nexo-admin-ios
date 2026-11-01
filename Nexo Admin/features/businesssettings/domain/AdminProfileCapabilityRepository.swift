//
//  AdminProfileCapabilityRepository.swift
//  Nexo Admin
//
//  Created by José Ruiz on 8/9/26.
//

import Foundation

protocol AdminProfileCapabilityRepository: Sendable {
    func listBusinessProfiles() async throws -> (organizationId: String, items: [AdminGovernanceBusinessProfile])
    func listCapabilityBundles() async throws -> (organizationId: String, items: [AdminGovernanceCapabilityBundle])
    func listCapabilities() async throws -> (organizationId: String, items: [AdminGovernanceCapability])
    func getReadiness() async throws -> AdminProfileCapabilityReadiness
    func getBusinessProfileHistory(id: String) async throws -> (organizationId: String, items: [AdminProfileCapabilityHistoryEntry])
    func getCapabilityHistory(id: String) async throws -> (organizationId: String, items: [AdminProfileCapabilityHistoryEntry])
    func changeBusinessProfileLifecycle(
        id: String,
        requestedStatus: String,
        reason: String,
        effectiveAt: String?,
        idempotencyKey: String
    ) async throws -> AdminProfileCapabilityLifecycleResult
    func changeCapabilityLifecycle(
        id: String,
        requestedStatus: String,
        reason: String,
        effectiveAt: String?,
        idempotencyKey: String
    ) async throws -> AdminProfileCapabilityLifecycleResult
}
