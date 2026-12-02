import SwiftUI

struct AdminCustomerReversalView: View {
    let client: AdminCustomerDirectoryClient
    let origin: APICommandContext
    let source: AdminCustomerImportReport
    let allowed: Bool
    let onReversed: (AdminCustomerReversalReport) -> Void
    @State private var review: AdminCustomerReversalReport?
    @State private var busy=false
    @State private var confirming=false
    @State private var message: String?

    var body: some View {
        List {
            Section("Import") {
                LabeledContent("Batch",value:source.batchId.uuidString.lowercased()).textSelection(.enabled)
                if busy { ProgressView("Checking import") }
                if let message { Text(message) }
                if let review {
                    switch review.state {
                    case .eligible:
                        Text("All \(review.rows.count) customers can be deactivated. Their original import rows and customer references will be kept.")
                        Button("Reverse this import",role:.destructive) { confirming=true }.disabled(busy || !allowed)
                    case .blocked:
                        Text("The whole file must be eligible. Review the marked rows below.")
                    case .reversed:
                        Text("This import has been reversed.")
                        if let id=review.receiptId { LabeledContent("Receipt",value:id.uuidString.lowercased()).textSelection(.enabled) }
                    }
                }
                Button("Refresh review") { Task { await request(apply:false) } }.disabled(busy || !allowed)
            }
            if let review {
                Section("Source rows") {
                    ForEach(review.rows) { row in
                        VStack(alignment:.leading) {
                            Text("Line \(row.line) · \(row.state.title)").font(.headline)
                            Text(row.customer).textSelection(.enabled)
                        }
                    }
                }
            }
        }
        .navigationTitle("Review import reversal")
        .task(id:source.batchId) { await request(apply:false) }
        .confirmationDialog("Deactivate all customers from this import?",isPresented:$confirming,titleVisibility:.visible) {
            Button("Deactivate imported customers",role:.destructive) { Task { await request(apply:true) } }
            Button("Cancel",role:.cancel) {}
        } message: { Text("Nexo will check every row again before saving the reversal.") }
    }

    @MainActor private func request(apply: Bool) async {
        guard !busy, allowed else { return }
        let previous=review
        if apply && previous?.state != .eligible { return }
        busy=true; message=nil; review=nil
        defer { busy=false }
        do {
            let result: AdminCustomerReversalReport
            if apply, let previous { result=try await client.reverseImport(previous,origin:origin) }
            else { result=try await client.reviewImportReversal(batch:source.batchId,digest:source.sourceSHA256,origin:origin) }
            try Task.checkCancellation()
            try result.verifySourceRows(source)
            review=result
            if result.state == .reversed { onReversed(result) }
        } catch is CancellationError { }
        catch {
            if error is APICommandError || error as? AppError == .unauthorized || error as? AppError == .forbidden {
                message="Access changed. Reopen the customer directory."
            } else if error as? AppError == .notFound { message="This import could not be found in this organisation." }
            else if let failure=error as? CustomerImportFailure { message=failure.errorDescription }
            else { message="The result could not be confirmed. Refresh the review to retrieve the current receipt." }
        }
    }
}
