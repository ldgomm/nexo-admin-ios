import SwiftUI

struct AdminOrderCreditLimitHistoryView: View {
    let reference, currency: String
    let origin: APICommandContext
    let client: AdminCustomerDirectoryClient

    @Environment(\.scenePhase) private var scene
    @State private var cursors: [UUID] = []
    @State private var page: CustomerOrderLimitHistory?
    @State private var displayed: Request?
    @State private var attempt = 0

    private struct Request: Equatable {
        let customer, currency: String
        let origin: APICommandContext
        let before: UUID?
        let active: Bool
        let attempt: Int
    }

    var body: some View {
        let request = Request(customer: reference, currency: currency, origin: origin,
                              before: cursors.last, active: scene == .active, attempt: attempt)
        List {
            if request.active {
                if displayed == request {
                    if let page {
                        if page.revisions.isEmpty {
                            Text("No credit limit changes recorded for \(currency).")
                        }
                        ForEach(page.revisions) { row in
                            Section("Revision \(row.version)") {
                                LabeledContent("Limit", value: row.limit.map { "\(currency) \($0)" } ?? "Withdrawn")
                                LabeledContent("Reason", value: row.reason.title)
                                if let date = row.date {
                                    LabeledContent("Recorded") { Text(date, format: .dateTime.day().month().year().hour().minute().second()) }
                                }
                            }
                        }
                        if let next = page.nextCursor {
                            Button("Older changes") { cursors.append(next) }
                        }
                    } else {
                        Text("Could not load credit limit changes.")
                        Button("Retry") { attempt += 1 }
                    }
                } else { ProgressView("Loading credit limit changes…") }
                if !cursors.isEmpty { Button("Newer changes") { cursors.removeLast() } }
            }
        }
        .navigationTitle("Limit changes · \(currency)")
        .privacySensitive()
        .task(id: request) {
            displayed = nil
            page = nil
            guard request.active else { return }
            let result = try? await client.orderLimitHistory(for: request.customer, currency: request.currency,
                                                            before: request.before, origin: request.origin)
            guard !Task.isCancelled else { return }
            page = result
            displayed = request
        }
    }
}
