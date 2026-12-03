import Foundation

@MainActor final class AdminWarehouseDefaultModel: WarehouseConfirmationModel<WarehouseDefaultReceipt> {
    struct Review {
        let result: WarehouseDefaultReview
        let origin: APICommandContext
        let key: UUID
        var selection: WarehouseDefaultSelection { result.selection }
    }

    var review: Review? {
        guard let state = reviewed, case .branchDefault(let result) = state.entry.command else { return nil }
        return Review(result: result, origin: state.origin, key: state.entry.key)
    }

    init(journal: WarehouseCommandJournal = .shared) { super.init(action: .branchDefault, journal: journal) }

    func restore(branchId: String, client: AdminWarehouseDefaultClient, origin: APICommandContext) {
        load(branch: branchId, client: client.apiClient, origin: origin)
    }

    func select(_ choice: WarehouseDefaultSelection, client: AdminWarehouseDefaultClient, origin: APICommandContext) async {
        await prepare(branch: choice.branchId, client: client.apiClient, origin: origin,
                      failureMessage: "No se pudo consultar esa bodega. Actualiza la lista y vuelve a elegir.") {
            .branchDefault(try await client.preview(choice, origin: origin))
        }
    }

    func chooseAgain() { editReview() }

    func confirm(client: AdminWarehouseDefaultClient, origin: APICommandContext) async {
        await submit(client: client.apiClient, origin: origin) { command, key in
            guard case .branchDefault(let review) = command else { throw APICommandError.invalidRequest }
            return try await client.confirm(review, selection: review.selection, key: key, origin: origin)
        }
    }
}
