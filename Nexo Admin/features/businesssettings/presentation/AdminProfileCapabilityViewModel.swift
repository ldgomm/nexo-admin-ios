//
//  AdminProfileCapabilityViewModel.swift
//  Nexo Admin
//
//  Created by José Ruiz on 8/9/26.
//

import Combine
import Foundation

@MainActor
final class AdminProfileCapabilityViewModel: ObservableObject {
    @Published private(set) var loadState: AdminProfileCapabilityLoadState = .idle
    @Published private(set) var isLoading = false
    @Published private(set) var isMutating = false
    @Published private(set) var businessProfiles: [AdminGovernanceBusinessProfile] = []
    @Published private(set) var capabilityBundles: [AdminGovernanceCapabilityBundle] = []
    @Published private(set) var capabilities: [AdminGovernanceCapability] = []
    @Published private(set) var readiness: AdminProfileCapabilityReadiness?
    @Published private(set) var businessProfileHistory: [String: [AdminProfileCapabilityHistoryEntry]] = [:]
    @Published private(set) var capabilityHistory: [String: [AdminProfileCapabilityHistoryEntry]] = [:]
    @Published private(set) var historyErrors: [String: String] = [:]
    @Published private(set) var pendingMutation: AdminProfileCapabilityPendingMutation?
    @Published private(set) var lastReadBack: AdminProfileCapabilityReadBack?
    @Published var errorMessage: String?
    @Published var successMessage: String?

    let authorization: AdminProfileCapabilityAuthorization

    private let repository: any AdminProfileCapabilityRepository
    private var acceptedOrganizationId: String?

    init(
        repository: any AdminProfileCapabilityRepository,
        permissions: Set<String>
    ) {
        self.repository = repository
        self.authorization = AdminProfileCapabilityAuthorization(permissions: permissions)
    }

    var validOperationalProfileCount: Int {
        businessProfiles.filter(\.validOperationalContext).count
    }

    func loadIfNeeded() async {
        guard loadState == .idle else { return }
        await load()
    }

    func refresh() async {
        await load()
    }

    func load() async {
        guard !isLoading else { return }
        guard authorization.canReadAnything else {
            clearLoadedData()
            loadState = .forbidden("Tu sesión no tiene permisos para leer perfiles ni capacidades.")
            return
        }

        isLoading = true
        loadState = .loading
        errorMessage = nil
        acceptedOrganizationId = nil
        defer { isLoading = false }

        do {
            if authorization.canViewBusinessProfiles {
                let response = try await repository.listBusinessProfiles()
                try acceptOrganization(response.organizationId)
                businessProfiles = response.items
            } else {
                businessProfiles = []
                businessProfileHistory = [:]
            }

            if authorization.canViewCapabilities {
                let bundleResponse = try await repository.listCapabilityBundles()
                try acceptOrganization(bundleResponse.organizationId)
                capabilityBundles = bundleResponse.items

                let capabilityResponse = try await repository.listCapabilities()
                try acceptOrganization(capabilityResponse.organizationId)
                capabilities = capabilityResponse.items
            } else {
                capabilityBundles = []
                capabilities = []
                capabilityHistory = [:]
            }

            if authorization.canViewReadiness {
                let response = try await repository.getReadiness()
                try acceptOrganization(response.organizationId)
                readiness = response
            } else {
                readiness = nil
            }

            loadState = .loaded
        } catch {
            let message = userFacingMessage(error)
            errorMessage = message
            loadState = isPermissionError(error)
                ? .forbidden(message)
                : .failed(message)
        }
    }

    func loadBusinessProfileHistory(for profile: AdminGovernanceBusinessProfile) async {
        guard authorization.canViewBusinessProfiles else {
            historyErrors[profile.id] = AdminProfileCapabilityContractError.permissionDenied.localizedDescription
            return
        }
        historyErrors[profile.id] = nil
        do {
            let response = try await repository.getBusinessProfileHistory(id: profile.id)
            try acceptOrganization(response.organizationId)
            businessProfileHistory[profile.id] = response.items
        } catch {
            historyErrors[profile.id] = userFacingMessage(error)
        }
    }

    func loadCapabilityHistory(for capability: AdminGovernanceCapability) async {
        guard authorization.canViewCapabilities else {
            historyErrors[capability.id] = AdminProfileCapabilityContractError.permissionDenied.localizedDescription
            return
        }
        historyErrors[capability.id] = nil
        do {
            let response = try await repository.getCapabilityHistory(id: capability.id)
            try acceptOrganization(response.organizationId)
            capabilityHistory[capability.id] = response.items
        } catch {
            historyErrors[capability.id] = userFacingMessage(error)
        }
    }

