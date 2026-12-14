//
//  AdminSupplierViews.swift
//  Nexo Admin
//
//  Created by José Ruiz on 29/7/26.
//
//  27R.N.2 — Supplier master list, detail, edit and status controls.
//

import SwiftUI

struct AdminSupplierListView: View {
    @StateObject private var viewModel: AdminSupplierViewModel
    @State private var showingCreate = false

    init(viewModel: AdminSupplierViewModel) {
        _viewModel = StateObject(wrappedValue: viewModel)
    }

    var body: some View {
        List {
            filterSection
            feedbackSection
            if viewModel.canCreate {
                NavigationLink {
                    AdminSupplierImportView(viewModel: viewModel)
                } label: {
                    Label("Import supplier CSV", systemImage: "square.and.arrow.down")
                }
            }
            supplierSection
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Proveedores")
        .searchable(text: $viewModel.query, prompt: viewModel.canViewSensitive ? "Nombre o identificación" : "Nombre del proveedor")
        .onSubmit(of: .search) { Task { await viewModel.refresh() } }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if viewModel.canCreate {
                    Button { showingCreate = true } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("Crear proveedor")
                }
            }
        }
        .sheet(isPresented: $showingCreate) {
            NavigationStack {
                AdminSupplierEditorView(viewModel: viewModel, supplier: nil)
            }
        }
        .task { await viewModel.loadIfNeeded() }
        .refreshable { await viewModel.refresh() }
    }

    private var filterSection: some View {
        Section("Filtros") {
            Picker("Estado", selection: $viewModel.statusFilter) {
                ForEach(AdminSupplierStatusFilter.allCases) { filter in
                    Text(filter.title).tag(filter)
                }
            }
            .onChange(of: viewModel.statusFilter) { _, _ in
                Task { await viewModel.refresh() }
            }

            TextField("Categoría", text: $viewModel.category)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .onSubmit { Task { await viewModel.refresh() } }

            if viewModel.hasActiveFilters {
                Button("Limpiar filtros") {
                    Task { await viewModel.clearFilters() }
                }
            }
        }
    }

    @ViewBuilder
    private var feedbackSection: some View {
        if let error = viewModel.errorMessage {
            Section {
                NexoAdminUXInlineMessage(
                    title: "No se pudo completar la operación",
                    message: error,
                    tone: .danger
                )
            }
        } else if let success = viewModel.successMessage {
            Section {
                NexoAdminUXInlineMessage(
                    title: "Proveedor actualizado",
                    message: success,
                    tone: .success
                )
            }
        }
    }

    @ViewBuilder
    private var supplierSection: some View {
        Section("Resultados") {
            if viewModel.isLoading && viewModel.suppliers.isEmpty {
                HStack {
                    Spacer()
                    ProgressView("Cargando proveedores…")
                    Spacer()
                }
            } else if viewModel.suppliers.isEmpty {
                EmptyStateView(
                    systemImage: "building.2",
                    title: "Sin proveedores",
                    message: viewModel.hasActiveFilters
                        ? "Prueba con otro nombre, estado o categoría."
                        : "Aún no hay proveedores registrados en esta organización."
                )
            } else {
                ForEach(viewModel.suppliers) { supplier in
                    NavigationLink {
                        AdminSupplierDetailView(viewModel: viewModel, supplierId: supplier.id)
                    } label: {
                        AdminSupplierRow(supplier: supplier)
                    }
                    .task { await viewModel.loadMoreIfNeeded(current: supplier) }
                }

                if viewModel.isLoadingMore {
                    HStack {
                        Spacer()
                        ProgressView("Cargando más…")
                        Spacer()
                    }
                } else if viewModel.hasMore {
                    Button("Cargar más") { Task { await viewModel.loadNextPage() } }
                        .frame(maxWidth: .infinity)
                }
            }
        }
    }
}

