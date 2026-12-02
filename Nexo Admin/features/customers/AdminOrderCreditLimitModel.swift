import Combine
import Foundation

@MainActor
final class AdminOrderCreditLimitModel: ObservableObject {
    struct Pending {
        let review: CustomerOrderLimitReview
        let amount: String?
        let reason: CustomerStatusReason
        let key: UUID
    }
    @Published private(set) var review: CustomerOrderLimitReview?
    @Published private(set) var pending: Pending?
    @Published private(set) var receipt: CustomerOrderLimitReceipt?
    @Published private(set) var message: String?
    @Published private(set) var busy = false
    @Published private(set) var uncertain = false
    private var origin: APICommandContext?
    private var generation = UUID()

    func load(_ ref: String, currency: String, client: AdminCustomerDirectoryClient, origin current: APICommandContext) async {
        if origin == current && (busy || pending != nil) { return }
        let ticket = UUID()
        generation = ticket; origin = current; busy = true
        review = nil; receipt = nil; pending = nil; message = nil; uncertain = false
        defer { if generation == ticket { busy = false } }
        do {
            let row = try await client.orderCreditLimit(for:ref,currency:currency,origin:current)
            if generation == ticket { review = row }
        } catch {
            if generation == ticket { message = "Could not load this currency. Check the currency code and your access." }
        }
    }

    func prepare(amount text: String, withdraw: Bool, reason: CustomerStatusReason?, origin current: APICommandContext) {
        guard origin == current, !busy, pending == nil, let review, review.editable, let reason else { return }
        let amount = withdraw ? nil : CustomerOrderLimitReview.canonicalAmount(text)
        guard withdraw || amount != nil else {
            message = "Enter zero or a positive amount with up to 26 whole digits and six decimal places."; return
        }
        guard amount != review.limit else { message = "The proposed limit matches the current setting."; return }
        message = nil
        pending = Pending(review:review,amount:amount,reason:reason,key:UUID())
    }

    func cancel() {
        guard !busy, !uncertain else { return }
        pending = nil; message = nil
    }

    func confirm(client: AdminCustomerDirectoryClient, origin current: APICommandContext) async {
        guard origin == current, !busy, let intent = pending else { return }
        let ticket = generation
        busy = true; message = nil
        defer { if generation == ticket { busy = false } }
        do {
            let value = try await client.saveOrderLimit(intent.review,limit:intent.amount,reason:intent.reason,key:intent.key,origin:current)
            guard generation == ticket else { return }
            review = nil; pending = nil; receipt = value; uncertain = false
        } catch {
            guard generation == ticket else { return }
            if error is APICommandError || error is CustomerMatchRequestError || error as? AppError == .forbidden
                || error as? AppError == .unauthorized || error as? AppError == .notFound {
                review = nil; pending = nil; uncertain = false
                message = "The record or your access changed. Load the current limit before trying again."
            } else {
                uncertain = true
                message = "The outcome is unconfirmed. Retry the same change to retrieve its receipt."
            }
        }
    }
}
