//
//  AdminAccountingControlAPIRepository.swift
//  Nexo Admin
//
//  Created by José Ruiz on 3/8/26.
//

import Foundation

final class AdminAccountingControlAPIRepository:
    AdminAccountingControlRepository,
    @unchecked Sendable
{
    private let apiClient: APIClient

    init(apiClient: APIClient) {
        self.apiClient = apiClient
    }

    func loadSnapshot() async throws -> AdminAccountingControlSnapshot {
        try await apiClient.send(
            APIEndpoint(
                path: "/api/v1/admin/accounting/control/snapshot",
                method: .get,
                requiresOrganization: true
            )
        )
    }

    func submitDecision(
        _ command: AdminAccountingControlDecisionCommand
    ) async throws -> AdminAccountingControlDecisionReceipt {
        let identity = APIRequestIdentity.new()
        return try await apiClient.send(
            APIEndpoint(
                path: "/api/v1/admin/accounting/control/decisions",
                method: .post,
                requiresOrganization: true,
                idempotencyKey: identity.idempotencyKey,
                correlationId: identity.correlationId
            ),
            body: command
        )
    }
}
