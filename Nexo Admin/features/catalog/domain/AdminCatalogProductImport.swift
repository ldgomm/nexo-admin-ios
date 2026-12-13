import CryptoKit
import Foundation

enum CatalogProductFileError: Error, LocalizedError {
    case size, encoding, header, empty, tooMany, syntax(Int), incomplete, changed, inaccessible

    var errorDescription: String? {
        switch self {
        case .size: return "Usa un archivo de hasta 256 KiB."
        case .encoding: return "Guarda el archivo como CSV en UTF-8."
        case .header: return "Usa las cinco columnas de la plantilla, en el mismo orden y separadas por comas."
        case .empty: return "Agrega al menos un producto debajo del encabezado."
        case .tooMany: return "Divide el archivo en grupos de hasta 500 filas."
        case .syntax(let line): return "Revisa las comillas y los separadores de la fila que empieza en la línea \(line)."
        case .incomplete: return "No se pudo consultar todo el catálogo y sus unidades. Repite la revisión."
        case .changed: return "El catálogo cambió mientras lo consultábamos. Vuelve a elegir el archivo."
        case .inaccessible: return "No se pudo leer el archivo completo. Descárgalo en el dispositivo e inténtalo de nuevo."
        }
    }
}

struct CatalogProductCSV {
    static let header = "sku,nombre,unidad,precio,moneda"
    static let maxBytes = 256 * 1024
    static let maxRows = 500
    struct Record {
        let line: Int
        let values: [String]
    }
    let digest: String
    let records: [Record]

    init(_ data: Data) throws {
        guard data.count <= Self.maxBytes else { throw CatalogProductFileError.size }
        guard !data.isEmpty else { throw CatalogProductFileError.empty }
        guard String(data: data, encoding: .utf8) != nil, !data.contains(0) else { throw CatalogProductFileError.encoding }
        digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()

        // Work on UTF-8 bytes so CRLF, escaped quotes and multibyte text retain their physical line numbers.
        let bytes = Array(data)
        var i = bytes.starts(with: [0xef, 0xbb, 0xbf]) ? 3 : 0
        var line = 1, start = 1
        var quoted = false, closed = false, started = false
        var field = [UInt8](), fields = [String](), rows = [Record]()
        func endField() throws {
            guard fields.count < 64 else { throw CatalogProductFileError.syntax(start) }
            fields.append(String(decoding: field, as: UTF8.self))
            field.removeAll(keepingCapacity: true)
            closed = false
        }
        func endRow() throws {
            try endField()
            if start == 1 {
                guard fields == Self.header.components(separatedBy: ",") else { throw CatalogProductFileError.header }
            } else {
                guard rows.count < Self.maxRows else { throw CatalogProductFileError.tooMany }
                rows.append(Record(line: start, values: fields))
            }
            fields.removeAll(keepingCapacity: true)
            started = false
        }
        while i < bytes.count {
            let byte = bytes[i]
            i += 1
            started = true
            if byte == 13 || byte == 10 {
                if byte == 13 {
                    guard i < bytes.count, bytes[i] == 10 else { throw CatalogProductFileError.syntax(start) }
                    i += 1
                }
                line += 1
                if quoted { field.append(10) }
                else { try endRow(); start = line }
            } else if quoted {
                if byte != 34 { field.append(byte) }
                else if i < bytes.count, bytes[i] == 34 { field.append(34); i += 1 }
                else { quoted = false; closed = true }
            } else if byte == 44 {
                try endField()
            } else if closed {
                throw CatalogProductFileError.syntax(start)
            } else if byte == 34 {
                guard field.isEmpty else { throw CatalogProductFileError.syntax(start) }
                quoted = true
            } else {
                field.append(byte)
            }
        }
        guard !quoted else { throw CatalogProductFileError.syntax(start) }
        if started { try endRow() }
        guard !rows.isEmpty else { throw CatalogProductFileError.empty }
        records = rows
    }
}

// A product refers to a version of catalog.units. Packaging definitions have a different identity.
struct CatalogProductUnit: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let code: String
    let name: String
    let type: String
    let version: Int
    let validFrom: String
    let validUntil: String?

    static func codeIsValid(_ value: String) -> Bool {
        AdminCatalogQuantityWire.matches(value, "^[a-z][a-z0-9._-]{0,31}$")
    }

    func validate(at time: Date) throws {
        guard !id.isEmpty, id.count <= 128, !id.contains(where: { $0.isWhitespace }),
              Self.codeIsValid(code), !name.isEmpty, name.count <= 128, version > 0,
              ["COUNT","WEIGHT","VOLUME","LENGTH","TIME","SERVICE","CAPACITY","PACKAGE"].contains(type),
              let from = AdminCatalogControlWire.timestamp(validFrom), from <= time else {
            throw AdminCatalogControlError.invalidResponse
        }
        if let validUntil {
            guard let until = AdminCatalogControlWire.timestamp(validUntil), time < until else {
                throw AdminCatalogControlError.invalidResponse
            }
        }
    }
}

