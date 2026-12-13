import Combine
import Foundation

@MainActor
final class CatalogProductRegistrationModel: ObservableObject {
    @Published private(set) var options: CatalogImportOptions?
    @Published private(set) var result: CatalogImportResult?
    @Published private(set) var busy = false
    @Published private(set) var uncertain = false
    @Published private(set) var message: String?
    @Published private(set) var branch = ""
    @Published private(set) var profile = ""
    private var generation = UUID()

    func clear() {
        generation = UUID()
        options = nil
        result = nil
        busy = false
        uncertain = false
        message = nil
        branch = ""
        profile = ""
    }

    func choose(branch: String, profile: String) {
        guard !busy, !uncertain, result?.state != .registered, let options, options.canRegister,
              branch.isEmpty || options.branches.contains(where: { $0.id == branch }),
              profile.isEmpty || options.taxProfiles.contains(where: { $0.id == profile }) else { return }
        self.branch = branch
        self.profile = profile
        result = nil
        message = nil
    }

    struct Input {
        let organization: String
        let membership: String
        let session: String
        let bytes: Data
        let review: CatalogProductReview
    }

    func perform(_ action: CatalogImportRequest, input: Input, repository: any AdminProductImportRepository) async {
        guard !busy, result?.state != .registered else { return }
        let attempt = generation
        busy = true
        message = nil
        defer { if attempt == generation { busy = false } }
        func checkSession() throws {
            guard attempt == generation, !Task.isCancelled,
                  (try? repository.context(organizationId: input.organization)) == input.session else {
                throw AdminCatalogControlError.contextChanged
            }
        }
        do {
            try checkSession()
            var body: [String: String]?
            var key: String?
            switch action {
            case .reversalPreview, .reverse: return
            case .options:
                guard !uncertain else { return }
                result = nil
                options = nil
                branch = ""
                profile = ""
            case .receipt:
                guard options?.canRegister == true else { return }
                body = ["sourceSHA256": input.review.digest]
            case .preview, .register:
                guard let options, options.canRegister, options.actorMembershipId == input.membership,
                      options.branches.contains(where: { $0.id == branch }),
                      options.taxProfiles.contains(where: { $0.id == profile }),
                      input.review.flagged.isEmpty,
                      try CatalogProductCSV(input.bytes).digest == input.review.digest else {
                    throw AdminCatalogControlError.invalidResponse
                }
                body = ["template": "PRODUCTS_V1", "contentBase64": input.bytes.base64EncodedString(),
                        "branchId": branch, "taxProfileId": profile]
                if action == .register {
                    guard let result, result.state == .ready, let token = result.reviewToken, let time = result.reviewedAt else { return }
                    try result.validate(organization: input.organization, membership: input.membership, review: input.review,
                                        branch: branch, profile: profile, request: .preview)
                    body?["reviewToken"] = token
                    body?["reviewedAt"] = time
                    body?["confirmation"] = "REGISTER_PRIVATE_DRAFTS"
                    key = result.batchId
                    uncertain = true
                } else {
                    guard !uncertain else { return }
                    result = nil
                }
            }
            try checkSession()
            let data = try await repository.importRequest(organization: input.organization, action: action, body: body, key: key)
            try checkSession()
            if action == .options {
                let page = try JSONDecoder().decode(CatalogImportOptions.self, from: data)
                try page.validate(organization: input.organization, membership: input.membership, expectedCurrency: input.review.baseCurrency)
                options = page
                return
            }
            let response = try JSONDecoder().decode(CatalogImportResult.self, from: data)
            try response.validate(organization: input.organization, membership: input.membership, review: input.review,
                                  branch: action == .receipt ? nil : branch, profile: action == .receipt ? nil : profile,
                                  request: action)
            if let key, response.batchId != key { throw AdminCatalogControlError.invalidResponse }
            result = response
            uncertain = false
        } catch {
            guard attempt == generation else { return }
            if (try? repository.context(organizationId: input.organization)) != input.session || Task.isCancelled {
                clear()
                message = AdminCatalogControlError.contextChanged.localizedDescription
                return
            }
            if case AdminCatalogControlError.rejected(let code) = error {
                if code == 401 || code == 403 {
                    clear()
                    message = AdminCatalogControlError.rejected(code).localizedDescription
                    return
                }
                if code == 409 && action == .receipt {
                    message = "No se encontró un recibo verificable para este archivo."
                    return
                }
                if [400, 409, 413, 415].contains(code) {
                    result = nil
                    uncertain = false
                    message = "No se pudo confirmar el lote. Vuelve a revisar la sucursal, el perfil y el archivo."
                    return
                }
            }
            if uncertain {
                message = "No se pudo comprobar el resultado. Consulta el recibo o reintenta la misma confirmación."
            } else {
                message = "No se pudo verificar la respuesta del servidor. Inténtalo de nuevo."
            }
        }
    }
}
