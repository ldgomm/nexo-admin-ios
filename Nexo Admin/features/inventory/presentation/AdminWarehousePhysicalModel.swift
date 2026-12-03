import Foundation

@MainActor final class AdminWarehousePhysicalModel: WarehouseConfirmationModel<WarehousePhysicalReceipt> {
    var review: WarehousePhysicalReview? {
        guard let reviewed, case .physicalLocation(let value) = reviewed.entry.command else { return nil }
        return value
    }
    init(journal: WarehouseCommandJournal = .shared) { super.init(action: .physicalLocation, journal: journal) }

    func restore(_ branch: String, client: AdminWarehousePhysicalClient, origin: APICommandContext) {
        load(branch: branch, client: client.apiClient, origin: origin)
    }

    func propose(_ choice: WarehouseDefaultSelection, address: WarehousePhysicalAddress, client: AdminWarehousePhysicalClient, origin: APICommandContext) async {
        await prepare(branch: choice.branchId, client: client.apiClient, origin: origin,
                      failureMessage: "No se pudo revisar la ubicación. Vuelve a consultar la bodega.") {
            .physicalLocation(try await client.preview(choice, address: address, origin: origin))
        }
    }

    func confirm(client: AdminWarehousePhysicalClient, origin: APICommandContext) async {
        await submit(client: client.apiClient, origin: origin) { command,key in
            guard case .physicalLocation(let review) = command else { throw APICommandError.invalidRequest }
            return try await client.confirm(review,key:key,origin:origin)
        }
    }
}
