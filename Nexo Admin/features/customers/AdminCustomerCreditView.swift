import SwiftUI

struct AdminCustomerCreditView: View {
    let reference: String
    let client: AdminCustomerDirectoryClient
    let origin: APICommandContext
    let allowed: Bool
    @Environment(\.scenePhase) private var scene
    @State private var review: CustomerCreditReview?
    @State private var selected = ""
    @State private var limit = ""
    @State private var message: String?
    @State private var busy = false
    @State private var refresh = UUID()
    private struct Selection: Equatable {
        let origin: APICommandContext
        let ref: String
        let active: Bool
        let refresh: UUID
    }
    var body: some View {
        Form {
            if scene == .active && allowed {
                NavigationLink("View order credit decisions") {
                    AdminCustomerOrderCreditView(reference: reference, client: client, origin: origin, allowed: allowed)
                        .id([reference, origin.organizationId, origin.userId, origin.sessionId])
                }
                if let review, let position = review.position(selected) {
                    Section("Outstanding receivables") {
                        LabeledContent("Customer", value: reference)
                        if let date = review.instant {
                            LabeledContent("As at") {
                                Text(date, format: .dateTime.day().month().year().hour().minute())
                            }
                        }
                        Picker("Currency", selection: $selected) {
                            ForEach(review.currencies, id: \.self) { Text($0).tag($0) }
                        }.onChange(of: selected) { _, _ in limit = "" }
                        LabeledContent(
                            "Outstanding (\(position.openCount))", value: "\(selected) \(position.outstanding)")
                        LabeledContent(
                            "Overdue (\(position.overdueCount))", value: "\(selected) \(position.overdue)")
                    }
                    NavigationLink("Manage order credit limit") {
                        AdminOrderCreditLimitView(reference:reference,client:client,origin:origin,initialCurrency:selected)
                            .id([reference,origin.organizationId,origin.userId,origin.sessionId,selected])
                    }
                    Section("Try a credit limit") {
                        TextField("Proposed limit in \(selected)", text: $limit).keyboardType(.decimalPad)
                        if !limit.isEmpty {
                            switch CustomerCreditComparison(limit: limit, position: position) {
                            case .available(let amount):
                                LabeledContent("Available within limit", value: "\(selected) \(amount)")
                            case .atLimit: Text("The outstanding amount equals the proposed limit.")
                            case .excess(let amount):
                                LabeledContent("Above proposed limit", value: "\(selected) \(amount)")
                            case nil: Text("Enter a positive amount or zero, with up to six decimal places.")
                            }
                        }
                        Text("The proposed limit stays on this device for this review.").font(.footnote)
                    }
                }
                if busy { ProgressView("Loading receivables…") }
                if let message { Text(message) }
                Button("Refresh receivables") { refresh = UUID() }.disabled(busy)
            } else if !allowed {
                Text("Full customer access is required for this review.")
            }
        }
        .navigationTitle("Credit limit preview")
        .privacySensitive()
        .task(id: Selection(origin: origin, ref: reference, active: allowed && scene == .active, refresh: refresh))
        {
            review = nil
            limit = ""
            message = nil
            selected = ""
            busy = false
            guard scene == .active, allowed else { return }
            busy = true
            do {
                let result = try await client.creditReview(for: reference, origin: origin)
                guard !Task.isCancelled else { return }
                review = result
                selected = result.baseCurrency
                busy = false
            } catch {
                guard !Task.isCancelled else { return }
                busy = false
                message = "Could not load receivables. Check your access and refresh."
            }
        }
    }
}