private struct AdminSupplierRow: View {
    let supplier: AdminSupplier

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline) {
                Text(supplier.displayName)
                    .font(.headline)
                Spacer(minLength: 8)
                NexoAdminUXStatusBadge(
                    title: supplier.status.title,
                    systemImage: supplier.status.systemImage,
                    tint: supplier.status.tint
                )
            }

            if let secondaryName = supplier.secondaryName {
                Text(secondaryName)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 10) {
                Label(supplier.paymentTerms.title, systemImage: "calendar.badge.clock")
                if !supplier.categories.isEmpty {
                    Label(supplier.categories.joined(separator: ", "), systemImage: "tag")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
        .padding(.vertical, 4)
    }
}

struct AdminSupplierDetailView: View {
    @ObservedObject var viewModel: AdminSupplierViewModel
    let supplierId: String

    @State private var linkedSupplier: String?
    @State private var editingSupplier: AdminSupplier?
    @State private var termsSupplier: AdminSupplier?
    @State private var statusSupplier: AdminSupplier?

    var body: some View {
        Group {
            if let supplier = viewModel.detail, supplier.id == supplierId {
                supplierList(supplier)
            } else if let message = viewModel.detailError {
                VStack(spacing: 12) {
                    Text(message)
                    Button("Reintentar") { Task { await viewModel.loadDetail(id: supplierId) } }
                }
                .padding()
            } else {
                ProgressView("Cargando ficha…")
            }
        }
        .task(id: supplierId) { await viewModel.loadDetail(id: supplierId) }
        .navigationTitle(viewModel.detail.flatMap { $0.id == supplierId ? $0.displayName : nil } ?? "Proveedor")
        .sheet(item: $editingSupplier) { supplier in
            NavigationStack { AdminSupplierEditorView(viewModel: viewModel, supplier: supplier) }
        }
        .sheet(item: $termsSupplier) { supplier in
            NavigationStack { AdminSupplierTermsView(viewModel: viewModel, supplier: supplier) }
        }
        .sheet(item: $statusSupplier) { supplier in
            NavigationStack { AdminSupplierStatusView(viewModel: viewModel, supplier: supplier) }
                .presentationDetents([.medium, .large])
        }
    }

