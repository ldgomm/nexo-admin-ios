import SwiftUI

struct AdminCustomerPaymentTermsHistoryView: View {
    let reference: String
    let origin: APICommandContext
    let client: AdminCustomerDirectoryClient

    @State private var section = PaymentTermsHistorySection.orders

    var body: some View {
        VStack {
            Picker("History", selection: $section) {
                ForEach(PaymentTermsHistorySection.allCases, id: \.self) { item in Text(item.title).tag(item) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            PaymentTermsHistoryList(reference: reference, section: section, origin: origin, client: client)
                .id([reference, section.rawValue, origin.organizationId, origin.userId, origin.sessionId])
        }
        .navigationTitle("Payment terms history")
        .privacySensitive()
    }
}

private struct PaymentTermsHistoryList: View {
    let reference: String
    let section: PaymentTermsHistorySection
    let origin: APICommandContext
    let client: AdminCustomerDirectoryClient

    @Environment(\.scenePhase) private var scene
    @State private var cursors: [UUID] = []
    @State private var page: CustomerPaymentTermsHistoryPage?
    @State private var displayed: Request?
    @State private var attempt = 0

    private struct Request: Equatable {
        let before: UUID?
        let active: Bool
        let attempt: Int
    }

    var body: some View {
        let request = Request(before: cursors.last, active: scene == .active, attempt: attempt)
        List {
            if request.active {
                if displayed != request {
                    ProgressView()
                } else if let page {
                    switch page.items {
                    case .changes(let rows):
                        if rows.isEmpty { Text("No changes to the customer default.") }
                        ForEach(rows) { row in
                            Section("Revision \(row.version)") {
                                LabeledContent("Default", value: row.days.map { CustomerOrderTermsReview.display($0) } ?? "Withdrawn")
                                LabeledContent("Reason", value: row.reason.title)
                                if let date = row.date { LabeledContent("Recorded", value: date.formatted()) }
                            }
                        }
                    case .orders(let rows):
                        if rows.isEmpty { Text("No orders recorded for this customer.") }
                        ForEach(rows) { row in
                            Section {
                                LabeledContent("Order", value: row.id.uuidString.lowercased()).textSelection(.enabled)
                                LabeledContent("Terms", value: CustomerOrderTermsReview.display(row.days))
                                if !row.termsCode.isEmpty { LabeledContent("Terms code", value: row.termsCode) }
                                LabeledContent("Source", value: row.termsOrigin)
                                if let date = row.date { LabeledContent("Created", value: date.formatted()) }
                            }
                        }
                    }
                    if let cursor = page.nextCursor { Button("Older records") { cursors.append(cursor) } }
                } else {
                    Text("Could not load these payment terms.")
                    Button("Retry") { attempt += 1 }
                }
                if !cursors.isEmpty { Button("Newer records") { cursors.removeLast() } }
            }
        }
        .task(id: request) {
            displayed = nil
            page = nil
            guard request.active else { return }
            let value = try? await client.paymentTermsHistory(for: reference, section: section, before: request.before, origin: origin)
            guard !Task.isCancelled else { return }
            page = value
            displayed = request
        }
    }
}
