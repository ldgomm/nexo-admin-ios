import Combine
import Foundation

@MainActor final class CatalogProductReversalModel: ObservableObject {
    typealias Reason = CatalogProductReversal.Reason
    @Published private(set) var reason: Reason?
    @Published private(set) var result: CatalogProductReversal?
    @Published private(set) var busy = false
    @Published private(set) var uncertain = false
    @Published private(set) var message: String?
    private var generation = UUID()

    func clear() {
        generation = UUID()
        busy = false
        uncertain = false
        result = nil
        reason = nil
        message = nil
    }
    func select(_ value: Reason?) {
        guard !busy, !uncertain, result?.state != .reversed else { return }
        reason = value
        result = nil
        message = nil
    }

    func perform(_ action: CatalogImportRequest, original: CatalogImportResult,
                 input: CatalogProductRegistrationModel.Input, repository: any AdminProductImportRepository) async {
        guard !busy, result?.state != .reversed, original.canReverse == true, original.reversal == nil, let reason else { return }
        let attempt = generation
        busy = true
        message = nil
        defer { if attempt == generation { busy = false } }
        func current() -> Bool {
            attempt == generation && !Task.isCancelled && (try? repository.context(organizationId:input.organization)) == input.session
        }
        do {
            guard current() else { throw AdminCatalogControlError.contextChanged }
            try original.validate(organization: input.organization, membership: input.membership, review: input.review,
                                  branch: nil, profile: nil, request: .receipt)
            var body = ["sourceSHA256":original.sourceSHA256, "batchId":original.batchId, "reason":reason.rawValue]
            var key: String?
            switch action {
            case .reversalPreview:
                guard !uncertain else { return }
                result = nil
            case .reverse:
                guard let result, result.state == .eligible, let token = result.reviewToken, let time = result.reviewedAt else { return }
                try result.validate(original: original, membership: input.membership, request: .reversalPreview, expectedReason: reason)
                key = result.commandId
                body["reviewedAt"] = time
                body["reviewToken"] = token
                body["confirmation"] = "ARCHIVE_UNCHANGED_DRAFTS"
                uncertain = true
            case .receipt:
                guard uncertain else { return }
                body = ["sourceSHA256":original.sourceSHA256]
            default: return
            }
            let data = try await repository.importRequest(organization: input.organization, action: action, body: body, key: key)
            guard current() else { throw AdminCatalogControlError.contextChanged }
            let value: CatalogProductReversal
            if action == .receipt {
                let receipt = try JSONDecoder().decode(CatalogImportResult.self,from:data)
                try receipt.validate(organization: input.organization, membership: input.membership, review: input.review,
                                     branch: original.branchId, profile: original.taxProfileId, request: .receipt)
                guard let reversal = receipt.reversal else {
                    message = "Todavía no hay un recibo de reversión. Consulta otra vez o reintenta la misma confirmación."
                    return
                }
                value = reversal
            } else {
                value = try JSONDecoder().decode(CatalogProductReversal.self,from:data)
            }
            try value.validate(original:original, membership:input.membership, request:action, expectedReason:reason)
            if let key, key != value.commandId { throw AdminCatalogControlError.invalidResponse }
            result = value
            uncertain = false
        } catch {
            guard attempt == generation else { return }
            if !current() {
                clear()
                message = AdminCatalogControlError.contextChanged.localizedDescription
                return
            }
            if case AdminCatalogControlError.rejected(let code) = error {
                if [401,403].contains(code) {
                    clear()
                    message = "Ya no puedes archivar este lote con la sesión actual. Vuelve a consultar el recibo."
                    return
                }
                if action != .receipt && [400,409,413,415].contains(code) {
                    result = nil
                    uncertain = false
                    message = "La revisión dejó de ser válida. Revisa de nuevo el lote completo."
                    return
                }
            }
            message = uncertain
                ? "No se pudo comprobar el resultado. Consulta el recibo antes de volver a confirmar."
                : "No se pudo verificar la reversión. Inténtalo de nuevo."
        }
    }
}
