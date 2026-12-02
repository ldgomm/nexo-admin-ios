import Foundation
import Combine

@MainActor
final class AdminCustomerStatusModel: ObservableObject {
    private struct Pending { let review: AdminCustomerStatusReview, reason: CustomerStatusReason, key: UUID }
    @Published private(set) var review: AdminCustomerStatusReview?
    @Published private(set) var receipt: AdminCustomerStatusReceipt?
    @Published private(set) var message: String?
    @Published private(set) var busy = false
    @Published private var pending: Pending?
    var needsRetry: Bool { pending != nil }
    private var origin: APICommandContext?
    private var reference: String?
    private var generation = UUID()

    func load(_ ref: String, client: AdminCustomerDirectoryClient, origin current: APICommandContext) async {
        if origin == current, reference == ref, busy || pending != nil { return }
        let ticket = UUID()
        generation = ticket; origin = current; reference = ref; pending = nil
        review = nil; receipt = nil; message = nil; busy = true
        defer { if generation == ticket { busy = false } }
        do {
            let value = try await client.statusReview(for:ref,origin:current)
            guard generation == ticket else { return }
            review = value
        } catch {
            guard generation == ticket else { return }
            message = "Could not load the current status. Refresh to try again."
        }
    }

    func submit(reason: CustomerStatusReason?, confirmed: Bool, allowed: Bool, client: AdminCustomerDirectoryClient,
                origin current: APICommandContext) async {
        guard allowed, origin == current else {
            generation = UUID(); review = nil; receipt = nil; pending = nil; busy = false
            message = "Access changed. Reopen the customer directory."; return
        }
        guard !busy, receipt == nil else { return }
        if pending == nil {
            guard confirmed, let reason, let review, review.target != nil else { return }
            pending = .init(review:review,reason:reason,key:UUID())
        }
        guard let command = pending else { return }
        let ticket = generation
        busy = true; message = nil
        defer { if generation == ticket { busy = false } }
        do {
            let saved = try await client.changeStatus(command.review,reason:command.reason,key:command.key,origin:current)
            guard generation == ticket else { return }
            receipt = saved; review = nil; pending = nil
        } catch {
            guard generation == ticket else { return }
            if error is APICommandError || error as? AppError == .forbidden || error as? AppError == .unauthorized ||
                error as? AppError == .notFound || error is CustomerMatchRequestError {
                review = nil; pending = nil; message = "Access or the customer record has changed. Refresh before making another decision."
            } else {
                message = "The outcome is unconfirmed. Retry to retrieve the receipt for this change."
            }
        }
    }
}
