import Combine
import Foundation

@MainActor final class AdminAssignedWarehouseDirectoryModel: ObservableObject {
    enum State { case loading, ready([AdminInventoryWarehouse]), denied, failed }
    @Published private(set) var state: State = .loading
    private var request = UUID()

    func clear() {
        request = UUID()
        state = .loading
    }

    func load(branch: String, client: AdminWarehouseDirectoryClient, origin: APICommandContext) async {
        clear()
        let current = request
        do {
            let rows = try await client.all(branchId: branch, assignedTo: origin)
            guard current == request, !Task.isCancelled else { return }
            state = .ready(rows)
        } catch {
            guard current == request, !Task.isCancelled else { return }
            switch error as? AppError {
            case .forbidden, .notFound, .unauthorized: state = .denied
            default: state = .failed
            }
        }
    }
}
