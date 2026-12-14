import Foundation

enum SupplierEditError: LocalizedError, Equatable {
    case invalid, locked, stale, shared, contacts, categories, unchanged, receipt

    var errorDescription: String? {
        switch self {
        case .invalid: return "Revisa los datos del proveedor e indica el motivo del cambio."
        case .locked: return "La edición requiere la ficha completa y una revisión vigente."
        case .stale: return "La ficha o las coincidencias cambiaron. Abre de nuevo el proveedor y revisa los datos."
        case .shared: return "Este proveedor comparte su identidad con un cliente. Revisa el registro compartido antes de cambiar su nombre, teléfono o correo."
        case .contacts: return "Conserva los contactos existentes. Si hay varios teléfonos o correos vigentes, revisa la ficha compartida."
        case .categories: return "Puedes añadir categorías. Conserva las que ya tiene el proveedor."
        case .unchanged: return "No hay cambios en la ficha."
        case .receipt: return "No se pudo comprobar el resultado. Consulta la ficha antes de repetir el cambio."
        }
    }
}

struct SupplierEditApproval: Equatable, Sendable {
    let original: AdminSupplier
    let reason: String
    let origin: APICommandContext
    let token: String
    let key: String
}

struct AdminSupplierProfileDraft: Encodable, Sendable, Equatable {
    let original: AdminSupplier
    let input: AdminSupplierWriteInput
    let reason: String
    let reviewToken: String?
    var id: String { original.id }
    var version: Int64 { original.version }

