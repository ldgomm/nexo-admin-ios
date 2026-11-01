//
//  APICommandContext.swift
//  Nexo Admin
//
//  Created by José Ruiz on 9/9/26.
//

import Foundation

struct APICommandContext: Equatable, Sendable {
    let organizationId: String
    let userId: String
    let sessionId: String

    func validate(tokens: SessionTokens?, organizationId selected: String?) throws {
        guard !organizationId.isEmpty, !userId.isEmpty, !sessionId.isEmpty,
              selected == organizationId, let tokens,
              tokens.userId == userId, tokens.sessionId == sessionId,
              !tokens.accessToken.isEmpty, !tokens.mustChangePassword else {
            throw APICommandError.contextChanged
        }
    }
}

enum APICommandError: Error, Equatable, LocalizedError, Sendable {
    case contextChanged
    case invalidRequest
    case rejected(Int)

    var errorDescription: String? {
        switch self {
        case .contextChanged:
            return "La sesión o la organización cambió. Vuelve a consultar el acceso antes de continuar."
        case .invalidRequest:
            return "No se pudo preparar esta operación. Actualiza el acceso antes de continuar."
        case .rejected(400):
            return "La solicitud no fue admitida. Consulta el estado antes de continuar."
        case .rejected(403):
            return "La sesión no puede modificar esta membresía por sus permisos, alcance o protección."
        case .rejected(404):
            return "La membresía no está disponible dentro del alcance autorizado."
        case .rejected(409):
            return "Hay un conflicto con esta operación. Consulta el estado antes de continuar."
        case .rejected:
            return "No se pudo confirmar el resultado. Consulta el estado o reintenta la misma operación."
        }
    }
}

// A command is never replayed at a redirected URL, including within the same host.
final class APICommandRedirectPolicy: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
