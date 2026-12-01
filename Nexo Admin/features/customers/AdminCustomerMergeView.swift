import SwiftUI

struct AdminCustomerMergeView: View {
    let source: AdminCustomerSummary
    let match: AdminCustomerMatch
    let client: AdminCustomerDirectoryClient
    let origin: APICommandContext
    let allowed: Bool
    let onRecorded: () -> Void
    @StateObject private var model = AdminCustomerMergeModel()
    @State private var primary: String?
    @State private var checked = false
    @State private var confirming = false

    var body: some View {
        Form {
            Section("Choose the primary customer") {
                ForEach(AdminCustomerDirectoryClient.eligiblePrimaries(source,match.customer)) { customer in
                    Button {
                        primary = customer.id
                        checked = false
                    } label: {
                        HStack {
                            VStack(alignment:.leading) { Text(customer.displayName); Text(customer.id).font(.caption) }
                            Spacer()
                            if primary == customer.id { Image(systemName:"checkmark").accessibilityLabel("Selected") }
                        }
                    }
                    .disabled(model.command != nil || model.needsRefresh || model.saving)
                }
            }
            if let primary {
                let alias = primary == source.id ? match.id : source.id
                Section("Review the merge") {
                    LabeledContent("Primary",value:primary)
                    LabeledContent("Alias",value:alias)
                    Text("Admin will link the alias to the primary customer. Existing sales and documents keep their original customer reference.")
                    Toggle("I have verified that both profiles belong to the same customer.",isOn:$checked)
                        .disabled(model.command != nil || model.needsRefresh || model.saving)
                    if model.command == nil && !model.needsRefresh {
                        Button("Review merge") { confirming = true }.disabled(!checked || !allowed || model.saving)
                    }
                }
            }
            if let message = model.message { Text(message) }
            if model.saving { ProgressView("Recording merge") }
            else if model.command != nil {
                Button("Retry the same merge") { Task { await submit() } }
            }
        }
        .navigationTitle("Merge customers")
        .navigationBarBackButtonHidden(model.saving)
        .interactiveDismissDisabled(model.saving)
        .confirmationDialog("Record this customer merge?",isPresented:$confirming,titleVisibility:.visible) {
            Button("Record merge") {
                model.prepare(source:source,match:match,primary:primary,confirmed:checked,allowed:allowed,origin:origin)
                Task { await submit() }
            }
            Button("Cancel",role:.cancel) { }
        } message: { if let primary { Text("The primary customer will be " + primary + ".") } }
    }

    private func submit() async {
        await model.submit(allowed:allowed,origin:origin) { command,key,scope in
            try await client.merge(command,key:key,origin:scope)
        }
        if model.receipt != nil { onRecorded() }
    }
}

struct AdminCustomerLineageSection: View {
    let reference: String
    let client: AdminCustomerDirectoryClient
    let origin: APICommandContext
    @StateObject private var model = AdminCustomerLineageModel()

    var body: some View {
        Section("Customer links") {
            if let primary = model.primary {
                if primary != reference { LabeledContent("Primary customer",value:primary).textSelection(.enabled) }
                if primary == reference && model.aliases.isEmpty { Text("This profile has no linked aliases.") }
                ForEach(model.aliases,id:\.self) { alias in LabeledContent("Alias",value:alias).textSelection(.enabled) }
                if model.nextCursor != nil { Button("Load more aliases") { Task { await load(more:true) } }.disabled(model.loading) }
            }
            if model.loading { ProgressView() }
            if let message = model.message {
                Text(message)
                Button("Refresh links") { Task { await load() } }
            }
        }
        .task { await load() }
    }

    private func load(more: Bool = false) async {
        await model.load(reference,more:more,origin:origin) { selected,cursor,scope in
            try await client.lineage(for:selected,cursor:cursor,origin:scope)
        }
    }
}
