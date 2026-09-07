//
//  AdminAccountingControlDeferredRepository.swift
//  Nexo Admin
//
//  Created by José Ruiz on 3/8/26.
//
//  The 29R.S surface is installed before 29R.U runtime wiring. Until U, this
//  repository fails closed and never fabricates accounting-control data.
//

import Foundation

struct AdminAccountingControlDeferredRepository:
    AdminAccountingControlRepository
{
    func loadSnapshot() async throws -> AdminAccountingControlSnapshot {
        throw AdminAccountingControlRepositoryError.runtimeEndpointUnavailable
    }

    func submitDecision(
        _ command: AdminAccountingControlDecisionCommand
    ) async throws -> AdminAccountingControlDecisionReceipt {
        throw AdminAccountingControlRepositoryError.runtimeEndpointUnavailable
    }
}
