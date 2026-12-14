import Foundation

struct AssignedWarehouseOperations: Decodable, Sendable {
    struct Term: Decodable, Identifiable, Sendable {
        let operation: WarehouseOperation
        let validUntil: Date?
        var id: WarehouseOperation { operation }
        private enum CodingKeys: CodingKey { case operation, validUntil }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            operation = try c.decode(WarehouseOperation.self, forKey: .operation)
            let value = try c.decode(String?.self, forKey: .validUntil)
            validUntil = try value.map(AssignedWarehouseOperations.instant)
        }
    }

    let organizationId: String
    let readOnly: Bool
    let asOf: String
    let location: WarehousePhysicalSnapshot
    let operations: [Term]

    private static func instant(_ text: String) throws -> Date {
        let basic = text.prefix(19)
        let parser = DateFormatter()
        parser.locale = Locale(identifier:"en_US_POSIX")
        parser.calendar = Calendar(identifier:.gregorian)
        parser.timeZone = TimeZone(secondsFromGMT:0)
        parser.isLenient = false
        parser.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        guard text.range(of:#"^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}\.[0-9]{6}Z\z"#, options:.regularExpression) != nil,
              let date = parser.date(from:String(basic)), parser.string(from:date) == String(basic),
              let fraction = Int(text.dropFirst(20).prefix(6)) else {
            throw AppError.decoding("La fecha de asignación no es válida.")
        }
        return date.addingTimeInterval(Double(fraction) / 1_000_000)
    }

    func refreshAfter(_ choice: WarehouseDefaultSelection, origin: APICommandContext, elapsed: TimeInterval) throws -> TimeInterval {
        let at = try Self.instant(asOf)
        let names = operations.map(\.operation)
        let ordered = WarehouseOperation.allCases.filter { $0 != .transportCost && names.contains($0) }
        let firstEnd = operations.compactMap(\.validUntil).min()
        let duration = min(60, firstEnd?.timeIntervalSince(at) ?? 60) - elapsed
        guard readOnly, organizationId == origin.organizationId, location.matches(choice),
              !names.isEmpty, names == ordered, elapsed >= 0, duration > 0 else {
            throw AppError.decoding("La asignación no corresponde a la bodega o ya venció.")
        }
        return duration
    }
}

extension WarehousePhysicalReader {
    static let operationsPath = "/api/v1/business/inventory/warehouses/assigned/operations"

    func assignedOperations(_ choice: WarehouseDefaultSelection, origin: APICommandContext) async throws -> AssignedWarehouseOperations {
        guard access == .assignment, choice.valid else { throw APICommandError.invalidRequest }
        guard try context() == origin else { throw APICommandError.contextChanged }
        var endpoint = APIEndpoint(path: Self.operationsPath, method: .get, queryItems: [
            .init(name:"branchId",value:choice.branchId), .init(name:"warehouseId",value:choice.warehouseId)
        ], requiresOrganization:true)
        endpoint.readContext = origin
        let report: AssignedWarehouseOperations = try await apiClient.send(endpoint)
        guard try context() == origin else { throw APICommandError.contextChanged }
        _ = try report.refreshAfter(choice, origin:origin, elapsed:0)
        return report
    }
}
