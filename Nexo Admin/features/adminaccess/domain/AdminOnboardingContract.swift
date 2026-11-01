import Foundation
import Security

enum AdminOnboardingError: Error, Equatable, LocalizedError {
    case invalidInput, contextChanged, rejected(Int), invalidReceipt, unavailable
    var errorDescription: String? {
        switch self {
        case .invalidInput: return "Revisa el correo, el código de invitación y la contraseña."
        case .contextChanged: return "Cambió tu sesión, organización o autorización. Actualiza los accesos y vuelve a abrir esta pantalla."
        case .rejected(401): return "No se pudo autorizar la solicitud. La sesión o el código pueden haber vencido; el código también puede haberse utilizado."
        case .rejected(403): return "Tu acceso actual no permite crear invitaciones."
        case .rejected(409): return "La invitación entra en conflicto con un registro existente. Revisa los accesos antes de continuar."
        case .rejected(400): return "La solicitud contiene datos que no son válidos."
        case .invalidReceipt, .unavailable, .rejected:
            return "No se pudo confirmar el resultado. Puedes reintentar esta misma solicitud."
        }
    }
}

enum AdminOnboardingContract {
    static let requiredPermissions: Set<String> = ["credentials.access_review.view", "credentials.invitations.create"]
    static func permits(_ authority: AdminMembershipAuthority?) -> Bool {
        guard let authority else { return false }
        return requiredPermissions.isSubset(of: authority.permissions)
    }
    static func email(_ value: String) throws -> String {
        let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard (3...320).contains(normalized.utf16.count),
              normalized.range(of: "^[^\\s@]+@[^\\s@]+\\.[^\\s@]+$", options: .regularExpression) != nil else {
            throw AdminOnboardingError.invalidInput
        }
        return normalized
    }
    static func uuid(_ value: String) -> Bool { UUID(uuidString: value)?.uuidString.lowercased() == value }
    static func date(_ value: String) -> Date? {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let result = iso.date(from: value) { return result }
        iso.formatOptions = [.withInternetDateTime]
        return iso.date(from: value)
    }
    static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    static func decodeBase64URL(_ text: String) -> Data? {
        guard !text.isEmpty, text.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0)
            || (97...122).contains($0) || $0 == 45 || $0 == 95 }) else { return nil }
        let padded = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            + String(repeating: "=", count: (4 - text.count % 4) % 4)
        guard let data = Data(base64Encoded: padded), base64URL(data) == text else { return nil }
        return data
    }
    static func randomToken() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            throw AdminOnboardingError.unavailable
        }
        return base64URL(Data(bytes))
    }
    static func validPassword(_ text: String) -> Bool {
        (15...128).contains(text.utf16.count) && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

// Secret-bearing values are memory-only and never rendered as debug descriptions.
struct AdminOnboardingDraft: Equatable, Sendable, CustomStringConvertible {
    let key: String
    let email: String
    let activationToken: String
    let createdAt: Date
    var description: String { "AdminOnboardingDraft(redacted)" }
    static func create(email: String, now: Date = Date()) throws -> Self {
        Self(key: UUID().uuidString.lowercased(), email: try AdminOnboardingContract.email(email),
             activationToken: try AdminOnboardingContract.randomToken(), createdAt: now)
    }
    func validate(now: Date = Date()) throws {
        guard AdminOnboardingContract.uuid(key), try AdminOnboardingContract.email(email) == email,
              AdminOnboardingContract.decodeBase64URL(activationToken)?.count == 32,
              now >= createdAt, now.timeIntervalSince(createdAt) < 86400 else { throw AdminOnboardingError.invalidInput }
    }
}

struct AdminOnboardingIssueReceipt: Codable, Equatable, Sendable {
    let schemaVersion: Int
    let commandId: String
    let organizationId: String
    let organizationUuid: String
    let invitationId: String
    let membershipId: String
    let status: String
    let expiresAt: String
    let auditId: String
    let rolesAssigned: Int
    func validate(organization: String, now: Date = Date()) throws {
        guard schemaVersion == 1, organizationId == organization, status == "PENDING", rolesAssigned == 0,
              [commandId, organizationUuid, invitationId, auditId].allSatisfy(AdminOnboardingContract.uuid),
              membershipId.hasPrefix("mem_invite_"), AdminOnboardingContract.uuid(String(membershipId.dropFirst(11))),
              let expiry = AdminOnboardingContract.date(expiresAt), expiry > now,
              expiry.timeIntervalSince(now) <= 86460 else { throw AdminOnboardingError.invalidReceipt }
    }
}

struct AdminOnboardingProof: Codable, Equatable, Sendable, CustomStringConvertible {
    let organizationUuid: String
    let invitationId: String
    let membershipId: String
    let email: String
    let activationToken: String
    let expiresAt: String
    var description: String { "AdminOnboardingProof(redacted)" }
    func validate(now: Date = Date()) throws {
        guard AdminOnboardingContract.uuid(organizationUuid), AdminOnboardingContract.uuid(invitationId),
              membershipId.hasPrefix("mem_invite_"), AdminOnboardingContract.uuid(String(membershipId.dropFirst(11))),
              try AdminOnboardingContract.email(email) == email,
              AdminOnboardingContract.decodeBase64URL(activationToken)?.count == 32,
              let expiry = AdminOnboardingContract.date(expiresAt), expiry > now else { throw AdminOnboardingError.invalidInput }
    }
    func code() throws -> String {
        try validate()
        return "NXI1." + AdminOnboardingContract.base64URL(try JSONEncoder().encode(self))
    }
    static func parse(_ code: String, now: Date = Date()) throws -> Self {
        let text = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.utf8.count <= 4096, text.hasPrefix("NXI1."),
              let data = AdminOnboardingContract.decodeBase64URL(String(text.dropFirst(5))),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: String],
              Set(json.keys) == ["organizationUuid", "invitationId", "membershipId", "email", "activationToken", "expiresAt"],
              let proof = try? JSONDecoder().decode(Self.self, from: data) else { throw AdminOnboardingError.invalidInput }
        try proof.validate(now: now)
        return proof
    }
}

struct AdminOnboardingActivationReceipt: Codable, Equatable, Sendable {
    let schemaVersion: Int
    let invitationId: String
    let membershipId: String
    let status: String
    let auditId: String
    let rolesAssigned: Int
    let sessionIssued: Bool
    func validate(proof: AdminOnboardingProof) throws {
        guard schemaVersion == 1, invitationId == proof.invitationId, membershipId == proof.membershipId,
              status == "ACTIVE", AdminOnboardingContract.uuid(auditId), rolesAssigned == 0, !sessionIssued else {
            throw AdminOnboardingError.invalidReceipt
        }
    }
}

@MainActor
protocol AdminOnboardingRepository: AnyObject {
    func issue(_ draft: AdminOnboardingDraft, authority: AdminMembershipAuthority) async throws -> AdminOnboardingIssueReceipt
    func activate(_ proof: AdminOnboardingProof, password: String) async throws -> AdminOnboardingActivationReceipt
}
