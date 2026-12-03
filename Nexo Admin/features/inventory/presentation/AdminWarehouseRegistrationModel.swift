import Foundation

@MainActor final class AdminWarehouseRegistrationModel: WarehouseConfirmationModel<WarehouseRegistrationReceipt> {
    struct Intent {
        let preview: WarehouseRegistrationPreview
        let origin: APICommandContext
        let key: UUID
        var draft: WarehouseRegistrationDraft { preview.draft }
    }

    var intent: Intent? {
        guard receipt == nil, let state = reviewed, case .register(let preview) = state.entry.command else { return nil }
        return Intent(preview: preview, origin: state.origin, key: state.entry.key)
    }

    init(journal: WarehouseCommandJournal = .shared) { super.init(action: .register, journal: journal) }

    func restore(branchId: String, client: AdminWarehouseRegistrationClient, origin: APICommandContext) {
        load(branch: branchId, client: client.apiClient, origin: origin)
    }

    func review(_ draft: WarehouseRegistrationDraft, client: AdminWarehouseRegistrationClient, origin: APICommandContext) async {
        await prepare(branch: draft.branchId, client: client.apiClient, origin: origin,
                      failureMessage: "No se pudo revisar la bodega. Comprueba la sucursal, el código y tus permisos.") {
            let preview = try await client.preview(draft, origin: origin)
            guard preview.available else { throw AppError.validation("Esta sucursal ya tiene una bodega con ese código. Elige otro código.") }
            return .register(preview)
        }
    }

    func edit() { editReview() }

    func confirm(client: AdminWarehouseRegistrationClient, origin: APICommandContext) async {
        await submit(client: client.apiClient, origin: origin) { command, key in
            guard case .register(let preview) = command else { throw APICommandError.invalidRequest }
            return try await client.register(preview, draft: preview.draft, key: key, origin: origin)
        }
    }
}
