import Combine
import Foundation

@MainActor final class AdminAssignedWarehouseLocationModel: ObservableObject {
    enum State { case loading, ready(WarehousePhysicalSnapshot), denied, failed }
    @Published private(set) var state: State = .loading
    @Published private(set) var operations: [AssignedWarehouseOperations.Term] = []
    private var refresh: Task<Void, Never>?
    private var request = UUID()

    func clear() {
        refresh?.cancel()
        refresh = nil
        operations = []
        request = UUID()
        state = .loading
    }

    func load(_ selection: WarehouseDefaultSelection, reader: WarehousePhysicalReader, origin: APICommandContext, includeOperations: Bool = false) async {
        clear()
        let current = request
        guard reader.access == .assignment else { state = .denied; return }
        do {
            if includeOperations {
                let started = ContinuousClock.now
                let report = try await reader.assignedOperations(selection, origin:origin)
                guard current == request, !Task.isCancelled else { return }
                let elapsed = started.duration(to:.now).components
                let delay = try report.refreshAfter(selection, origin:origin,
                    elapsed:Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18)
                operations = report.operations
                state = .ready(report.location)
                refresh = Task { [weak self] in
                    do { try await Task.sleep(for:.seconds(delay)) } catch { return }
                    guard let self, self.request == current, !Task.isCancelled else { return }
                    self.refresh = nil
                    await self.load(selection, reader:reader, origin:origin, includeOperations:true)
                }
            } else {
                let snapshot = try await reader.read(selection, origin:origin)
                guard current == request, !Task.isCancelled else { return }
                state = .ready(snapshot)
            }
        } catch {
            guard current == request, !Task.isCancelled else { return }
            switch error as? AppError {
            case .forbidden, .notFound, .unauthorized: state = .denied
            default: state = .failed
            }
        }
    }
}