    @discardableResult
    func changeBusinessProfileLifecycle(
        _ profile: AdminGovernanceBusinessProfile,
        requestedStatus: String,
        reason: String,
        effectiveAt: Date?
    ) async -> Bool {
        guard authorization.canViewBusinessProfiles, authorization.canManageBusinessProfiles else {
            return reject(AdminProfileCapabilityContractError.permissionDenied)
        }

        let status = requestedStatus.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard ["ACTIVE", "INACTIVE", "SUPERSEDED"].contains(status) else {
            return reject(AdminProfileCapabilityContractError.invalidStatus)
        }
        guard let normalizedReason = normalizedReason(reason) else { return false }
        if status != "ACTIVE", profile.validOperationalContext, validOperationalProfileCount <= 1 {
            return reject(AdminProfileCapabilityContractError.lastOperationalContext)
        }

        pendingMutation = makePendingMutation(
            resource: AdminGovernanceResourceReference(
                kind: .businessProfile,
                id: profile.id,
                code: profile.profileCode,
                displayName: profile.displayName
            ),
            requestedStatus: status,
            reason: normalizedReason,
            effectiveAt: effectiveAt
        )
        return await performPendingMutation()
    }

    @discardableResult
    func changeCapabilityLifecycle(
        _ capability: AdminGovernanceCapability,
        requestedStatus: String,
        reason: String,
        effectiveAt: Date?
    ) async -> Bool {
        guard authorization.canViewCapabilities, authorization.canManageCapabilities else {
            return reject(AdminProfileCapabilityContractError.permissionDenied)
        }

        let status = requestedStatus.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard ["READY", "ACTIVE", "INACTIVE"].contains(status) else {
            return reject(AdminProfileCapabilityContractError.invalidStatus)
        }
        guard let normalizedReason = normalizedReason(reason) else { return false }

        pendingMutation = makePendingMutation(
            resource: AdminGovernanceResourceReference(
                kind: .capability,
                id: capability.id,
                code: capability.capabilityCode,
                displayName: capability.capabilityCode
            ),
            requestedStatus: status,
            reason: normalizedReason,
            effectiveAt: effectiveAt
        )
        return await performPendingMutation()
    }

    @discardableResult
    func retryPendingMutation() async -> Bool {
        guard pendingMutation != nil else { return false }
        return await performPendingMutation()
    }

    func discardPendingMutation() {
        guard !isMutating else { return }
        pendingMutation = nil
        errorMessage = nil
    }

    private func performPendingMutation() async -> Bool {
        guard !isMutating, let pending = pendingMutation else { return false }
        isMutating = true
        errorMessage = nil
        successMessage = nil
        lastReadBack = nil
        defer { isMutating = false }

        do {
            let lifecycle: AdminProfileCapabilityLifecycleResult
            switch pending.resource.kind {
            case .businessProfile:
                lifecycle = try await repository.changeBusinessProfileLifecycle(
                    id: pending.resource.id,
                    requestedStatus: pending.requestedStatus,
                    reason: pending.reason,
                    effectiveAt: pending.effectiveAt,
                    idempotencyKey: pending.idempotencyKey
                )
            case .capability:
                lifecycle = try await repository.changeCapabilityLifecycle(
                    id: pending.resource.id,
                    requestedStatus: pending.requestedStatus,
                    reason: pending.reason,
                    effectiveAt: pending.effectiveAt,
                    idempotencyKey: pending.idempotencyKey
                )
            }

            try validateLifecycle(lifecycle, against: pending)
            let readBack = try await readBack(lifecycle: lifecycle, pending: pending)
            lastReadBack = readBack
            pendingMutation = nil
            loadState = .loaded
            await refreshReadinessWithoutMaskingReadBack()
            if isTerminalRejection(lifecycle) {
                errorMessage = "El backend no aplicó el cambio: \(lifecycle.reason.readableSnakeCase). Estado del plan: \(lifecycle.planStatus.readableSnakeCase)."
                return false
            }
            successMessage = successText(lifecycle)
            return true
        } catch {
            errorMessage = userFacingMessage(error)
            return false
        }
    }

    private func readBack(
        lifecycle: AdminProfileCapabilityLifecycleResult,
        pending: AdminProfileCapabilityPendingMutation
    ) async throws -> AdminProfileCapabilityReadBack {
        switch pending.resource.kind {
        case .businessProfile:
            let list = try await repository.listBusinessProfiles()
            try acceptOrganization(list.organizationId)
            guard let refreshed = list.items.first(where: { $0.id == pending.resource.id }),
                  refreshed.profileCode == pending.resource.code,
                  refreshed.status.caseInsensitiveCompare(lifecycle.resourceStatus) == .orderedSame else {
                throw AdminProfileCapabilityContractError.invalidResourceReadBack
            }
            let history = try await repository.getBusinessProfileHistory(id: pending.resource.id)
            try acceptOrganization(history.organizationId)
            businessProfiles = list.items
            businessProfileHistory[pending.resource.id] = history.items
            return AdminProfileCapabilityReadBack(
                lifecycle: lifecycle,
                refreshedStatus: refreshed.status,
                historyCount: history.items.count
            )

        case .capability:
            let list = try await repository.listCapabilities()
            try acceptOrganization(list.organizationId)
            guard let refreshed = list.items.first(where: { $0.id == pending.resource.id }),
                  refreshed.capabilityCode == pending.resource.code,
                  refreshed.status.caseInsensitiveCompare(lifecycle.resourceStatus) == .orderedSame else {
                throw AdminProfileCapabilityContractError.invalidResourceReadBack
            }
            let history = try await repository.getCapabilityHistory(id: pending.resource.id)
            try acceptOrganization(history.organizationId)
            capabilities = list.items
            capabilityHistory[pending.resource.id] = history.items
            return AdminProfileCapabilityReadBack(
                lifecycle: lifecycle,
                refreshedStatus: refreshed.status,
                historyCount: history.items.count
            )
        }
    }

