//
//  AdminProfileCapabilityAPI.swift
//  Nexo Admin
//
//  Created by José Ruiz on 8/9/26.
//

import Foundation

protocol AdminProfileCapabilityAPI: Sendable {
    func listBusinessProfiles() async throws -> AdminBusinessProfilesResponseDTO
    func listCapabilityBundles() async throws -> AdminCapabilityBundlesResponseDTO
    func listCapabilities() async throws -> AdminCapabilitiesResponseDTO
    func getReadiness() async throws -> AdminProfileCapabilityReadinessDTO
    func getBusinessProfileHistory(id: String) async throws -> AdminBusinessProfileHistoryResponseDTO
    func getCapabilityHistory(id: String) async throws -> AdminCapabilityHistoryResponseDTO
    func changeBusinessProfileLifecycle(
        id: String,
        idempotencyKey: String,
        request: AdminProfileCapabilityLifecycleRequestDTO
    ) async throws -> AdminProfileCapabilityLifecycleResultDTO
    func changeCapabilityLifecycle(
        id: String,
        idempotencyKey: String,
        request: AdminProfileCapabilityLifecycleRequestDTO
    ) async throws -> AdminProfileCapabilityLifecycleResultDTO
}

final class RemoteAdminProfileCapabilityAPI: AdminProfileCapabilityAPI, @unchecked Sendable {
    private let apiClient: APIClient

    init(apiClient: APIClient) {
        self.apiClient = apiClient
    }

    func listBusinessProfiles() async throws -> AdminBusinessProfilesResponseDTO {
        try await apiClient.send(endpoint("/api/v1/admin/business-profiles", method: .get))
    }

    func listCapabilityBundles() async throws -> AdminCapabilityBundlesResponseDTO {
        try await apiClient.send(endpoint("/api/v1/admin/capability-bundles", method: .get))
    }

    func listCapabilities() async throws -> AdminCapabilitiesResponseDTO {
        try await apiClient.send(endpoint("/api/v1/admin/capabilities", method: .get))
    }

    func getReadiness() async throws -> AdminProfileCapabilityReadinessDTO {
        try await apiClient.send(endpoint("/api/v1/admin/profile-capability/readiness", method: .get))
    }

    func getBusinessProfileHistory(id: String) async throws -> AdminBusinessProfileHistoryResponseDTO {
        try await apiClient.send(
            endpoint("/api/v1/admin/business-profiles/\(encodedPathComponent(id))/history", method: .get)
        )
    }

    func getCapabilityHistory(id: String) async throws -> AdminCapabilityHistoryResponseDTO {
        try await apiClient.send(
            endpoint("/api/v1/admin/capabilities/\(encodedPathComponent(id))/history", method: .get)
        )
    }

    func changeBusinessProfileLifecycle(
        id: String,
        idempotencyKey: String,
        request: AdminProfileCapabilityLifecycleRequestDTO
    ) async throws -> AdminProfileCapabilityLifecycleResultDTO {
        try await apiClient.send(
            endpoint("/api/v1/admin/business-profiles/\(encodedPathComponent(id))/lifecycle", method: .post)
                .withIdempotencyKey(idempotencyKey),
            body: request
        )
    }

    func changeCapabilityLifecycle(
        id: String,
        idempotencyKey: String,
        request: AdminProfileCapabilityLifecycleRequestDTO
    ) async throws -> AdminProfileCapabilityLifecycleResultDTO {
        try await apiClient.send(
            endpoint("/api/v1/admin/capabilities/\(encodedPathComponent(id))/lifecycle", method: .post)
                .withIdempotencyKey(idempotencyKey),
            body: request
        )
    }

    private func endpoint(_ path: String, method: HTTPMethod) -> APIEndpoint {
        APIEndpoint(
            path: path,
            method: method,
            requiresAuth: true,
            requiresOrganization: true
        )
    }

    private func encodedPathComponent(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }
}
