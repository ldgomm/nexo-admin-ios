import Foundation

enum SupplierImportFileError: Error, LocalizedError, Equatable {
    case size, encoding, header, noRows, rowLimit
    case quoting(Int)

    var errorDescription: String? {
        switch self {
        case .size: return "The file is larger than 256 KiB."
        case .encoding: return "Save the file as a UTF-8 CSV."
        case .header: return "Check the header. Use legalName with optional tradeName, identificationType and identificationNumber. Include both identification columns together."
        case .noRows: return "The file contains no supplier rows."
        case .rowLimit: return "Choose a file with up to 200 supplier rows."
        case .quoting(let line): return "Check the quotation marks in the record starting on line \(line)."
        }
    }
}

struct SupplierCSVRecord {
    let line: Int
    let fields: [String]
}

struct AdminSupplierImportCSV {
    static let maxBytes = 256 * 1024
    static let maxRows = 200
    static let template = "legalName,tradeName,identificationType,identificationNumber\r\n"
    let header: [String]
    let rows: [SupplierCSVRecord]

    init(_ data: Data) throws {
        guard data.count <= Self.maxBytes else { throw SupplierImportFileError.size }
        guard !data.contains(0), String(data: data, encoding: .utf8) != nil else { throw SupplierImportFileError.encoding }
        let bytes = Array(data)
        let start = bytes.starts(with: [0xef, 0xbb, 0xbf]) ? 3 : 0
        let firstLine = bytes[start...].drop(while: { $0 == 13 || $0 == 10 }).prefix(while: { $0 != 13 && $0 != 10 })
        let separator: UInt8 = firstLine.contains(59) && !firstLine.contains(44) ? 59 : 44
        let records = try Self.parse(bytes, from: start, separator: separator)
        let columns = records.first?.fields.map { $0.trimmingCharacters(in: .whitespaces) } ?? []
        let keys = Set(columns)
        guard keys.count == columns.count, keys.contains("legalName"),
              keys.isSubset(of: ["legalName", "tradeName", "identificationType", "identificationNumber"]),
              keys.contains("identificationType") == keys.contains("identificationNumber")
        else { throw SupplierImportFileError.header }
        guard records.count > 1 else { throw SupplierImportFileError.noRows }
        header = columns
        rows = Array(records.dropFirst())
    }

    private enum FieldState { case plain, quoted, closed }

    private static func parse(_ bytes: [UInt8], from start: Int, separator: UInt8) throws -> [SupplierCSVRecord] {
        var rows: [SupplierCSVRecord] = []
        var fields: [String] = []
        var buffer: [UInt8] = []
        var state = FieldState.plain
        var line = 1
        var recordLine = line
        var hasContent = false
        var index = start

        func endField() {
            fields.append(String(decoding: buffer, as: UTF8.self))
            buffer.removeAll(keepingCapacity: true)
        }
        func endRecord() throws {
            if hasContent {
                endField()
                rows.append(.init(line: recordLine, fields: fields))
                guard rows.count <= maxRows + 1 else { throw SupplierImportFileError.rowLimit }
            }
            fields.removeAll(keepingCapacity: true)
            hasContent = false
            state = .plain
        }

        while index < bytes.count {
            let byte = bytes[index]
            index += 1
            if byte == 10 || byte == 13 {
                let crlf = byte == 13 && index < bytes.count && bytes[index] == 10
                if crlf { index += 1 }
                line += 1
                if state == .quoted {
                    buffer.append(byte)
                    if crlf { buffer.append(10) }
                } else {
                    try endRecord()
                    recordLine = line
                }
                continue
            }
            hasContent = true
            if byte == 34 {
                switch state {
                case .plain:
                    guard buffer.isEmpty else { throw SupplierImportFileError.quoting(recordLine) }
                    state = .quoted
                case .quoted: state = .closed
                case .closed: buffer.append(34); state = .quoted
                }
            } else if byte == separator && state != .quoted {
                endField()
                state = .plain
            } else {
                guard state != .closed else { throw SupplierImportFileError.quoting(recordLine) }
                buffer.append(byte)
            }
        }
        guard state != .quoted else { throw SupplierImportFileError.quoting(recordLine) }
        try endRecord()
        return rows
    }
}