struct CatalogProductReferencePage: Codable, Sendable {
    let schemaVersion: Int
    let organizationId: String
    let actorMembershipId: String
    let kind: String
    let currency: String
    let readOnly: Bool
    let canMutate: Bool
    let asOf: String
    let units: [CatalogProductUnit]
    let hasMore: Bool
    let nextCursor: String?

    func validate(organization: String, after: String?) throws {
        guard !organization.isEmpty, organizationId == organization, schemaVersion == 1,
              AdminCatalogControlWire.id(actorMembershipId), kind == "CATALOG_UNITS", readOnly, !canMutate,
              AdminCatalogQuantityWire.matches(currency, "^[A-Z]{3}$"),
              let time = AdminCatalogControlWire.timestamp(asOf),
              units.count <= 25, Set(units.map(\.id)).count == units.count,
              hasMore ? (units.count == 25 && nextCursor == units.last?.code) : nextCursor == nil else {
            throw AdminCatalogControlError.invalidResponse
        }
        var last = after ?? ""
        if let after, !CatalogProductUnit.codeIsValid(after) { throw AdminCatalogControlError.invalidResponse }
        for unit in units {
            try unit.validate(at: time)
            guard unit.code > last else { throw AdminCatalogControlError.invalidResponse }
            last = unit.code
        }
    }
}

@MainActor protocol AdminCatalogProductReferenceRepository {
    func context(organizationId: String) throws -> String
    func productReference(organizationId: String, after: String?) async throws -> CatalogProductReferencePage
}

struct CatalogProductDirectory: Equatable {
    let organization: String
    private(set) var membership: String?
    private(set) var currency: String?
    private(set) var units = [CatalogProductUnit]()
    private(set) var cursor: String?
    private(set) var complete = false

    init(organization: String) { self.organization = organization }

    mutating func receive(_ page: CatalogProductReferencePage) throws {
        guard !complete, units.count < 5000 else { throw CatalogProductFileError.incomplete }
        try page.validate(organization: organization, after: cursor)
        let ids = Set(units.map(\.id))
        guard membership == nil || membership == page.actorMembershipId,
              currency == nil || currency == page.currency,
              cursor == nil || !page.units.isEmpty,
              page.units.allSatisfy({ !ids.contains($0.id) }) else { throw CatalogProductFileError.changed }
        membership = page.actorMembershipId
        currency = page.currency
        units.append(contentsOf: page.units)
        cursor = page.nextCursor
        complete = !page.hasMore
    }
}

struct CatalogProductSnapshot: Equatable {
    let organization: String
    private(set) var membership: String?
    private(set) var items = [AdminCatalogControlItem]()
    private(set) var catalogCursor: String?
    private(set) var catalogDone = false
    private(set) var directory: CatalogProductDirectory
    var unitCursor: String? { directory.cursor }
    var unitsDone: Bool { directory.complete }
    var units: [CatalogProductUnit] { directory.units }
    init(organization: String) {
        self.organization = organization
        directory = CatalogProductDirectory(organization: organization)
    }

    mutating func receive(_ page: AdminCatalogControlPage) throws {
        guard !catalogDone, items.count < 5000 else { throw CatalogProductFileError.incomplete }
        try page.validate(organization: organization, after: catalogCursor)
        guard membership == nil || membership == page.actorMembershipId,
              catalogCursor == nil || !page.items.isEmpty else { throw CatalogProductFileError.changed }
        membership = page.actorMembershipId
        items.append(contentsOf: page.items)
        catalogDone = !page.hasMore
        catalogCursor = page.nextCursor
    }

    mutating func receive(_ page: CatalogProductReferencePage) throws {
        guard catalogDone else { throw CatalogProductFileError.incomplete }
        guard membership == page.actorMembershipId else { throw CatalogProductFileError.changed }
        try directory.receive(page)
    }
}

struct CatalogProductReview {
    enum Issue: String, CaseIterable {
        case columns = "COLUMNAS", sku = "SKU_INVALIDO", name = "NOMBRE_INVALIDO"
        case unit = "UNIDAD_NO_VIGENTE", amount = "PRECIO_INVALIDO", currency = "MONEDA_INVALIDA"
        case foreignCurrency = "MONEDA_DEL_NEGOCIO_DIFIERE"
        case repeatedSKU = "SKU_REPETIDO", repeatedName = "NOMBRE_REPETIDO"
        case knownSKU = "SKU_EN_CATALOGO", knownName = "NOMBRE_EN_CATALOGO"

