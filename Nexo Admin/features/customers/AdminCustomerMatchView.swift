import SwiftUI

struct AdminCustomerMatchView: View {
    let reference: String
    let client: AdminCustomerDirectoryClient
    let origin: APICommandContext
    let canDecide: Bool
    @StateObject private var model = AdminCustomerMatchModel()
    @State private var choice: AdminCustomerMatch?
    @State private var reason = CustomerSeparateReason.distinct
    @State private var linkRevision = UUID()
    @State private var showingConfirmation = false

    var body: some View {
        List {
            AdminCustomerLineageSection(reference:reference,client:client,origin:origin).id(linkRevision)
            Section("Selected customer") {
                if let source = model.source { summary(source) }
                if canDecide {
                    NavigationLink("Pedidos y entregas") {
                        AdminCustomerSalesOrdersView(reference:reference,client:client,origin:origin,allowed:canDecide)
                            .id([reference,origin.organizationId,origin.userId,origin.sessionId])
                    }
                    NavigationLink("Order payment terms") {
                        AdminCustomerOrderTermsView(reference: reference, client: client, origin: origin)
                            .id([reference, origin.organizationId, origin.userId, origin.sessionId])
                    }
                    NavigationLink("Preview a credit limit") {
                        AdminCustomerCreditView(reference:reference,client:client,origin:origin,allowed:canDecide)
                    }
                    NavigationLink("Edit customer details") {
                        AdminCustomerDetailsView(reference:reference,client:client,origin:origin,allowed:canDecide) {
                            Task { await load() }
                        }.id(reference)
                    }
                    NavigationLink("Manage customer status") {
                        AdminCustomerStatusView(reference:reference,client:client,origin:origin,allowed:canDecide) {
                            Task { await load() }
                        }.id(reference)
                    }
                }
            }
            if model.source != nil {
                Section("Possible matches") {
                    ForEach(model.rows) { row in
                        VStack(alignment:.leading,spacing:5) {
                            summary(row.customer)
                            Text(row.signals.map(\.title).joined(separator:" · ")).font(.footnote)
                            if row.decision == .separate { Label("Reviewed · keep separate",systemImage:"checkmark.circle") }
                            else if row.decision == .previous { Text("A previous decision is on record.") }
                            else if canDecide && model.pending == nil {
                                Button("Review this pair") { reason = .distinct; choice = row }
                            }
                        }
                    }
                    if model.rows.isEmpty && !model.loading && model.message == nil { Text("No current customer shares this name or email address.") }
                    if model.nextCursor != nil { Button("Load more matches") { Task { await load(more:true) } }.disabled(model.loading || model.saving || model.pending != nil) }
                }
            }
            if model.loading || model.saving { ProgressView() }
            if let message=model.message { Text(message) }
            if model.pending != nil && !showingConfirmation && !model.saving {
                Button("Retry this decision") { Task { await confirm() } }
                Button("Cancel review",role:.cancel) { model.cancel() }
            } else if !model.loading && !model.saving && model.message != nil && model.pending == nil {
                Button("Refresh matches") { Task { await load() } }
            }
        }
        .navigationTitle("Possible matches")
        .task { await load() }
        .refreshable { linkRevision = UUID(); await load() }
        .sheet(item:$choice) { row in
            NavigationStack {
                Form {
                    if let source=model.source { Section("Selected customer") { summary(source) } }
                    Section("Compare with") { summary(row.customer); Text(row.signals.map(\.title).joined(separator:" · ")) }
                    if let source = model.source, canDecide,
                       !AdminCustomerDirectoryClient.eligiblePrimaries(source,row.customer).isEmpty {
                        NavigationLink("Merge these customer profiles") {
                            AdminCustomerMergeView(source:source,match:row,client:client,origin:origin,allowed:canDecide) {
                                choice = nil
                                linkRevision = UUID()
                                Task { await load() }
                            }
                        }
                    }
                    Section("Keep these customers separate") {
                        Picker("Reason",selection:$reason) { ForEach(row.reasons,id:\.self) { Text($0.title).tag($0) } }
                        Text("Both customer records and their histories will be retained. Your reason will be recorded.")
                        Button("Review decision") {
                            showingConfirmation=true
                        }
                    }
                }
                .navigationTitle("Review pair")
                .toolbar { ToolbarItem(placement:.cancellationAction) { Button("Close") { model.cancel(); choice=nil } } }
                .confirmationDialog("Record a keep-separate decision?",isPresented:$showingConfirmation,titleVisibility:.visible) {
                    Button("Record decision") {
                        model.prepare(row,reason:reason,allowed:canDecide)
                        choice=nil
                        if model.pending != nil { Task { await confirm() } }
                    }
                    Button("Cancel",role:.cancel) { model.cancel() }
                } message: { Text(reason.title) }
            }
        }
    }

    private func summary(_ customer: AdminCustomerSummary) -> some View {
        VStack(alignment:.leading,spacing:2) {
            Text(customer.displayName).font(.headline)
            Text(customer.id).font(.subheadline).textSelection(.enabled)
            Text(customer.customerType.replacingOccurrences(of:"_",with:" ").capitalized + " · " + customer.status.title)
                .font(.caption).foregroundStyle(.secondary)
        }
    }
    private func load(more: Bool = false) async {
        await model.load(reference,origin:origin,more:more) { ref,cursor,scope in try await client.matches(for:ref,cursor:cursor,origin:scope) }
    }
    private func confirm() async {
        await model.confirm(allowed:canDecide,origin:origin) { review,key,scope in try await client.keepSeparate(review,key:key,origin:scope) }
    }
}
