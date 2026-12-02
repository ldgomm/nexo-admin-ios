import SwiftUI

struct AdminCustomerStatusView: View {
    let reference: String
    let client: AdminCustomerDirectoryClient
    let origin: APICommandContext
    let allowed: Bool
    let onChange: () -> Void
    @StateObject private var model = AdminCustomerStatusModel()
    @State private var reason: CustomerStatusReason?
    @State private var confirming = false

    var body: some View {
        Form {
            LabeledContent("Customer",value:reference)
            if let receipt = model.receipt {
                LabeledContent("New status",value:receipt.status.title)
                LabeledContent("Reason",value:receipt.reason.title)
                LabeledContent("Receipt",value:receipt.receiptId.uuidString.lowercased()).textSelection(.enabled)
            } else if let review = model.review {
                LabeledContent("Current status",value:review.status.title)
                if let rule = review.restriction {
                    Text(rule.message)
                } else if let target = review.target, allowed, !model.needsRetry {
                    Picker("Reason",selection:$reason) {
                        Text("Choose a reason").tag(nil as CustomerStatusReason?)
                        ForEach(CustomerStatusReason.allCases,id:\.self) { Text($0.title).tag(Optional($0)) }
                    }
                    Button(target == .inactive ? "Suspend customer…" : "Restore customer…") { confirming = true }
                        .disabled(reason == nil || model.busy)
                }
            }
            if model.busy { ProgressView() }
            if let message = model.message { Text(message) }
            if model.needsRetry {
                Button("Retry the same change") { Task { await submit(confirmed:false) } }.disabled(model.busy)
            } else if model.message != nil && !model.busy {
                Button("Refresh status") { Task { await model.load(reference,client:client,origin:origin) } }
            }
        }
        .navigationTitle("Customer status")
        .task(id:origin) { reason = nil; await model.load(reference,client:client,origin:origin) }
        .alert(model.review?.target == .inactive ? "Suspend this customer?" : "Restore this customer?",isPresented:$confirming) {
            Button("Cancel",role:.cancel) { }
            Button("Confirm change") { Task { await submit(confirmed:true) } }
        } message: { Text(reference + " · " + (reason?.title ?? "")) }
    }

    private func submit(confirmed: Bool) async {
        await model.submit(reason:reason,confirmed:confirmed,allowed:allowed,client:client,origin:origin)
        if model.receipt != nil { onChange() }
    }
}
