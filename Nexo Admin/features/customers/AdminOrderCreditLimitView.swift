import SwiftUI

struct AdminOrderCreditLimitView: View {
    let reference: String
    let client: AdminCustomerDirectoryClient
    let origin: APICommandContext
    let initialCurrency: String
    @Environment(\.scenePhase) private var scene
    @StateObject private var model = AdminOrderCreditLimitModel()
    @State private var currency = ""
    @State private var amount = ""
    @State private var reason: CustomerStatusReason?

    var body: some View {
        Form {
            if scene == .active {
                LabeledContent("Customer",value:reference)
                if let pending = model.pending {
                    Section("Confirm credit limit change") {
                        LabeledContent("Current",value:display(pending.review.limit,in:pending.review.currency))
                        LabeledContent("Proposed",value:display(pending.amount,in:pending.review.currency))
                        LabeledContent("Reason",value:pending.reason.title)
                        Button(model.uncertain ? "Retry the same change" : "Confirm change") {
                            Task { await model.confirm(client:client,origin:origin) }
                        }.disabled(model.busy)
                        if !model.uncertain { Button("Back to editing") { model.cancel() }.disabled(model.busy) }
                    }
                } else {
                    Section("Order currency") {
                        TextField("Three-letter currency code",text:$currency).textInputAutocapitalization(.characters).autocorrectionDisabled()
                        Button("Load current limit") { Task { await load() } }
                            .disabled(model.busy || !CustomerCreditReview.currencyCode(currency.uppercased()))
                    }
                    if let receipt=model.receipt, currency.uppercased() == receipt.currency {
                        Section("Saved") {
                            LabeledContent("Limit",value:display(receipt.limit,in:receipt.currency))
                            LabeledContent("Revision",value:String(receipt.version))
                            LabeledContent("Receipt",value:receipt.requestId.uuidString.lowercased()).textSelection(.enabled)
                        }
                    } else if let row=model.review, currency.uppercased() == row.currency {
                        Section("Formal sales order approvals") {
                            LabeledContent("Current limit",value:display(row.limit,in:row.currency))
                            if row.editable {
                                Text("A new approval compares the order’s submitted exposure with this limit.")
                                TextField("New limit in "+row.currency,text:$amount).keyboardType(.decimalPad)
                                Picker("Reason",selection:$reason) {
                                    Text("Choose a reason").tag(nil as CustomerStatusReason?)
                                    ForEach(CustomerStatusReason.allCases,id:\.self) { Text($0.title).tag(Optional($0)) }
                                }
                                Button("Review new limit") { model.prepare(amount:amount,withdraw:false,reason:reason,origin:origin) }
                                    .disabled(reason == nil || amount.isEmpty || model.busy)
                                if row.limit != nil {
                                    Button("Review withdrawal") { model.prepare(amount:"",withdraw:true,reason:reason,origin:origin) }
                                        .disabled(reason == nil || model.busy)
                                }
                            } else { Text("This customer’s current status protects their credit settings.") }
                        }
                    }
                }
                if model.pending == nil, let code = model.review?.currency ?? model.receipt?.currency,
                   currency.uppercased() == code {
                    NavigationLink("View limit changes") {
                        AdminOrderCreditLimitHistoryView(reference: reference, currency: code, origin: origin, client: client)
                            .id([reference, code, origin.organizationId, origin.userId, origin.sessionId])
                    }
                }
                if model.busy { ProgressView() }
                if let message=model.message { Text(message) }
            }
        }
        .navigationTitle("Order credit limit").privacySensitive()
        .task { currency=initialCurrency; await load() }
    }

    private func display(_ value: String?, in code: String) -> String {
        value.map { code+" "+$0 } ?? "No configured limit"
    }

    private func load() async {
        let code=currency.uppercased()
        currency=code; amount=""; reason=nil
        await model.load(reference,currency:code,client:client,origin:origin)
    }
}
