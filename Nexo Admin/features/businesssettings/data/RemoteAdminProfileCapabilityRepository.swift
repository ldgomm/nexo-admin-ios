//
//  RemoteAdminProfileCapabilityRepository.swift
//  Nexo Admin
//
//  Created by José Ruiz on 8/9/26.
//

import Foundation

final class RemoteAdminProfileCapabilityRepository: AdminProfileCapabilityRepository, @unchecked Sendable {
    private let api: any AdminProfileCapabilityAPI

    init(api: any AdminProfileCapabilityAPI) {
        self.api = api
    }

    func listBusinessProfiles() async throws -> (organizationId: String, items: [AdminGovernanceBusinessProfile]) {
        let response = try await api.listBusinessProfiles()
        return (response.organizationId, response.businessProfiles.map(AdminProfileCapabilityMapper.map(_:)))
    }

    func listCapabilityBundles() async throws -> (organizationId: String, items: [AdminGovernanceCapabilityBundle]) {
        let response = try await api.listCapabilityBundles()
        return (response.organizationId, response.capabilityBundles.map(AdminProfileCapabilityMapper.map(_:)))
    }

    func listCapabilities() async throws -> (organizationId: String, items: [AdminGovernanceCapability]) {
        let response = try await api.listCapabilities()
        return (response.organizationId, response.capabilities.map(AdminProfileCapabilityMapper.map(_:)))
    }

    func getReadiness() async throws -> AdminProfileCapabilityReadiness {
        let response = try await api.getReadiness()
        return AdminProfileCapabilityMapper.map(response)
    }

    func getBusinessProfileHistory(id: String) async throws -> (organizationId: String, items: [AdminProfileCapabilityHistoryEntry]) {
        let response = try await api.getBusinessProfileHistory(id: id)
        return (response.organizationId, response.history.map(AdminProfileCapabilityMapper.map(_:)))
    }

    func getCapabilityHistory(id: String) async throws -> (organizationId: String, items: [AdminProfileCapabilityHistoryEntry]) {
        let response = try await api.getCapabilityHistory(id: id)
        return (response.organizationId, response.history.map(AdminProfileCapabilityMapper.map(_:)))
    }

    func changeBusinessProfileLifecycle(
        id: String,
        requestedStatus: String,
        reason: String,
        effectiveAt: String?,
        idempotencyKey: String
    ) async throws -> AdminProfileCapabilityLifecycleResult {
        let request = AdminProfileCapabilityLifecycleRequestDTO(
            requestedStatus: requestedStatus,
            reason: reason,
            effectiveAt: effectiveAt
        )
        let response = try await api.changeBusinessProfileLifecycle(
            id: id,
            idempotencyKey: idempotencyKey,
            request: request
        )
        return AdminProfileCapabilityMapper.map(response)
    }

    func changeCapabilityLifecycle(
        id: String,
        requestedStatus: String,
        reason: String,
        effectiveAt: String?,
        idempotencyKey: String
    ) async throws -> AdminProfileCapabilityLifecycleResult {
        let request = AdminProfileCapabilityLifecycleRequestDTO(
            requestedStatus: requestedStatus,
            reason: reason,
            effectiveAt: effectiveAt
        )
        let response = try await api.changeCapabilityLifecycle(
            id: id,
            idempotencyKey: idempotencyKey,
            request: request
        )
        return AdminProfileCapabilityMapper.map(response)
    }
}
