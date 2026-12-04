import Foundation

@MainActor final class AdminWarehouseHandlingModel: WarehouseConfirmationModel<WarehouseHandlingReceipt> {
    var review: WarehouseHandlingReview? {
        guard let reviewed, case .handling(let value)=reviewed.entry.command else { return nil }
        return value
    }
    init(journal: WarehouseCommandJournal = .shared) { super.init(action:.handling,journal:journal) }

    func propose(_ draft: WarehouseHandlingDraft, client: AdminWarehouseHandlingClient, origin: APICommandContext) async {
        await prepare(branch:draft.branchId,client:client.apiClient,origin:origin,failureMessage:"No se pudo revisar el permiso.") {
            .handling(try await client.preview(draft,origin:origin))
        }
    }
    func confirm(client: AdminWarehouseHandlingClient, origin: APICommandContext) async {
        await submit(client:client.apiClient,origin:origin) { command,key in
            guard case .handling(let review)=command else { throw APICommandError.invalidRequest }
            return try await client.confirm(review,key:key,origin:origin)
        }
    }
}
