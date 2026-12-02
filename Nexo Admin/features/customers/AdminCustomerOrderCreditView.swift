import SwiftUI

struct AdminCustomerOrderCreditView: View {
    let reference: String
    let client: AdminCustomerDirectoryClient
    let origin: APICommandContext
    let allowed: Bool

    @Environment(\.scenePhase) private var scene
    @State private var cursors: [UUID] = []
    @State private var page: CustomerOrderCreditPage?
    @State private var displayed: Request?
    @State private var message: String?
    @State private var revision = 0

    private struct Request: Equatable {
        let customer: String
        let origin: APICommandContext
        let before: UUID?
        let active: Bool
        let revision: Int
    }
    private var request: Request {
        Request(customer: reference, origin: origin, before: cursors.last, active: scene == .active && allowed, revision: revision)
    }

    var body: some View {
        let selection = request
        List {
            if selection.active {
                if displayed == selection, let page {
                    if page.decisions.isEmpty { Text("No recorded order credit decisions for this customer.") }
                    ForEach(page.decisions) { row in
                        Section {
                            LabeledContent("Decision", value: row.outcome.title)
                            LabeledContent("Order", value: row.orderId.uuidString.lowercased()).textSelection(.enabled)
                            if let date = row.date {
                                LabeledContent("Decided") { Text(date, format: .dateTime.day().month().year().hour().minute().second()) }
                            }
                            LabeledContent("Order currency", value: row.orderCurrency)
                            LabeledContent("Limit at decision", value: row.limit)
                            LabeledContent("Exposure at decision", value: row.exposure)
                            if let policy = row.limitRevision {
                                LabeledContent("Limit policy", value: policy.withdrawn
                                    ? "Withdrawn at revision \(policy.version)" : "Applied revision \(policy.version)")
                            } else { LabeledContent("Limit policy", value: "No linked revision") }
                        }
                    }
                    if let next = page.nextCursor {
                        Button("Older decisions") { cursors.append(next) }
                    }
                } else if displayed == selection, let message {
                    Text(message)
                    Button("Retry") { revision += 1 }
                } else { ProgressView("Loading decisions…") }
                if !cursors.isEmpty { Button("Newer decisions") { cursors.removeLast() } }
            } else if !allowed { Text("Full customer access is required to view order credit decisions.") }
        }
        .navigationTitle("Order credit decisions")
        .privacySensitive()
        .task(id: selection) {
            page = nil
            displayed = nil
            message = nil
            guard selection.active else { return }
            do {
                let result = try await client.orderCreditHistory(for: selection.customer, before: selection.before, origin: selection.origin)
                guard !Task.isCancelled else { return }
                page = result
            } catch {
                guard !Task.isCancelled else { return }
                message = "Could not load the credit decisions. Check your access and try again."
            }
            displayed = selection
        }
    }
}