    private func supplierList(_ supplier: AdminSupplier) -> some View {
        List {
            if let message = viewModel.errorMessage, message == SupplierEditError.stale.errorDescription {
                Section { NexoAdminUXInlineMessage(title: "Revisa la ficha actual", message: message, tone: .danger) }
            }
            Section("Identidad") {
                LabeledContent("Razón social", value: supplier.legalName)
                if let tradeName = supplier.tradeName {
                    LabeledContent("Nombre comercial", value: tradeName)
                }
                LabeledContent("Estado", value: supplier.status.title)
                LabeledContent("Moneda", value: supplier.defaultCurrency)
                if let type = supplier.identificationType {
                    LabeledContent("Tipo de identificación", value: type.title)
                }
                if let number = supplier.identificationNumber {
                    LabeledContent("Identificación", value: number)
                        .textSelection(.enabled)
                }
            }

            Section("Condiciones de pago") {
                LabeledContent("Condición", value: supplier.paymentTerms.title)
                if viewModel.canChangeTerms && linkedSupplier != supplier.id {
                    Button("Cambiar condiciones de pago") {
                        viewModel.beginTermsChange()
                        termsSupplier = supplier
                    }
                }
                if let notes = supplier.paymentTerms.notes {
                    Text(notes).foregroundStyle(.secondary)
                }
            }

            if supplier.sensitiveFieldsAvailable {
                Section("Contacto y ubicación") {
                    optionalContent("Correo", supplier.email)
                    optionalContent("Teléfono", supplier.phone)
                    optionalContent("Dirección", supplier.address)
                    optionalContent("Notas", supplier.notes)
                }

                if let contacts = supplier.contacts, !contacts.isEmpty {
                    Section("Contactos") {
                        ForEach(contacts) { contact in
                            VStack(alignment: .leading, spacing: 5) {
                                HStack {
                                    Text(contact.name).font(.headline)
                                    if contact.isPrimary {
                                        Text("Principal")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(.blue)
                                    }
                                }
                                if let role = contact.role { Text(role).font(.subheadline) }
                                if let email = contact.email { Text(email).font(.caption).foregroundStyle(.secondary) }
                                if let phone = contact.phone { Text(phone).font(.caption).foregroundStyle(.secondary) }
                            }
                            .padding(.vertical, 3)
                        }
                    }
                }
            } else {
                Section {
                    NexoAdminUXInlineMessage(
                        title: "Datos sensibles protegidos",
                        message: "El backend ocultó identificación, contacto, dirección y notas. Se requiere suppliers.sensitive_view.",
                        tone: .warning
                    )
                }
            }

            if !supplier.categories.isEmpty {
                Section("Categorías") {
                    Text(supplier.categories.joined(separator: ", "))
                }
            }

            SupplierLinkSection(viewModel: viewModel, supplier: supplier, linkedSupplier: $linkedSupplier)
                .id(supplier.id)
            Section("Posibles duplicados") {
                NavigationLink {
                    AdminSupplierMatchesView(viewModel: viewModel, supplier: supplier)
                } label: {
                    Label("Revisar coincidencias", systemImage: "person.2.magnifyingglass")
                }
            }
            Section("Auditoría y concurrencia") {
                LabeledContent("Versión", value: String(supplier.version))
                LabeledContent("Creado", value: supplier.createdAt)
                LabeledContent("Creado por", value: supplier.createdBy)
                LabeledContent("Actualizado", value: supplier.updatedAt)
                LabeledContent("Actualizado por", value: supplier.updatedBy)
            }

            if linkedSupplier != supplier.id && (viewModel.canUpdate || viewModel.canManageStatus) {
                Section("Acciones") {
                    if viewModel.canUpdate && supplier.sensitiveFieldsAvailable {
                        Button("Editar proveedor") { editingSupplier = supplier }
                    }
                    if viewModel.canManageStatus {
                        Button("Cambiar estado") { viewModel.beginStatusChange(); statusSupplier = supplier }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func optionalContent(_ label: String, _ value: String?) -> some View {
        if let value = value?.trimmedOrNil {
            LabeledContent(label, value: value)
        }
    }
}

struct AdminSupplierEditorView: View {
    @ObservedObject var viewModel: AdminSupplierViewModel
    let supplier: AdminSupplier?
    @Environment(\.dismiss) private var dismiss

    @State private var legalName: String
    @State private var tradeName: String
    @State private var identificationType: String
    @State private var identificationNumber: String
    @State private var email: String
    @State private var phone: String
    @State private var address: String
    @State private var categories: String
    @State private var paymentMode: AdminSupplierPaymentTermsMode
    @State private var netDays: Int
    @State private var paymentLabel: String
    @State private var paymentNotes: String
    @State private var notes: String
    @State private var contacts: [AdminSupplierContactInput]
    @State private var idempotencyKey: String
    @State private var editReason = ""

    init(viewModel: AdminSupplierViewModel, supplier: AdminSupplier?) {
        self.viewModel = viewModel
        self.supplier = supplier
        _legalName = State(initialValue: supplier?.legalName ?? "")
        _tradeName = State(initialValue: supplier?.tradeName ?? "")
        _identificationType = State(initialValue: supplier?.identificationType?.rawValue ?? "NONE")
        _identificationNumber = State(initialValue: supplier?.identificationNumber ?? "")
        _email = State(initialValue: supplier?.email ?? "")
        _phone = State(initialValue: supplier?.phone ?? "")
        _address = State(initialValue: supplier?.address ?? "")
        _categories = State(initialValue: supplier?.categories.joined(separator: ", ") ?? "")
        _paymentMode = State(initialValue: supplier?.paymentTerms.mode ?? .immediate)
        _netDays = State(initialValue: supplier?.paymentTerms.netDays ?? 30)
        _paymentLabel = State(initialValue: supplier?.paymentTerms.label ?? "")
        _paymentNotes = State(initialValue: supplier?.paymentTerms.notes ?? "")
        _notes = State(initialValue: supplier?.notes ?? "")
        _contacts = State(initialValue: supplier?.contacts?.map {
            AdminSupplierContactInput(
                serverId: $0.id,
                name: $0.name,
                role: $0.role ?? "",
                email: $0.email ?? "",
                phone: $0.phone ?? "",
                isPrimary: $0.isPrimary,
                notes: $0.notes ?? ""
            )
        } ?? [])
        _idempotencyKey = State(initialValue: UUID().uuidString.lowercased())
    }

    var body: some View {
        Form {
            if supplier != nil && !viewModel.canViewSensitive {
                Section {
                    NexoAdminUXInlineMessage(
                        title: "Edición sensible no disponible",
                        message: "Sin suppliers.sensitive_view no es seguro editar: los campos ocultos podrían borrarse. Solicita ese permiso y vuelve a cargar.",
                        tone: .danger
                    )
                }
            }

            Section("Identidad") {
                TextField("Razón social", text: $legalName)
                TextField("Nombre comercial", text: $tradeName)
                if let supplier {
                    LabeledContent("Identificación", value: supplier.identificationNumber ?? "Sin identificación")
                    Text("Este cambio conserva la identificación, la moneda, las condiciones de pago y los documentos anteriores.")
                        .font(.footnote).foregroundStyle(.secondary)
                } else {
                    Picker("Tipo de identificación", selection: $identificationType) {
                        Text("Sin identificación").tag("NONE")
                        ForEach(AdminSupplierIdentificationType.allCases) { type in
                            Text(type.title).tag(type.rawValue)
                        }
                    }
                    if identificationType != "NONE" {
                        TextField("Número de identificación", text: $identificationNumber)
                            .textInputAutocapitalization(.characters)
                            .autocorrectionDisabled()
                    }
                }
            }

            Section("Contacto y ubicación") {
                TextField("Correo", text: $email)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.emailAddress)
                TextField("Teléfono", text: $phone)
                    .keyboardType(.phonePad)
                TextField("Dirección", text: $address, axis: .vertical)
                    .lineLimit(2...4)
            }

            Section("Clasificación") {
                if let supplier, !supplier.categories.isEmpty {
                    Text("Añade categorías sin retirar las existentes.").font(.footnote).foregroundStyle(.secondary)
                }
                TextField("Categorías separadas por coma", text: $categories, axis: .vertical)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }

            Section("Condiciones de pago") {
                if let supplier {
                    LabeledContent("Condición", value: supplier.paymentTerms.title)
                } else {
                    Picker("Modalidad", selection: $paymentMode) {
                        ForEach(AdminSupplierPaymentTermsMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    if paymentMode == .netDays {
                        Stepper("Días de crédito: \(netDays)", value: $netDays, in: 1...365)
                    }
                    if paymentMode == .custom {
                        TextField("Descripción de la condición", text: $paymentLabel)
                    }
                }
                TextField("Notas de pago", text: $paymentNotes, axis: .vertical)
                    .lineLimit(2...4)
            }

            Section("Contactos") {
                ForEach($contacts) { $contact in
                    VStack(alignment: .leading, spacing: 10) {
                        TextField("Nombre", text: $contact.name)
                        TextField("Cargo", text: $contact.role)
                        TextField("Correo", text: $contact.email)
                            .textInputAutocapitalization(.never)
                            .keyboardType(.emailAddress)
                        TextField("Teléfono", text: $contact.phone)
                            .keyboardType(.phonePad)
                        Toggle("Contacto principal", isOn: $contact.isPrimary)
                            .onChange(of: contact.isPrimary) { _, isPrimary in
                                if isPrimary { makePrimary(contact.localId) }
                            }
                        TextField("Notas", text: $contact.notes, axis: .vertical)
                            .lineLimit(1...3)
                        if contact.serverId == nil {
                            Button("Quitar contacto nuevo", role: .destructive) {
                                contacts.removeAll(where: { $0.localId == contact.localId })
                            }
                        }
                    }
                    .padding(.vertical, 5)
                }

                Button {
                    contacts.append(AdminSupplierContactInput())
                } label: {
                    Label("Añadir contacto", systemImage: "person.badge.plus")
                }
            }

            Section("Notas internas") {
                TextField("Notas", text: $notes, axis: .vertical)
                    .lineLimit(2...5)
            }

            if supplier != nil {
                Section("Motivo de la edición") {
                    TextField("Motivo", text: $editReason, axis: .vertical).lineLimit(2...4)
                    Text("Este motivo se guardará en la auditoría. Evita datos personales.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if let review = viewModel.profileReview {
                    Section("Revisión de la ficha") {
                        LabeledContent("Versión revisada", value: String(review.expectedVersion))
                        if let supplier {
                            LabeledContent("Moneda conservada", value: supplier.defaultCurrency)
                            LabeledContent("Condición conservada", value: supplier.paymentTerms.title)
                            Text("Si la ficha cambia en Business, vuelve a revisar los datos antes de guardar.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        LabeledContent("Razón social anterior", value: review.previousLegalName)
                        LabeledContent("Razón social propuesta", value: review.legalName)
                        Text(review.labels.joined(separator: " · "))
                        if review.matchCount > 0 {
                            Text("Otros proveedores con el mismo nombre (\(review.matchCount))").font(.headline)
                            ForEach(review.matches) { match in LabeledContent(match.name, value: match.id) }
                            Text("Comprueba que estos proveedores son distintos. Se conservarán todas las fichas.")
                        }
                        Button("Volver a editar") { viewModel.discardProfileReview() }
                    }
                }
            }

            if supplier == nil, let review = viewModel.nameReview {
                Section("Coincidencias por nombre") {
                    Text("Proveedores con el mismo nombre: \(review.matchCount).")
                    ForEach(review.matches) { match in Text(match.name) }
                    Button("Crear como proveedor distinto") { Task { await save(confirmingName: true) } }
                        .disabled(viewModel.isSaving)
                    Button("Volver al directorio") { dismiss() }
                }
            }

            if let error = viewModel.errorMessage {
                Section {
                    NexoAdminUXInlineMessage(
                        title: "No se pudo guardar",
                        message: error,
                        tone: .danger
                    )
                }
            }

            Section {
                Button {
                    Task { await save() }
                } label: {
                    HStack {
                        Spacer()
                        if viewModel.isSaving { ProgressView().padding(.trailing, 6) }
                        Text(saveTitle)
                            .fontWeight(.semibold)
                        Spacer()
                    }
                }
                .disabled(viewModel.isSaving || (supplier != nil && (!viewModel.canUpdate ||
                    supplier != viewModel.detail || editReason.trimmedOrNil == nil)))
            }
        }
        .navigationTitle(supplier == nil ? "Nuevo proveedor" : "Editar proveedor")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancelar") { dismiss() }.disabled(viewModel.isSaving)
            }
        }
        .onAppear {
            if supplier == nil { viewModel.beginRegistration() } else { viewModel.beginProfileChange() }
        }
        .onDisappear { if supplier != nil { viewModel.endProfileChange() } }
        .onChange(of: draft) { _, _ in
            if supplier == nil { viewModel.discardRegistrationReview() } else { viewModel.discardProfileReview() }
        }
        .onChange(of: editReason) { _, _ in viewModel.discardProfileReview() }
        .onChange(of: viewModel.detail) { _, current in
            if let supplier, current != supplier && !viewModel.isSaving { dismiss() }
        }
        .onChange(of: viewModel.isSaving) { _, saving in
            if let supplier, !saving && viewModel.detail != supplier { dismiss() }
        }
        .interactiveDismissDisabled(viewModel.isSaving)
    }

    private func makePrimary(_ id: UUID) {
        for index in contacts.indices {
            contacts[index].isPrimary = contacts[index].localId == id
        }
    }

    private var draft: AdminSupplierWriteInput {
        let parsedCategories = categories
            .components(separatedBy: CharacterSet(charactersIn: ",\n"))
            .compactMap(\.trimmedOrNil)

        return AdminSupplierWriteInput(
            legalName: legalName,
            tradeName: tradeName,
            identificationType: AdminSupplierIdentificationType(rawValue: identificationType),
            identificationNumber: identificationType == "NONE" ? "" : identificationNumber,
            email: email,
            phone: phone,
            address: address,
            categories: parsedCategories,
            contacts: contacts,
            paymentTermsMode: paymentMode,
            netDays: paymentMode == .netDays ? netDays : nil,
            paymentTermsLabel: paymentLabel,
            paymentTermsNotes: paymentNotes,
            notes: notes,
            expectedVersion: supplier?.version,
            idempotencyKey: idempotencyKey
        )

    }

    private var saveTitle: String {
        guard supplier != nil else { return "Crear proveedor" }
        guard let review = viewModel.profileReview else { return "Revisar cambios" }
        return review.matchCount == 0 ? "Confirmar cambios" : "Son proveedores distintos. Confirmar cambios"
    }

    private func save(confirmingName: Bool = false) async {
        let input = draft
        let saved: Bool
        if let supplier {
            guard viewModel.profileReview != nil else {
                await viewModel.reviewProfile(supplier, input: input, reason: editReason)
                return
            }
            saved = await viewModel.confirmProfile(supplier, input: input, reason: editReason)
        } else {
            saved = await viewModel.create(input, confirmingName: confirmingName)
        }
        if saved { dismiss() }
    }
}

struct AdminSupplierStatusView: View {
    @ObservedObject var viewModel: AdminSupplierViewModel
    let supplier: AdminSupplier
    @Environment(\.dismiss) private var dismiss

    @State private var status: AdminSupplierStatus
    @State private var reason = ""
    @State private var review: AdminSupplierStatusReview?
    @State private var idempotencyKey = UUID().uuidString.lowercased()

    init(viewModel: AdminSupplierViewModel, supplier: AdminSupplier) {
        self.viewModel = viewModel
        self.supplier = supplier
        _status = State(initialValue: supplier.status == .active ? .inactive : .active)
    }

    var body: some View {
        Form {
            Section("Estado actual") {
                LabeledContent("Proveedor", value: supplier.displayName)
                LabeledContent("Estado", value: supplier.status.title)
                LabeledContent("Versión", value: String(supplier.version))
            }

            Section("Nuevo estado") {
                Picker("Estado", selection: $status) {
                    ForEach(AdminSupplierStatus.allCases.filter { $0 != supplier.status }) { value in
                        Text(value.title).tag(value)
                    }
                }
                TextField("Motivo obligatorio", text: $reason, axis: .vertical)
                    .lineLimit(2...4)
            }
            .disabled(viewModel.isSaving || review != nil)
            if let review, let from = AdminSupplierStatus(rawValue: review.previousStatus), let to = AdminSupplierStatus(rawValue: review.status) {
                Section("Revisión") {
                    LabeledContent("De", value: from.title)
                    LabeledContent("A", value: to.title)
                    Text(to == .active ? "Se podrán crear nuevas órdenes de compra para este proveedor." : "Las nuevas órdenes de compra para este proveedor quedarán bloqueadas. Las órdenes anteriores conservan su historial.")
                    Button("Modificar cambio") { self.review = nil; idempotencyKey = UUID().uuidString.lowercased() }
                        .disabled(viewModel.isSaving)
                }
            }

            if let error = viewModel.errorMessage {
                Section {
                    NexoAdminUXInlineMessage(
                        title: "No se pudo cambiar el estado",
                        message: error,
                        tone: .danger
                    )
                }
            }

            Section {
                Button {
                    Task { await reviewOrConfirm() }
                } label: {
                    HStack {
                        Spacer()
                        if viewModel.isSaving { ProgressView().padding(.trailing, 6) }
                        Text(review == nil ? "Revisar cambio" : "Confirmar cambio").fontWeight(.semibold)
                        Spacer()
                    }
                }
                .disabled(viewModel.isSaving || reason.trimmedOrNil == nil || reason.utf16.count > 1000)
            }
        }
        .navigationTitle("Cambiar estado")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancelar") { dismiss() }.disabled(viewModel.isSaving)
            }
        }
        .interactiveDismissDisabled(viewModel.isSaving)
    }

    private func reviewOrConfirm() async {
        let draft = AdminSupplierStatusInput(status: status, reason: reason, expectedVersion: supplier.version, idempotencyKey: idempotencyKey)
        if review == nil {
            review = await viewModel.previewStatus(id: supplier.id, input: draft)
        } else if await viewModel.changeStatus(id: supplier.id, input: draft) {
            dismiss()
        }
    }
}

private extension AdminSupplierStatus {
    var tint: Color {
        switch self {
        case .active: return .green
        case .inactive: return .orange
        case .blocked: return .red
        }
    }
}

private struct AdminSupplierTermsView: View {
    @ObservedObject var viewModel: AdminSupplierViewModel
    let supplier: AdminSupplier
    @Environment(\.dismiss) private var dismiss
    @State private var mode: AdminSupplierPaymentTermsMode
    @State private var days: Int
    @State private var label: String
    @State private var reason = ""

    init(viewModel: AdminSupplierViewModel, supplier: AdminSupplier) {
        self.viewModel = viewModel
        self.supplier = supplier
        _mode = State(initialValue: supplier.paymentTerms.mode)
        _days = State(initialValue: supplier.paymentTerms.netDays.flatMap { (1...365).contains($0) ? $0 : nil } ?? 30)
        _label = State(initialValue: supplier.paymentTerms.label ?? "")
    }

    private var current: AdminSupplier { viewModel.detail.flatMap { $0.id == supplier.id ? $0 : nil } ?? supplier }

    private var draft: AdminSupplierTermsDraft {
        let terms = AdminOrderTerms(mode: mode, netDays: mode == .immediate ? 0 : (mode == .netDays ? days : nil),
                                    label: mode == .custom ? label.trimmedOrNil : nil)
        return .init(terms: terms, reason: reason.trimmingCharacters(in: .whitespacesAndNewlines), expectedVersion: current.version)
    }

    var body: some View {
        Form {
            Section {
                LabeledContent("Proveedor", value: current.displayName)
                LabeledContent("Condición vigente", value: current.paymentTerms.title)
            }
            if let review = viewModel.termsReview {
                Section("Revisar cambio") {
                    LabeledContent("Condición anterior", value: review.previousTerms.title)
                    LabeledContent("Condición nueva", value: review.terms.title)
                    LabeledContent("Motivo", value: reason)
                    Text("Las nuevas órdenes usarán esta condición. Las órdenes y cuentas por pagar anteriores conservan sus importes y vencimientos.")
                    Button("Modificar propuesta") { viewModel.discardTermsReview() }
                }
            } else {
                Section("Nueva condición") {
                    Picker("Modalidad", selection: $mode) {
                        ForEach(AdminSupplierPaymentTermsMode.allCases) { Text($0.title).tag($0) }
                    }
                    if mode == .netDays { Stepper("Días de crédito: \(days)", value: $days, in: 1...365) }
                    if mode == .custom { TextField("Condición acordada", text: $label) }
                    TextField("Motivo del cambio", text: $reason, axis: .vertical).lineLimit(2...4)
                }
            }
            if let error = viewModel.errorMessage {
                Section { NexoAdminUXInlineMessage(title: "Condiciones de pago", message: error, tone: .danger) }
            }
            Section {
                Button(viewModel.termsReview == nil ? "Revisar cambio" : "Confirmar condiciones") {
                    Task {
                        if viewModel.termsReview == nil { await viewModel.reviewTerms(id: supplier.id, draft: draft) }
                        else if await viewModel.confirmTerms(id: supplier.id) { dismiss() }
                    }
                }
                .disabled(!draft.terms.validDraft || draft.reason.isEmpty || draft.reason.utf16.count > 1000)
                if viewModel.isSaving { ProgressView() }
            }
        }
        .disabled(viewModel.isSaving)
        .navigationTitle("Condiciones de pago")
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cerrar") { dismiss() }.disabled(viewModel.isSaving) } }
        .interactiveDismissDisabled(viewModel.isSaving)
    }
}
