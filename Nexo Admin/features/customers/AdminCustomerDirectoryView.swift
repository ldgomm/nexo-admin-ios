import SwiftUI

private struct AdminCustomerDirectoryEnvironmentKey: EnvironmentKey {
    static let defaultValue: AdminCustomerDirectoryClient? = nil
}

extension EnvironmentValues {
    var adminCustomerDirectory: AdminCustomerDirectoryClient? {
        get { self[AdminCustomerDirectoryEnvironmentKey.self] }
        set { self[AdminCustomerDirectoryEnvironmentKey.self] = newValue }
    }
}

struct AdminCustomerDirectoryView: View {
    let client: AdminCustomerDirectoryClient
    let origin: APICommandContext
    let canDecide: Bool
    @StateObject private var model = AdminCustomerDirectoryModel()
    @State private var filter = AdminCustomerFilter()

    var body: some View {
        List {
            if canDecide {
                NavigationLink("Import customer CSV") {
                    AdminCustomerImportView(client:client,origin:origin,allowed:canDecide) { Task { await load() } }
                }
            }
            Picker("Status", selection: $filter.status) {
                Text("All current").tag(nil as AdminCustomerStatus?)
                ForEach(AdminCustomerStatus.allCases, id: \.self) { status in
                    Text(status.title).tag(Optional(status))
                }
            }
            if model.filter == filter {
                ForEach(model.rows) { customer in
                    NavigationLink {
                        AdminCustomerMatchView(reference:customer.id,client:client,origin:origin,canDecide:canDecide)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(customer.displayName).font(.headline)
                            Text(customer.id).font(.subheadline).textSelection(.enabled)
                            Text(customer.customerType.replacingOccurrences(of: "_", with: " ").capitalized + " · " + customer.status.title)
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                if let error = model.error {
                    Text(error)
                    Button("Try again") { Task { await load(more: model.nextCursor != nil) } }
                } else if model.nextCursor != nil && !model.isLoading {
                    Button("Load more customers") { Task { await load(more: true) } }
                } else if model.rows.isEmpty && !model.isLoading {
                    Text("No customers match this search.")
                }
                if model.isLoading { ProgressView() }
            } else { ProgressView() }
        }
        .navigationTitle("Customers")
        .searchable(text: $filter.query, prompt: "Name or customer reference")
        .task(id: filter) {
            let requested = filter
            if !requested.query.isEmpty { try? await Task.sleep(nanoseconds: 250_000_000) }
            guard !Task.isCancelled, requested == filter else { return }
            await load()
        }
        .refreshable { await load() }
    }

    private func load(more: Bool = false) async {
        await model.load(filter, origin: origin, more: more) { filter, cursor, scope in
            try await client.page(filter, cursor: cursor, origin: scope)
        }
    }
}
