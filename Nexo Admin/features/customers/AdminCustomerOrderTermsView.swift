import SwiftUI

struct AdminCustomerOrderTermsView: View {
    let reference: String
    let client: AdminCustomerDirectoryClient
    let origin: APICommandContext

    @Environment(\.scenePhase) private var scene
    @StateObject private var model = AdminCustomerOrderTermsModel()
    @State private var choice: CustomerTermsChoice = .immediate
    @State private var days = ""
    @State private var reason: CustomerStatusReason?

    var body: some View {
        Form {
            if scene == .active {
                LabeledContent("Customer", value: reference)
                NavigationLink("Payment terms history") {
                    AdminCustomerPaymentTermsHistoryView(reference: reference, origin: origin, client: client)
                }
                if let intent = model.pending {
                    Section("Confirm change") {
                        LabeledContent("Current", value: CustomerOrderTermsReview.display(intent.review.days))
                        LabeledContent("New default", value: CustomerOrderTermsReview.display(intent.days))
                        LabeledContent("Reason", value: intent.reason.title)
                        Button(model.uncertain ? "Retry the same change" : "Confirm payment terms") {
                            Task { await model.save(client: client, origin: origin) }
                        }.disabled(model.busy)
                        if !model.uncertain { Button("Back to editing") { model.edit() }.disabled(model.busy) }
                    }
                } else if let saved = model.receipt {
                    Section("Saved") {
                        LabeledContent("Payment terms", value: CustomerOrderTermsReview.display(saved.days))
                        LabeledContent("Revision", value: String(saved.version))
                        Button("Reload current terms") { Task { await load() } }
                    }
                } else if let current = model.review {
                    Section("Direct orders") {
                        LabeledContent("Current default", value: CustomerOrderTermsReview.display(current.days))
                        Text("New direct orders use this default when their payment terms are left open. Agreed terms take precedence.")
                            .font(.footnote)
                    }
                    if current.editable {
                        Section("Change default") {
                            Picker("Payment terms", selection: $choice) {
                                ForEach(CustomerTermsChoice.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                            }
                            if choice == .deferred {
                                TextField("Days (1–3650)", text: $days).keyboardType(.numberPad)
                            }
                            Picker("Reason", selection: $reason) {
                                Text("Choose a reason").tag(nil as CustomerStatusReason?)
                                ForEach(CustomerStatusReason.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
                            }
                            Button("Review change") { model.prepare(choice, input: days, reason: reason, origin: origin) }
                                .disabled(reason == nil || model.busy || (choice == .deferred && CustomerTermsChoice.deferredDays(days) == nil))
                        }
                    } else { Text("The customer’s current status protects their payment terms.") }
                } else if !model.busy {
                    Button("Reload current terms") { Task { await load() } }
                }
                if model.busy { ProgressView() }
                if let message = model.message { Text(message) }
            }
        }
        .navigationTitle("Order payment terms")
        .privacySensitive()
        .task { await load() }
    }

    private func load() async {
        await model.load(reference, client: client, origin: origin)
        if let review = model.review {
            if let value = review.days {
                choice = value == 0 ? .immediate : .deferred
                days = value == 0 ? "" : String(value)
            } else {
                choice = .remove
                days = ""
            }
            reason = nil
        }
    }
}
