import SwiftUI

struct AdminWarehouseRegistrationView: View {
    let branchId, branchName: String
    let client: AdminWarehouseRegistrationClient
    let origin: APICommandContext
    let registered: () async -> Void

    @StateObject private var model = AdminWarehouseRegistrationModel()
    @Environment(\.scenePhase) private var scene
    @State private var code = ""
    @State private var name = ""

    private var draft: WarehouseRegistrationDraft {
        .init(branchId:branchId,code:code.trimmingCharacters(in:.whitespacesAndNewlines).uppercased(),
              name:name.trimmingCharacters(in:.whitespacesAndNewlines))
    }

    var body: some View {
        Form {
            if scene == .active {
                if let receipt = model.receipt {
                    Section("Bodega registrada") {
                        LabeledContent("Sucursal",value:branchName)
                        LabeledContent("Nombre",value:receipt.name)
                        LabeledContent("Código",value:receipt.code)
                    }
                } else if let intent = model.intent {
                    Section(model.uncertain ? "Alta pendiente de recibo" : "Confirmar alta") {
                        LabeledContent("Sucursal",value:intent.preview.branchName)
                        LabeledContent("Nombre",value:intent.draft.name)
                        LabeledContent("Código",value:intent.draft.code)
                        LabeledContent("Zona horaria",value:intent.preview.timezoneId)
                        if !model.uncertain { Text("Se registrará como bodega activa, con inventario vacío.") }
                        Button(model.uncertain ? "Reintentar alta" : "Registrar bodega") {
                            Task {
                                await model.confirm(client:client,origin:origin)
                                if model.receipt != nil { await registered() }
                            }
                        }.disabled(model.busy)
                        if !model.uncertain { Button("Editar datos") { model.edit() }.disabled(model.busy) }
                    }
                } else {
                    Section("Datos de la bodega") {
                        LabeledContent("Sucursal",value:branchName)
                        TextField("Código",text:$code).textInputAutocapitalization(.characters).autocorrectionDisabled()
                        TextField("Nombre",text:$name)
                        if !code.isEmpty && !WarehouseRegistrationDraft.validCode(draft.code) {
                            Text("El código admite hasta 64 letras de la A a la Z, números, puntos, guiones y guiones bajos.").font(.footnote)
                        }
                        Button("Revisar alta") { Task { await model.review(draft,client:client,origin:origin) } }
                            .disabled(!draft.valid || model.busy)
                    }.disabled(model.busy)
                }
                if model.busy { ProgressView() }
                if let message = model.message { Text(message) }
            }
        }
        .onAppear { model.restore(branchId: branchId, client: client, origin: origin) }
        .navigationTitle("Nueva bodega")
        .privacySensitive()
    }
}