    private func refreshReadinessWithoutMaskingReadBack() async {
        guard authorization.canViewReadiness else { return }
        do {
            let response = try await repository.getReadiness()
            try acceptOrganization(response.organizationId)
            readiness = response
        } catch {
            // The resource and its history were already read back. A summary refresh
            // must not turn a confirmed idempotent write into a retryable mutation.
        }
    }

    private func validateLifecycle(
        _ lifecycle: AdminProfileCapabilityLifecycleResult,
        against pending: AdminProfileCapabilityPendingMutation
    ) throws {
        try acceptOrganization(lifecycle.organizationId)
        guard lifecycle.resourceId == pending.resource.id,
              lifecycle.resourceCode == pending.resource.code,
              !lifecycle.planId.isEmpty,
              !lifecycle.planStatus.isEmpty else {
            throw AdminProfileCapabilityContractError.invalidResourceReadBack
        }

        let expectedType = pending.resource.kind == .businessProfile ? "businessProfile" : "capability"
        guard lifecycle.resourceType.caseInsensitiveCompare(expectedType) == .orderedSame else {
            throw AdminProfileCapabilityContractError.invalidResourceReadBack
        }
        let terminalRejection = isTerminalRejection(lifecycle)
        guard terminalRejection || lifecycle.reason == pending.reason else {
            throw AdminProfileCapabilityContractError.invalidResourceReadBack
        }
        let recognizedPlanStatuses = ["applied", "pending", "blocked", "cancelled"]
        guard recognizedPlanStatuses.contains(lifecycle.planStatus.lowercased()) else {
            throw AdminProfileCapabilityContractError.invalidResourceReadBack
        }
    }

    private func makePendingMutation(
        resource: AdminGovernanceResourceReference,
        requestedStatus: String,
        reason: String,
        effectiveAt: Date?
    ) -> AdminProfileCapabilityPendingMutation {
        let id = UUID()
        return AdminProfileCapabilityPendingMutation(
            id: id,
            resource: resource,
            requestedStatus: requestedStatus,
            reason: reason,
            effectiveAt: effectiveAt.map { Self.iso8601.string(from: $0) },
            idempotencyKey: "admin-governance-\(id.uuidString.lowercased())"
        )
    }

    private func normalizedReason(_ reason: String) -> String? {
        let normalized = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...500).contains(normalized.count) else {
            _ = reject(AdminProfileCapabilityContractError.invalidReason)
            return nil
        }
        return normalized
    }

    private func acceptOrganization(_ organizationId: String) throws {
        let normalized = organizationId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else {
            throw AdminProfileCapabilityContractError.inconsistentOrganization
        }
        if let acceptedOrganizationId, acceptedOrganizationId != normalized {
            throw AdminProfileCapabilityContractError.inconsistentOrganization
        }
        acceptedOrganizationId = normalized
    }

    @discardableResult
    private func reject(_ error: AdminProfileCapabilityContractError) -> Bool {
        errorMessage = error.localizedDescription
        successMessage = nil
        return false
    }

    private func clearLoadedData() {
        businessProfiles = []
        capabilityBundles = []
        capabilities = []
        readiness = nil
        businessProfileHistory = [:]
        capabilityHistory = [:]
        historyErrors = [:]
    }

    private func successText(_ lifecycle: AdminProfileCapabilityLifecycleResult) -> String {
        let replay = lifecycle.idempotencyReplayed ? " · reintento idempotente confirmado" : ""
        return "Cambio confirmado y leído nuevamente: \(lifecycle.resourceCode) · \(lifecycle.resourceStatus.readableSnakeCase)\(replay)."
    }

    private func isTerminalRejection(_ lifecycle: AdminProfileCapabilityLifecycleResult) -> Bool {
        let terminal = ["blocked", "cancelled"]
        return terminal.contains(lifecycle.planStatus.lowercased())
            || terminal.contains(lifecycle.result.lowercased())
    }

    private func userFacingMessage(_ error: Error) -> String {
        if let appError = error as? AppError {
            return appError.localizedDescription
        }
        return error.localizedDescription
    }

    private func isPermissionError(_ error: Error) -> Bool {
        let message = userFacingMessage(error).lowercased()
        return message.contains("forbidden")
            || message.contains("access_denied")
            || message.contains("permission_denied")
            || message.contains("sin permiso")
            || message.contains("no tiene permiso")
            || message.contains("no tienes permiso")
    }

    private static let iso8601: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter
    }()
}