    init(_ row: AdminSupplier, _ input: AdminSupplierWriteInput, reason: String, reviewToken: String? = nil) throws {
        guard row.sensitiveFieldsAvailable, input.expectedVersion == row.version,
              row.version > 0, row.version < Int64.max, input.importSource == nil,
              row.defaultCurrency.range(of: #"^[A-Z]{3}\z"#, options: .regularExpression) != nil,
              row.identificationType == input.identificationType, row.identificationNumber == input.identificationNumber.trimmedOrNil,
              row.paymentTerms.mode == input.paymentTermsMode,
              (input.paymentTermsMode != .netDays || input.netDays == row.paymentTerms.netDays),
              (input.paymentTermsMode != .custom || input.paymentTermsLabel.trimmedOrNil == row.paymentTerms.label)
        else { throw SupplierEditError.locked }
        guard let reason = reason.trimmedOrNil, reason.utf16.count <= 1000, input.legalName.trimmedOrNil != nil,
              input.legalName.utf16.count <= 256, input.tradeName.utf16.count <= 256,
              input.contacts.count <= 200, input.contacts.allSatisfy({ $0.name.trimmedOrNil != nil }),
              input.contacts.filter(\.isPrimary).count <= 1 else { throw SupplierEditError.invalid }
        let dto = input.toDTO()
        let existing = (row.contacts ?? []).map(\.id).sorted()
        guard dto.contacts.compactMap(\.id).sorted() == existing, Set(existing).count == existing.count,
              row.email == nil || dto.email != nil, row.phone == nil || dto.phone != nil
        else { throw SupplierEditError.contacts }
        guard Set(row.categories).isSubset(of: Set(dto.categories)) else { throw SupplierEditError.categories }
        self.original = row
        self.input = input
        self.reason = reason
        self.reviewToken = reviewToken
        guard !changes(from: row, allowNewIDs: false).isEmpty else { throw SupplierEditError.unchanged }
    }

    private enum Body: String, CodingKey { case expectedVersion, reason, profile, reviewToken }
    private enum Profile: String, CodingKey {
        case legalName, tradeName, email, phone, address, categories, paymentTermsNotes, notes, contacts
    }
    private enum Contact: String, CodingKey { case id, name, role, email, phone, isPrimary, notes }

    // Explicit nulls distinguish cleared values from missing or masked fields.
    func encode(to encoder: Encoder) throws {
        var body = encoder.container(keyedBy: Body.self)
        try body.encode(version, forKey: .expectedVersion)
        try body.encode(reason, forKey: .reason)
        try body.encodeIfPresent(reviewToken, forKey: .reviewToken)
        let dto = input.toDTO()
        var profile = body.nestedContainer(keyedBy: Profile.self, forKey: .profile)
        try profile.encode(dto.legalName, forKey: .legalName)
        try profile.encode(dto.tradeName, forKey: .tradeName)
        try profile.encode(dto.email, forKey: .email)
        try profile.encode(dto.phone, forKey: .phone)
        try profile.encode(dto.address, forKey: .address)
        try profile.encode(dto.categories, forKey: .categories)
        try profile.encode(dto.notes, forKey: .notes)
        try profile.encode(dto.paymentTerms.notes, forKey: .paymentTermsNotes)
        var contacts = profile.nestedUnkeyedContainer(forKey: .contacts)
        for person in dto.contacts {
            var row = contacts.nestedContainer(keyedBy: Contact.self)
            try row.encode(person.id, forKey: .id)
            try row.encode(person.name, forKey: .name)
            try row.encode(person.role, forKey: .role)
            try row.encode(person.email, forKey: .email)
            try row.encode(person.phone, forKey: .phone)
            try row.encode(person.isPrimary, forKey: .isPrimary)
            try row.encode(person.notes, forKey: .notes)
        }
    }

    private func contactsMatch(_ row: AdminSupplier, allowNewIDs: Bool) -> Bool {
        let entries = input.toDTO().contacts
        let old = Set((original.contacts ?? []).map(\.id))
        guard var unmatched = row.contacts, entries.count == unmatched.count,
              Set(unmatched.map(\.id)).count == entries.count else { return false }
        for requested in entries {
            guard let index = unmatched.firstIndex(where: { saved in
                let identity = requested.id.map { $0 == saved.id }
                    ?? (allowNewIDs && saved.id.hasPrefix("scon_") && !old.contains(saved.id))
                return identity && requested.name == saved.name && requested.role == saved.role &&
                    requested.email == saved.email && requested.phone == saved.phone &&
                    requested.isPrimary == saved.isPrimary && requested.notes == saved.notes
            }) else { return false }
            unmatched.remove(at: index)
        }
        return unmatched.isEmpty
    }

    func changes(from row: AdminSupplier, allowNewIDs: Bool) -> Set<String> {
        let dto = input.toDTO()
        var keys = Set<String>()
        if dto.legalName != row.legalName { keys.insert("legalName") }
        if dto.tradeName != row.tradeName { keys.insert("tradeName") }
        if dto.email != row.email { keys.insert("email") }
        if dto.phone != row.phone { keys.insert("phone") }
        if dto.address != row.address { keys.insert("address") }
        if dto.notes != row.notes { keys.insert("notes") }
        if dto.paymentTerms.notes != row.paymentTerms.notes { keys.insert("paymentTermsNotes") }
        if dto.categories != row.categories.sorted() { keys.insert("categories") }
        if !contactsMatch(row, allowNewIDs: allowNewIDs) { keys.insert("contacts") }
        return keys
    }

    func verify(_ result: AdminSupplierMutationResult) throws {
        let row = result.supplier
        guard result.requestId.flatMap(UUID.init(uuidString:)) != nil, let replay = result.idempotencyReplayed,
              row.id == id, row.version > version, row.sensitiveFieldsAvailable,
              row.defaultCurrency == original.defaultCurrency, row.identificationType == original.identificationType,
              row.identificationNumber == original.identificationNumber,
              Set(original.categories).isSubset(of: Set(row.categories)),
              Set((original.contacts ?? []).map(\.id)).isSubset(of: Set((row.contacts ?? []).map(\.id)))
        else { throw SupplierEditError.receipt }
        if row.version > version + 1, replay { return }
        guard row.version == version + 1, row.status == original.status,
              row.paymentTerms.mode == original.paymentTerms.mode, row.paymentTerms.netDays == original.paymentTerms.netDays,
              row.paymentTerms.label == original.paymentTerms.label, changes(from: row, allowNewIDs: true).isEmpty
        else { throw SupplierEditError.receipt }
    }
}

struct AdminSupplierProfileReview: Decodable, Equatable, Sendable {
    let supplierId: String
    let expectedVersion: Int64
    let changedFields: [String]
    let previousLegalName: String
    let legalName: String
    let tradeName: String?
    let matchCount: Int
    let matches: [AdminSupplierRegistrationReview.Match]
    let reviewToken: String

    func verify(_ draft: AdminSupplierProfileDraft) throws {
        let dto = draft.input.toDTO()
        guard supplierId == draft.id, expectedVersion == draft.version,
              previousLegalName == draft.original.legalName, legalName == dto.legalName, tradeName == dto.tradeName,
              !changedFields.isEmpty, changedFields.count == Set(changedFields).count,
              Set(changedFields) == draft.changes(from: draft.original, allowNewIDs: false),
              reviewToken.utf8.count == 64, reviewToken.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil,
              matchCount >= 0, matches.count == min(5, matchCount),
              Set(matches.map(\.id)).count == matches.count,
              matches.allSatisfy({ $0.id.hasPrefix("sup_") && $0.id != supplierId && $0.name.trimmedOrNil != nil })
        else { throw SupplierEditError.receipt }
    }

    var labels: [String] {
        let names = ["legalName":"Razón social", "tradeName":"Nombre comercial", "address":"Dirección",
                     "email":"Correo", "phone":"Teléfono", "notes":"Notas internas", "paymentTermsNotes":"Notas de pago",
                     "categories":"Categorías", "contacts":"Contactos"]
        return changedFields.compactMap { names[$0] }
    }
}