        var advice: String {
            switch self {
            case .columns: return "Usa exactamente cinco campos. Encierra entre comillas los nombres con comas."
            case .sku: return "Usa de 1 a 64 letras o números sin acentos. También se admiten punto, guion y guion bajo después del primer carácter."
            case .name: return "Escribe un nombre de hasta 256 caracteres en una sola línea, sin fórmulas ni caracteres de control."
            case .unit: return "Indica un código de unidad vigente y sin ambigüedades. Consulta Moneda y unidades en esta pantalla."
            case .amount: return "Usa un precio no negativo con punto y hasta seis decimales."
            case .currency: return "Usa tres letras mayúsculas, por ejemplo USD."
            case .foreignCurrency: return "La moneda no coincide con la del negocio. Comprueba el importe antes de corregirla."
            case .repeatedSKU: return "El SKU se repite en el archivo."
            case .repeatedName: return "Hay más de una fila con este nombre."
            case .knownSKU: return "El SKU ya está en el catálogo."
            case .knownName: return "El nombre coincide con un producto del catálogo."
            }
        }
    }
    struct Row: Identifiable {
        let id: Int
        let sku: String?
        let name: String?
        let unit: String?
        let price: String?
        let currency: String?
        let issues: [Issue]
    }
    let digest: String
    let rows: [Row]
    let baseCurrency: String
    let availableUnitCount: Int
    var flagged: [Row] { rows.filter { !$0.issues.isEmpty } }

    // Export only fixed codes, file identity and line numbers. Never interpolate a field supplied by a user.
    var report: Data {
        var text = "archivo_sha256,linea,codigo\r\n"
        for row in flagged {
            for issue in row.issues { text += "sha256_\(digest),\(row.id),\(issue.rawValue)\r\n" }
        }
        return Data(text.utf8)
    }

    private static func normalized(_ text: String) -> String {
        text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "es_EC"))
    }

    private static func safe(_ text: String) -> Bool {
        !text.unicodeScalars.contains {
            CharacterSet.controlCharacters.contains($0) || CharacterSet.newlines.contains($0) || $0.properties.generalCategory == .format
        }
    }

    init(file: CatalogProductCSV, snapshot: CatalogProductSnapshot) throws {
        guard snapshot.catalogDone, snapshot.unitsDone, let currentCurrency = snapshot.directory.currency else { throw CatalogProductFileError.incomplete }
        digest = file.digest
        baseCurrency = currentCurrency
        availableUnitCount = snapshot.units.count
        let existingSKU = Set(snapshot.items.compactMap { $0.sku }.map(Self.normalized))
        let names = Set(snapshot.items.flatMap { [Self.normalized($0.name), Self.normalized($0.localName)] })
        let activeUnits = Set(snapshot.units.map(\.code))
        let pairs = file.records.filter { $0.values.count == 5 }
        let skuCounts = Dictionary(grouping: pairs, by: { Self.normalized($0.values[0]) })
        let nameCounts = Dictionary(grouping: pairs, by: { Self.normalized($0.values[1]) })
        rows = file.records.map { record -> Row in
            let raw = record.values
            guard raw.count == 5 else {
                return Row(id: record.line, sku: nil, name: nil, unit: nil, price: nil, currency: nil, issues: [.columns])
            }
            let values = raw.map { $0.trimmingCharacters(in: .whitespaces) }
            let sku = values[0], name = values[1], code = values[2].lowercased(), currency = values[4]
            let skuKey = Self.normalized(sku), nameKey = Self.normalized(name)
            let goodSKU = Self.safe(raw[0]) && AdminCatalogQuantityWire.matches(sku, "^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$")
            let goodName = Self.safe(raw[1]) && !nameKey.isEmpty && name.unicodeScalars.count <= 256 &&
                !["=", "+", "-", "@"].contains(String(nameKey.prefix(1)))
            let goodUnit = Self.safe(raw[2]) && values[2].utf8.allSatisfy { $0 < 128 } && activeUnits.contains(code)
            let amount = Self.safe(raw[3]) ? AdminCatalogPriceWire.amount(values[3]) : nil
            let goodCurrency = Self.safe(raw[4]) && AdminCatalogQuantityWire.matches(currency, "^[A-Z]{3}$")
            var issues = [Issue]()
            if !goodSKU { issues.append(.sku) }
            if !goodName { issues.append(.name) }
            if !goodUnit { issues.append(.unit) }
            if amount == nil { issues.append(.amount) }
            if !goodCurrency { issues.append(.currency) }
            else if currency != currentCurrency { issues.append(.foreignCurrency) }
            if goodSKU, (skuCounts[skuKey]?.count ?? 0) > 1 { issues.append(.repeatedSKU) }
            if goodName, (nameCounts[nameKey]?.count ?? 0) > 1 { issues.append(.repeatedName) }
            if goodSKU, existingSKU.contains(skuKey) { issues.append(.knownSKU) }
            if goodName, names.contains(nameKey) { issues.append(.knownName) }
            return Row(id: record.line, sku: goodSKU ? sku : nil, name: goodName ? name : nil,
                       unit: goodUnit ? code : nil, price: amount, currency: goodCurrency ? currency : nil, issues: issues)
        }
    }
}
