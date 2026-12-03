import Combine
import Foundation

@MainActor final class AdminWarehouseDefaultModel: ObservableObject {
    struct Review {
        let selection: WarehouseDefaultSelection
        let result: WarehouseDefaultReview
        let origin: APICommandContext
        let key = UUID()
    }

    @Published private(set) var review: Review?
    @Published private(set) var receipt: WarehouseDefaultReceipt?
    @Published private(set) var busy = false
    @Published private(set) var uncertain = false
    @Published private(set) var message: String?

    func select(_ choice: WarehouseDefaultSelection, client: AdminWarehouseDefaultClient, origin: APICommandContext) async {
        guard !busy, review == nil, receipt == nil else { return }
        busy = true; message = nil
        defer { busy = false }
        do {
            let result = try await client.preview(choice,origin:origin)
            review = Review(selection:choice,result:result,origin:origin)
        } catch {
            message = "No se pudo consultar esa bodega. Actualiza la lista y vuelve a elegir."
        }
    }

    func chooseAgain() {
        guard !busy, !uncertain, receipt == nil else { return }
        review = nil; message = nil
    }

    func confirm(client: AdminWarehouseDefaultClient, origin: APICommandContext) async {
        guard !busy, receipt == nil, let review, review.origin == origin, review.result.reviewToken != nil else { return }
        busy = true; message = nil
        defer { busy = false }
        do {
            receipt = try await client.confirm(review.result,selection:review.selection,key:review.key,origin:origin)
            uncertain = false
        } catch {
            if error is WarehouseCommandFailure || error is APICommandError ||
                error as? AppError == .forbidden || error as? AppError == .unauthorized || error as? AppError == .notFound {
                self.review = nil; uncertain = false
                message = "La bodega o el permiso cambió. Vuelve a revisar la selección."
            } else {
                uncertain = true
                message = "Falta el recibo. Reintenta para recuperar el resultado de esta confirmación."
            }
        }
    }
}
