import SwiftUI

struct AdminOrderDeliveryReviewView: View {
    @ObservedObject var viewModel: AdminPurchaseOrderViewModel
    let order: AdminPurchaseOrder
    let openedIn: APICommandContext?
    @State private var review: AdminOrderDeliveryReview?
    @State private var origin: APICommandContext?
    @State private var failure: String?
    @State private var request = UUID()

    var body: some View {
        List {
            if let review, origin == openedIn, origin == viewModel.deliveryReviewContext, viewModel.order(id: order.id) != nil {
                Section(order.orderNumber) {
                    LabeledContent("Confirmed receipts", value: String(review.receiptCount))
                    LabeledContent("Order version", value: String(review.version))
                    if review.unassignedLines > 0 {
                        Text(review.unassignedLines == 1
                            ? "One receipt line could not be matched to an order line and unit. Its quantity is excluded."
                            : "\(review.unassignedLines) receipt lines could not be matched to an order line and unit. Their quantities are excluded.")
                            .foregroundStyle(.secondary)
                    }
                    if review.receiptCount == 0 {
                        Text("There are no visible confirmed receipts for this order.")
                    }
                }
                ForEach(review.lines) { line in
                    Section(line.description) {
                        LabeledContent("Order line", value: line.id)
                        quantity("Ordered", line.ordered, line.unit)
                        quantity("Delivered", line.delivered, line.unit)
                        quantity("Accepted on receipts", line.accepted, line.unit)
                        quantity("Rejected", line.rejected, line.unit)
                        quantity("Accepted on order", line.acceptedOnOrder, line.unit)
                        if line.difference != 0 {
                            quantity("Order minus visible receipts", line.difference, line.unit)
                        }
                        quantity(review.status.outstandingLabel, line.outstanding, line.unit)
                    }
                }
            } else if let failure {
                Section {
                    Text(failure)
                    Button("Retry") { Task { await refresh() } }
                }
            } else {
                ProgressView("Reading deliveries…")
            }
        }
        .navigationTitle("Delivery review")
        .task(id: viewModel.deliveryReviewContext) { await refresh() }
        .refreshable { await refresh() }
    }

    private func quantity(_ label: String, _ amount: Decimal, _ unit: String) -> some View {
        LabeledContent(label, value: "\(NSDecimalNumber(decimal: amount).stringValue) \(unit)")
    }

    @MainActor
    private func refresh() async {
        let key = UUID()
        request = key
        origin = viewModel.deliveryReviewContext
        review = nil
        failure = nil
        guard origin == openedIn else {
            failure = "Reopen this order in the current session."
            return
        }
        do {
            let result = try await viewModel.deliveryReview(for: order)
            guard request == key, !Task.isCancelled else { return }
            review = result
        } catch {
            guard request == key, !Task.isCancelled else { return }
            failure = (error as? AdminOrderDeliveryReview.ReadError)?.errorDescription ?? error.userFriendlyMessage
        }
    }
}
