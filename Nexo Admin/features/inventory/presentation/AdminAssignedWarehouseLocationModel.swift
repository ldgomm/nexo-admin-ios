import Combine
import Foundation

@MainActor final class AdminAssignedWarehouseLocationModel: ObservableObject {
    enum State { case loading, ready(WarehousePhysicalSnapshot), denied, failed }
    @Published private(set) var state: State = .loading
    private var request = UUID()

    func clear() {
        request = UUID()
        state = .loading
    }

    func load(_ selection: WarehouseDefaultSelection, reader: WarehousePhysicalReader, origin: APICommandContext) async {
        clear()
        let current = request
        guard reader.access == .assignment else { state = .denied; return }
        do {
            let snapshot = try await reader.read(selection, origin: origin)
            guard current == request, !Task.isCancelled else { return }
            state = .ready(snapshot)
        } catch {
            guard current == request, !Task.isCancelled else { return }
            switch error as? AppError {
            case .forbidden, .notFound, .unauthorized: state = .denied
            default: state = .failed
            }
        }
    }
}
