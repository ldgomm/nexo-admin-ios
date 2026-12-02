import Combine
import Foundation

@MainActor
final class AdminCustomerDetailsModel: ObservableObject {
    @Published private(set) var review: AdminCustomerDetailReview?
    @Published var draft = CustomerDetailDraft()
    @Published private(set) var pending: CustomerDetailCommand?
    @Published private(set) var receipt: AdminCustomerDetailReceipt?
    @Published private(set) var busy = false
    @Published private(set) var uncertain = false
    @Published private(set) var message: String?
    private var key: UUID?, origin: APICommandContext?, reference: String?
    private var generation = UUID()

    func clear() {
        generation = UUID()
        origin = nil
        reference = nil
        key = nil
        review = nil
        draft = CustomerDetailDraft()
        pending = nil
        receipt = nil
        busy = false
        uncertain = false
        message = nil
    }
    func load(_ ref: String, allowed: Bool, client: AdminCustomerDirectoryClient, origin current: APICommandContext)
        async
    {
        guard allowed, (try? client.matchContext(current)) != nil else {
            clear()
            message = "Access changed. Reopen the customer directory."
            return
        }
        if current == origin, ref == reference, busy || pending != nil { return }
        clear()
        let ticket = generation
        origin = current
        reference = ref
        busy = true
        defer { if generation == ticket { busy = false } }
        do {
            let value = try await client.detailReview(for: ref, origin: current)
            guard generation == ticket else { return }
            review = value
            draft = CustomerDetailDraft(value.fields)
        } catch {
            guard generation == ticket else { return }
            message = "Could not load the customer details. Refresh to try again."
        }
    }
    func prepare(_ reason: CustomerDetailReason?, allowed: Bool, origin current: APICommandContext) {
        guard allowed, origin == current else {
            clear()
            message = "Access changed. Reopen the customer directory."
            return
        }
        guard !busy, pending == nil, receipt == nil, let review, let fields = review.fields,
            let token = review.reviewToken, let reason
        else { return }
        do {
            let patch = try draft.edits(from: fields)
            pending = .init(customer: review.customer, reviewToken: token, reason: reason, changes: patch)
            key = UUID()
            uncertain = false
            message = nil
        } catch AppError.validation(let text) { message = text } catch { message = "Review the entered details." }
    }
    func editAgain() {
        guard !busy, !uncertain else { return }
        pending = nil
        key = nil
        message = nil
    }
    func save(
        confirmed: Bool, allowed: Bool, client: AdminCustomerDirectoryClient, origin current: APICommandContext
    ) async {
        guard allowed, origin == current else {
            clear()
            message = "Access changed. Reopen the customer directory."
            return
        }
        guard confirmed, !busy, let review, let command = pending, let key else { return }
        let ticket = generation
        busy = true
        message = nil
        defer { if generation == ticket { busy = false } }
        do {
            let saved = try await client.saveDetails(command, review: review, key: key, origin: current)
            guard generation == ticket else { return }
            clear()
            receipt = saved
        } catch {
            guard generation == ticket else { return }
            if error is APICommandError || error as? AppError == .forbidden || error as? AppError == .unauthorized
                || error as? AppError == .notFound || error is CustomerMatchRequestError
            {
                clear()
                message = "Access or the record has changed. Refresh before editing again."
            } else {
                uncertain = true
                message = "The outcome is unconfirmed. Retry the same edit to retrieve its receipt."
            }
        }
    }
}
