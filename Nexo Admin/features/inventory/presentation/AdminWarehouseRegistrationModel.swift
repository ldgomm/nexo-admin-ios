import Combine
import Foundation

@MainActor final class AdminWarehouseRegistrationModel: ObservableObject {
    struct Intent {
        let draft: WarehouseRegistrationDraft
        let preview: WarehouseRegistrationPreview
        let origin: APICommandContext
        let key = UUID()
    }
    @Published private(set) var intent: Intent?
    @Published private(set) var receipt: WarehouseRegistrationReceipt?
    @Published private(set) var busy = false
    @Published private(set) var uncertain = false
    @Published private(set) var message: String?

    func review(_ draft: WarehouseRegistrationDraft, client: AdminWarehouseRegistrationClient, origin: APICommandContext) async {
        guard !busy, intent == nil, receipt == nil else { return }
        message = nil; busy = true
        defer { busy = false }
        do {
            let result = try await client.preview(draft,origin:origin)
            guard result.available else {
                message = "Esta sucursal ya tiene una bodega con ese código. Elige otro código."; return
            }
            intent = Intent(draft:draft,preview:result,origin:origin)
        } catch {
            message = "No se pudo revisar la bodega. Comprueba la sucursal, el código y tus permisos."
        }
    }

    func edit() {
        guard !busy, !uncertain else { return }
        intent = nil; message = nil
    }

    func confirm(client: AdminWarehouseRegistrationClient, origin: APICommandContext) async {
        guard !busy, let intent, intent.origin == origin else { return }
        busy = true; message = nil
        defer { busy = false }
        do {
            receipt = try await client.register(intent.preview,draft:intent.draft,key:intent.key,origin:origin)
            self.intent = nil; uncertain = false
        } catch {
            if error is WarehouseRegistrationFailure || error is APICommandError ||
                error as? AppError == .forbidden || error as? AppError == .unauthorized || error as? AppError == .notFound {
                self.intent = nil; uncertain = false
                message = "La revisión o el acceso cambió. Revisa de nuevo los datos de la bodega."
            } else {
                uncertain = true
                message = "Falta el recibo. Reintenta con los mismos datos para recuperar el resultado."
            }
        }
    }
}
