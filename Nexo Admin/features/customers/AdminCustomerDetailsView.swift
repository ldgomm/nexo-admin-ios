import SwiftUI

struct AdminCustomerDetailsView: View {
    let reference: String
    let client: AdminCustomerDirectoryClient
    let origin: APICommandContext
    let allowed: Bool
    let onChange: () -> Void

    @Environment(\.scenePhase) private var scene
    @StateObject private var model = AdminCustomerDetailsModel()
    @State private var reason: CustomerDetailReason?

    private struct Selection: Equatable {
        let reference: String
        let origin: APICommandContext
        let allowed: Bool
    }

    var body: some View {
        Form {
            LabeledContent("Customer", value: reference)
            if !allowed {
                Text("Full customer access is required to review these details.")
            } else if scene == .active {
                if let receipt = model.receipt {
                    Section("Changes saved") {
                        Text(receipt.changedFields.map(\.title).joined(separator: ", "))
                        LabeledContent("Reason", value: receipt.reason.title)
                        LabeledContent("Receipt", value: receipt.receiptId.uuidString.lowercased()).textSelection(
                            .enabled)
                    }
                } else if let command = model.pending, let original = model.review?.fields {
                    Section("Review changes") {
                        ForEach(CustomerDetailField.allCases, id: \.self) { field in
                            if let change = command.changes[field.rawValue] {
                                let previous = CustomerDetailDraft(original)[field]
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(field.title).font(.headline)
                                    LabeledContent("Previous", value: previous.isEmpty ? "None" : previous)
                                    LabeledContent("New", value: change.shown)
                                }
                            }
                        }
                        LabeledContent("Reason", value: command.reason.title)
                        Button(model.uncertain ? "Retry the same edit" : "Confirm changes") {
                            Task {
                                await model.save(confirmed: true, allowed: allowed, client: client, origin: origin)
                                if model.receipt != nil { onChange() }
                            }
                        }.disabled(model.busy)
                        if !model.uncertain { Button("Back to editing") { model.editAgain() }.disabled(model.busy) }
                    }
                } else if let rule = model.review?.restriction {
                    Text(rule.message)
                } else if model.review?.fields != nil && allowed {
                    Section("Customer details") {
                        TextField("Display name", text: $model.draft.displayName)
                        TextField("Primary email", text: $model.draft.email).keyboardType(.emailAddress)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        TextField("Primary phone", text: $model.draft.phone).keyboardType(.phonePad)
                        TextField("Primary billing address lines", text: $model.draft.billingLines, axis: .vertical)
                            .lineLimit(1...8)
                        TextField("Customer notes", text: $model.draft.notes, axis: .vertical).lineLimit(1...8)
                    }
                    Section {
                        Picker("Reason", selection: $reason) {
                            Text("Choose a reason").tag(nil as CustomerDetailReason?)
                            ForEach(CustomerDetailReason.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
                        }
                        Button("Review changes") { model.prepare(reason, allowed: allowed, origin: origin) }
                            .disabled(reason == nil || model.busy)
                    }
                }
                if model.busy { ProgressView() }
                if let message = model.message {
                    Text(message)
                    if model.review == nil && !model.busy {
                        Button("Refresh details") { Task { await reload() } }
                    }
                }
            }
        }
        .navigationTitle("Customer details")
        .privacySensitive()
        .task(id: Selection(reference: reference, origin: origin, allowed: allowed)) { await reload() }
        .onChange(of: scene) { _, value in
            if value == .active && (try? client.matchContext(origin)) == nil {
                Task { await model.load(reference, allowed: false, client: client, origin: origin) }
            }
        }
    }

    private func reload() async {
        reason = nil
        await model.load(reference, allowed: allowed, client: client, origin: origin)
    }
}
