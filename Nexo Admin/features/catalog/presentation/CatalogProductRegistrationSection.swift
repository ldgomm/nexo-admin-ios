import SwiftUI

struct CatalogProductRegistrationSection: View {
    let repository: any AdminProductImportRepository
    let input: CatalogProductRegistrationModel.Input
    let export: (Data) -> Void
    @ObservedObject var model: CatalogProductRegistrationModel
    @ObservedObject var reversal: CatalogProductReversalModel
    @State private var confirm = false
    @State private var task: Task<Void, Never>?
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Section("Registro de productos") {
            if let receipt = model.result, receipt.state == .registered {
                Label("Registro original verificado", systemImage: "checkmark.seal.fill").foregroundStyle(.green)
                Text("Se crearon \(receipt.rows.count) borradores privados. La importación no publica productos ni cambia existencias.")
                LabeledContent("Sucursal", value: model.options?.branches.first { $0.id == receipt.branchId }?.name ?? receipt.branchId)
                LabeledContent("Perfil fiscal", value: model.options?.taxProfiles.first { $0.id == receipt.taxProfileId }?.name ?? receipt.taxProfileId)
                DisclosureGroup("Recibo y líneas de origen") {
                    Text("Lote \(receipt.batchId)").textSelection(.enabled)
                    Text("Revisión \(receipt.revisionId ?? "")").textSelection(.enabled)
                    Text("Auditoría \(receipt.auditId ?? "")").textSelection(.enabled)
                    ForEach(receipt.rows) { row in
                        LabeledContent("Línea \(row.line)", value: row.itemId ?? "")
                    }
                }.font(.caption.monospaced()).privacySensitive()
            } else if let options = model.options {
                if options.canRegister {
                    if input.review.flagged.isEmpty {
                        if options.branches.isEmpty || options.taxProfiles.isEmpty {
                            if options.branches.isEmpty {
                                Text("No hay una sucursal vigente para este registro.")
                            }
                            if options.taxProfiles.isEmpty {
                                Text("No hay un perfil fiscal elegible. Revisa el perfil habilitado, la tarifa y el estado del paquete fiscal del país. Un paquete pendiente de revisión impide el registro.")
                            }
                        } else {
                            targetPickers(options)
                            if let result = model.result, result.state == .ready {
                                Label("El servidor validó las \(result.rows.count) filas.", systemImage: "checkmark.circle")
                                Text("Confirma en los próximos cinco minutos. Se crearán borradores privados sin movimientos de inventario.")
                                    .font(.footnote)
                                Button(model.uncertain ? "Reintentar la misma confirmación" : "Registrar borradores…") { confirm = true }
                                    .buttonStyle(.borderedProminent)
                            } else {
                                Text("Al validar, se enviará el archivo a Nexo. Solo al confirmar se guardarán el original y la procedencia de cada producto.")
                                    .font(.footnote).foregroundStyle(.secondary)
                                Button("Validar archivo en el servidor") { perform(.preview) }
                                    .disabled(model.branch.isEmpty || model.profile.isEmpty)
                            }
                            if let result = model.result, result.state == .blocked {
                                Label("Corrige las alertas del servidor antes de continuar.", systemImage: "exclamationmark.triangle")
                                ForEach(result.rows.filter { !$0.issues.isEmpty }) { row in
                                    Text("Línea \(row.line)").font(.headline)
                                    ForEach(row.issues, id: \.self) { code in
                                        if let issue = CatalogProductReview.Issue(rawValue: code) { Text(issue.advice) }
                                    }
                                }
                                Button("Guardar alertas del servidor") { export(result.alertReport) }
                            }
                        }
                    } else {
                        Text("Resuelve todas las alertas antes de importar. Si ya se registró este archivo, puedes recuperar el recibo.")
                    }
                    Button("Consultar recibo por huella") { perform(.receipt) }
                } else {
                    Text("Tu acceso permite revisar el archivo en este dispositivo. El registro requiere autorización del negocio.")
                }
            } else {
                Button("Consultar acceso y destinos") { perform(.options) }
                Text("Puedes consultar el acceso sin enviar el archivo. Para recuperar un registro anterior, elige el mismo CSV.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if model.busy { ProgressView("Consultando a Nexo…") }
            if let message = model.message { Text(message).foregroundStyle(.orange) }
        }
        .disabled(model.busy)
        .confirmationDialog("Registrar \(input.review.rows.count) borradores privados", isPresented: $confirm, titleVisibility: .visible) {
            Button("Confirmar registro") { perform(.register) }
            Button("Cancelar", role: .cancel) {}
        } message: {
            let branch = model.options?.branches.first { $0.id == model.branch }?.name ?? model.branch
            let profile = model.options?.taxProfiles.first { $0.id == model.profile }?.name ?? model.profile
            Text("Sucursal \(branch) · Perfil \(profile) · \(input.review.baseCurrency). Se guardará el archivo original con sus líneas de origen.")
        }
        .onChange(of: phase) { _, current in
            if current == .background { confirm = false; task?.cancel(); model.clear(); reversal.clear() }
        }
        if let receipt = model.result, receipt.state == .registered {
            CatalogProductReversalView(original: receipt, input: input, repository: repository, model: reversal)
        }
    }

    @ViewBuilder private func targetPickers(_ options: CatalogImportOptions) -> some View {
        Picker("Sucursal", selection: Binding(get: { model.branch }, set: { model.choose(branch: $0, profile: model.profile) })) {
            Text("Elegir sucursal").tag("")
            ForEach(options.branches) { row in Text(verbatim: row.name).tag(row.id) }
        }.disabled(model.uncertain)
        Picker("Perfil fiscal", selection: Binding(get: { model.profile }, set: { model.choose(branch: model.branch, profile: $0) })) {
            Text("Elegir perfil").tag("")
            ForEach(options.taxProfiles) { row in Text(verbatim: row.name).tag(row.id) }
        }.disabled(model.uncertain)
    }

    private func perform(_ action: CatalogImportRequest) {
        guard !model.busy, phase == .active else { return }
        task = Task { @MainActor in await model.perform(action, input: input, repository: repository) }
    }
}
