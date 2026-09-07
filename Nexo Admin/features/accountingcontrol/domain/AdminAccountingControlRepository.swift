//
//  AdminAccountingControlRepository.swift
//  Nexo Admin
//
//  Created by José Ruiz on 3/8/26.
//

import Foundation

protocol AdminAccountingControlRepository: Sendable {
    func loadSnapshot() async throws -> AdminAccountingControlSnapshot

    func submitDecision(
        _ command: AdminAccountingControlDecisionCommand
    ) async throws -> AdminAccountingControlDecisionReceipt
}

enum AdminAccountingControlRepositoryError: Error, Equatable, Sendable {
    case runtimeEndpointUnavailable
    case invalidResponse
    case commandRejected
}
