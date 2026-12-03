//
//  AdminInventoryRepository.swift
//  Nexo Admin
//
//  Created by José Ruiz on 29/7/26.
//

import Foundation

protocol AdminInventoryRepository: Sendable {
    var warehouseRegistration: AdminWarehouseRegistrationClient? { get }
    func listTrackedUnits(scope: AdminInventoryUnitScope, branchId: String, warehouseId: String) async throws -> [AdminInventoryTrackedUnit]
    func listLots(balanceId: String, branchId: String, warehouseId: String) async throws -> [AdminInventoryLot]
    func listWarehouses(branchId: String) async throws -> [AdminInventoryWarehouse]
    func listInventory(branchId: String?, activityId: String, query: String?) async throws -> [AdminInventoryItem]
    func listMovements(branchId: String, catalogItemId: String, warehouseId: String?) async throws -> [AdminInventoryMovement]
    func updatePolicy(catalogItemId: String, input: AdminInventoryPolicyInput) async throws
    func adjust(_ input: AdminInventoryAdjustmentInput) async throws -> AdminInventoryAdjustmentResult
    func pendingAdjustment(for balance: String) async throws -> AdminPendingInventoryAdjustment?
    func retry(_ record: AdminPendingInventoryAdjustment) async throws -> AdminInventoryAdjustmentResult
    func acknowledge(_ record: AdminPendingInventoryAdjustment) async throws
    func downloadConsolidatedKardex(
        branchId: String, activityId: String, from: String, to: String,
        warehouseId: String?, movementType: String?
    ) async throws -> AdminInventoryDownloadedFile
}
extension AdminInventoryRepository {
    var warehouseRegistration: AdminWarehouseRegistrationClient? { nil }
    func downloadConsolidatedKardex(
        branchId: String, activityId: String, from: String, to: String,
        warehouseId: String?, movementType: String?
    ) async throws -> AdminInventoryDownloadedFile {
        throw AppError.transport("La exportación consolidada de Kardex no está disponible.")
    }
}
struct AdminInventoryDownloadedFile: Identifiable, Equatable, Sendable {
    let id: String
    let localURL: URL
    let fileName: String
    let contentType: String
    let sizeBytes: Int
    init(localURL: URL, fileName: String, contentType: String, sizeBytes: Int) {
        id = localURL.absoluteString
        self.localURL = localURL
        self.fileName = fileName
        self.contentType = contentType
        self.sizeBytes = sizeBytes
    }
}
