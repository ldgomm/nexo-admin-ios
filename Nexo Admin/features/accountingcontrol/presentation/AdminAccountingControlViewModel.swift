//
//  AdminAccountingControlViewModel.swift
//  Nexo Admin
//
//  Created by José Ruiz on 3/8/26.
//

import Foundation
import Observation

@MainActor
@Observable
class AdminAccountingControlViewModel {
    private(set) var snapshot: AdminAccountingControlSnapshot?
    private(set) var isLoading = false
    private(set) var activeDecision: AdminAccountingControlDecisionKind?
    private(set) var lastReceipt: AdminAccountingControlDecisionReceipt?
    private(set) var errorMessage: String?
    private(set) var successMessage: String?

    private let expectedOrganizationId: String?
    private let repository: any AdminAccountingControlRepository
    private let accessPolicy: AdminAccountingControlAccessPolicy
    private let validator: AdminAccountingControlSnapshotValidator
    private var hasLoaded = false

    init(
        expectedOrganizationId: String?,
        effectivePermissions: Set<String>,
        repository: any AdminAccountingControlRepository,
        validator: AdminAccountingControlSnapshotValidator = .init()
    ) {
        self.expectedOrganizationId = expectedOrganizationId
        self.repository = repository
        self.accessPolicy = AdminAccountingControlAccessPolicy(
            effectivePermissions: effectivePermissions
        )
        self.validator = validator
    }

    var canViewSurface: Bool {
        accessPolicy.canViewSurface
    }

    func canView(_ section: AdminAccountingControlSection) -> Bool {
        accessPolicy.canView(section)
    }

    func loadIfNeeded() async {
        guard !hasLoaded else { return }
        await load()
    }

    func load() async {
        guard accessPolicy.canViewSurface else {
            snapshot = nil
            errorMessage = "No tienes permiso para consultar el control contable."
            hasLoaded = true
            return
        }

        isLoading = true
        errorMessage = nil
        successMessage = nil
        defer {
            isLoading = false
            hasLoaded = true
        }

        do {
            let loaded = try await repository.loadSnapshot()
            try validator.validate(
                loaded,
                expectedOrganizationId: expectedOrganizationId
            )
            snapshot = loaded
        } catch AdminAccountingControlRepositoryError.runtimeEndpointUnavailable {
            snapshot = nil
            errorMessage = "La superficie 29R.S está instalada. Los datos reales se conectan en 29R.U."
        } catch {
            snapshot = nil
            errorMessage = "El backend no entregó un control contable seguro para esta organización."
        }
    }

    func allowsDecision(_ kind: AdminAccountingControlDecisionKind) -> Bool {
        guard let snapshot else { return false }
        return accessPolicy.allowsDecision(
            kind,
            capabilities: snapshot.capabilities
        )
    }

    func submitDecision(
        kind: AdminAccountingControlDecisionKind,
        targetId: String,
        reason: String,
        evidenceIds: [String]
    ) async {
        guard let snapshot,
              accessPolicy.allowsDecision(
                  kind,
                  capabilities: snapshot.capabilities
              ),
              isPresent(targetId),
              isPresent(reason),
              !evidenceIds.isEmpty else {
            errorMessage = "La decisión requiere permiso, capacidad, motivo y evidencia."
            return
        }

        activeDecision = kind
        errorMessage = nil
        successMessage = nil
        defer { activeDecision = nil }

        do {
            let receipt = try await repository.submitDecision(
                AdminAccountingControlDecisionCommand(
                    commandId: UUID().uuidString.lowercased(),
                    kind: kind,
                    targetId: targetId,
                    reason: reason,
                    expectedSourceRevision: snapshot.sourceRevision,
                    evidenceIds: evidenceIds
                )
            )
            lastReceipt = receipt
            successMessage = "Decisión registrada con evidencia \(receipt.evidenceId)."
        } catch AdminAccountingControlRepositoryError.runtimeEndpointUnavailable {
            errorMessage = "La decisión permanece bloqueada hasta 29R.U."
        } catch {
            errorMessage = "El backend rechazó la decisión; no se aplicó ningún cambio."
        }
    }

    func clearMessages() {
        errorMessage = nil
        successMessage = nil
    }

    private func isPresent(_ value: String) -> Bool {
        !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
