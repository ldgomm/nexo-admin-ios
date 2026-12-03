import Combine
import Foundation

@MainActor final class AdminWarehouseAccessModel: ObservableObject {
    enum State { case loading, ready(WarehouseAccessReport), failed(String) }
    @Published private(set) var state: State = .loading
    private var request = UUID()

    func clear() {
        request = UUID()
        state = .loading
    }

    func load(_ selection: WarehouseDefaultSelection, client: AdminWarehouseAccessClient, origin: APICommandContext) async {
        clear()
        let ticket = request
        do {
            let report = try await client.coverage(for: selection, origin: origin)
            guard ticket == request, !Task.isCancelled else { return }
            state = .ready(report)
        } catch {
            guard ticket == request, !Task.isCancelled else { return }
            if error as? AppError == .forbidden || error as? AppError == .unauthorized || error as? APICommandError == .contextChanged {
                state = .failed("La sesión actual no tiene acceso a estos permisos.")
            } else if error as? AppError == .notFound {
                state = .failed("La bodega ya no está disponible en esta sucursal.")
            } else {
                state = .failed("No se pudo consultar la cobertura de esta bodega.")
            }
        }
    }
}
