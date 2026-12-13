import SwiftUI

struct CatalogProductReversalView: View {
    let original: CatalogImportResult
    let input: CatalogProductRegistrationModel.Input
    let repository: any AdminProductImportRepository
    @ObservedObject var model: CatalogProductReversalModel
    @State private var confirm = false
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Section("Reversión del lote") {
            if let receipt = original.reversal ?? model.result, receipt.state == .reversed {
                Label("Lote revertido", systemImage: "archivebox.fill")
                Text("Se archivaron \(receipt.rows.count) borradores. Se conservan el archivo original, las líneas de origen y los dos recibos.")
                LabeledContent("Motivo", value: receipt.reason.title)
                DisclosureGroup("Auditoría del archivo de productos") {
                    Text("Reversión \(receipt.auditId ?? "")").textSelection(.enabled)
                    ForEach(receipt.rows) { row in
                        VStack(alignment: .leading,spacing: 4) {
                            Text("Línea \(row.line)").font(.headline)
                            Text("Producto \(row.itemId)")
                            Text("Revisión \(row.revisionId ?? "")")
                            Text("Auditoría \(row.archiveAuditId ?? "")")
                        }.textSelection(.enabled)
                    }
                }.font(.caption.monospaced()).privacySensitive()
            } else if original.canReverse == true {
                Text("Solo puedes archivar el lote completo si todos los productos siguen como borradores privados, sin cambios ni usos registrados.")
                    .font(.footnote).foregroundStyle(.secondary)
                Picker("Motivo",selection: Binding(get: { model.reason },set: { model.select($0) })) {
                    Text("Elegir motivo").tag(CatalogProductReversal.Reason?.none)
                    ForEach(CatalogProductReversal.Reason.allCases,id:\.self) { value in
                        Text(value.title).tag(Optional(value))
                    }
                }.disabled(model.uncertain)
                if let result = model.result, result.state == .eligible {
                    Label("\(result.rows.count) borradores aptos para archivar", systemImage: "checkmark.circle")
                    if model.uncertain {
                        Button("Consultar recibo de reversión") { perform(.receipt) }
                    } else {
                        Text("La revisión vence en cinco minutos. El servidor volverá a comprobar cada producto al confirmar.")
                            .font(.footnote)
                    }
                    Button(model.uncertain ? "Reintentar la misma reversión…" : "Archivar el lote…",role:.destructive) { confirm = true }
                } else {
                    if let result = model.result, result.state == .blocked {
                        Label("El lote no se puede revertir. Ningún producto se archivó.",systemImage:"exclamationmark.triangle")
                            .foregroundStyle(.orange)
                        ForEach(result.rows.filter { $0.status != .eligible }) { row in
                            let note = row.status == .changed ? "El producto cambió desde la importación." : "El producto ya se utiliza en otro registro."
                            Text("Línea \(row.line) · \(note)").font(.callout)
                        }
                    }
                    Button("Revisar si se puede revertir") { perform(.reversalPreview) }.disabled(model.reason == nil)
                }
                if model.busy { ProgressView("Comprobando el lote…") }
                if let message = model.message { Text(message).foregroundStyle(.orange) }
            } else {
                Text("Para revertir este registro se requiere acceso de archivo de productos.").font(.footnote)
            }
        }
        .disabled(model.busy)
        .confirmationDialog("Archivar los \(original.rows.count) borradores",isPresented:$confirm,titleVisibility:.visible) {
            Button("Confirmar reversión del lote",role:.destructive) { perform(.reverse) }
            Button("Cancelar",role:.cancel) {}
        } message: {
            Text("Motivo elegido · \(model.reason?.title ?? "")\nSe conservarán los registros y el archivo original. No se modificarán las existencias.")
        }
        .onChange(of:phase) { _,next in if next == .background { confirm=false; model.clear() } }
    }

    private func perform(_ action: CatalogImportRequest) {
        guard !model.busy, phase == .active else { return }
        Task { @MainActor in
            guard phase == .active else { return }
            await model.perform(action,original:original,input:input,repository:repository)
        }
    }
}
