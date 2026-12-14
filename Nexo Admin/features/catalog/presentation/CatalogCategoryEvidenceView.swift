import SwiftUI

struct CatalogCategoryEvidenceView: View {
    let target: CatalogPolicyTarget
    let repository: any CatalogPolicyRepository
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scene
    @State private var data: CatalogCategoryEvidence?
    @State private var failed=false
    @State private var request=UUID()

    var body: some View {
        NavigationStack {
            Form {
                Section("Artículo") {
                    Text(verbatim:target.item.name).font(.headline)
                    LabeledContent("Origen",value:target.item.sourceTitle)
                    LabeledContent("Unidad comercial",value:target.item.unitCode ?? "Sin asignar")
                    Text("Esta consulta conserva la categoría y los atributos. Para comprobar otra categoría usa la vista previa del cambio.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if let data { facts(data) }
                else if failed {
                    Text("No se pudo verificar el origen y el historial. Actualiza el artículo y comprueba tus permisos.")
                    Button("Volver a consultar") { failed=false; request=UUID() }
                } else { ProgressView("Consultando el historial…") }
            }
            .navigationTitle("Categoría e historial")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement:.confirmationAction) { Button("Listo") { dismiss() } } }
        }
        .privacySensitive()
        .task(id:request) {
            let ticket=request
            do {
                let result=try await CatalogCategoryEvidence.read(target,from:repository)
                guard ticket==request,!Task.isCancelled else { return }
                data=result
            } catch {
                guard ticket==request,!Task.isCancelled else { return }
                data=nil; failed=true
            }
        }
        .onChange(of:scene) { _,next in
            if next == .background { data=nil; dismiss() }
        }
        .onDisappear { data=nil }
    }

    @ViewBuilder private func facts(_ x: CatalogCategoryEvidence) -> some View {
        Section("Categoría actual") {
            if x.path.isEmpty { Text("Sin categoría asignada") }
            ForEach(x.path.reversed(),id:\.id) { level in
                LabeledContent { Text("v\(level.version)"+(level.status=="ACTIVE" ? "" : " · Inactiva")) }
                    label: { Text(verbatim:level.name) }
            }
            if x.hasRelations { Text("Hay una familia, una variante o un producto relacionado. Revisa su clasificación en conjunto.") }
            if x.exposed || x.visibility != "PRIVATE" { Text("El cambio requiere un artículo privado.") }
        }
        Section("Atributos") {
            LabeledContent("Registrados",value:String(x.attributes))
            LabeledContent("Obligatorios en esta jerarquía",value:String(x.required))
            LabeledContent("Obligatorios ausentes",value:String(x.missing))
            LabeledContent("Con reglas duplicadas",value:String(x.ambiguous))
        }
        if x.sourceType=="ADOPTED" {
            Section("Plantilla") {
                LabeledContent("Versión de origen registrada",value:x.templateVersionKnown ? "Sí" : "No")
                LabeledContent("Coincide con la plantilla vigente",value:x.templateMatches ? "Sí" : "No")
                LabeledContent("Comprobante de adopción",value:x.adoptionLinked ? "Vinculado" : "Sin verificar")
            }
        } else if x.sourceType=="IMPORTED" {
            Section("Importación") {
                LabeledContent("Registros de procedencia",value:String(x.importLinks))
                if let line=x.csvLine { LabeledContent("Fila con huella de lote coincidente",value:String(line)) }
                else { Text("No se pudo vincular una única fila con la huella del lote.") }
            }
        }
        Section("Cambios de categoría") {
            LabeledContent("Eventos registrados",value:String(x.categoryChanges))
            LabeledContent("Con revisión verificada",value:String(x.linkedRevisions))
            if let version=x.lastLinkedVersion, let stamp=x.lastLinkedAt,let date=AdminCatalogControlWire.timestamp(stamp) {
                LabeledContent("Última versión verificada",value:"v"+String(version))
                LabeledContent("Fecha",value:date.formatted(date:.abbreviated,time:.shortened))
                LabeledContent("Coincide con la categoría actual",value:x.matchesLastCategory ? "Sí" : "No")
            }
            if x.linkedRevisions != x.categoryChanges { Text("Hay cambios sin una revisión coincidente. Revisa el historial antes de continuar.").foregroundStyle(.orange) }
        }
    }
}
