import Combine
import Foundation

enum CustomerTermsChoice: String, CaseIterable {
    case immediate = "Due on receipt"
    case deferred = "Number of days"
    case remove = "No default"

    static func deferredDays(_ input: String) -> Int? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...4).contains(text.utf8.count), text.utf8.allSatisfy({ (48...57).contains($0) }),
              let n = Int(text), (1...3650).contains(n) else { return nil }
        return n
    }
}

@MainActor final class AdminCustomerOrderTermsModel: ObservableObject {
    struct Intent {
        let review: CustomerOrderTermsReview
        let days: Int?
        let reason: CustomerStatusReason
        let key = UUID()
    }

    @Published private(set) var review: CustomerOrderTermsReview?
    @Published private(set) var pending: Intent?
    @Published private(set) var receipt: CustomerOrderTermsReceipt?
    @Published private(set) var message: String?
    @Published private(set) var busy = false
    @Published private(set) var uncertain = false
    private var context: APICommandContext?
    private var reference: String?
    private var generation = UUID()

    func load(_ ref: String, client: AdminCustomerDirectoryClient, origin: APICommandContext) async {
        if context == origin && reference == ref && (busy || pending != nil) { return }
        let ticket = UUID()
        generation = ticket
        context = origin
        reference = ref
        review = nil; receipt = nil; pending = nil; message = nil
        uncertain = false; busy = true
        defer { if generation == ticket { busy = false } }
        do {
            let current = try await client.orderPaymentTerms(for: ref, origin: origin)
            if generation == ticket { review = current }
        } catch {
            if generation == ticket { message = "Could not load the payment terms. Check your access and try again." }
        }
    }

    func prepare(_ choice: CustomerTermsChoice, input: String, reason: CustomerStatusReason?, origin: APICommandContext) {
        guard context == origin, !busy, pending == nil, let review, review.editable, let reason else { return }
        let days: Int?
        switch choice {
        case .immediate: days = 0
        case .remove: days = nil
        case .deferred:
            guard let value = CustomerTermsChoice.deferredDays(input) else {
                message = "Enter a whole number from 1 to 3650."; return
            }
            days = value
        }
        guard days != review.days else { message = "These terms already apply."; return }
        message = nil
        pending = Intent(review: review, days: days, reason: reason)
    }

    func edit() {
        guard !busy, !uncertain else { return }
        pending = nil
    }

    func save(client: AdminCustomerDirectoryClient, origin: APICommandContext) async {
        guard context == origin, !busy, let intent = pending else { return }
        let ticket = generation
        busy = true; message = nil
        defer { if generation == ticket { busy = false } }
        do {
            let result = try await client.saveOrderPaymentTerms(intent.review, days: intent.days, reason: intent.reason,
                                                                key: intent.key, origin: origin)
            guard generation == ticket else { return }
            receipt = result; pending = nil; review = nil; uncertain = false
        } catch {
            guard generation == ticket else { return }
            if error is APICommandError || error is CustomerMatchRequestError || error as? AppError == .forbidden
                || error as? AppError == .unauthorized || error as? AppError == .notFound {
                review = nil; pending = nil; uncertain = false
                message = "The record or your access changed. Reload the current terms."
            } else {
                uncertain = true
                message = "The outcome is unconfirmed. Retry the same change to retrieve the receipt."
            }
        }
    }
}
