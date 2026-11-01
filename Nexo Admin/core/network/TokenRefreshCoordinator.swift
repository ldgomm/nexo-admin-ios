//
//  TokenRefreshCoordinator.swift
//  Nexo Admin
//
//  Created by José Ruiz on 20/5/26.
//

import Foundation

protocol TokenRefreshCoordinating: Sendable {
    func refreshIfNeeded() async throws -> Bool
}

actor TokenRefreshCoordinator: TokenRefreshCoordinating {
    init() {}

    init(
        environment _: AppEnvironment,
        tokenStore _: AuthTokenStorage,
        session _: URLSession = .shared,
        decoder _: JSONDecoder = .nexo,
        encoder _: JSONEncoder = .nexo
    ) {}

    func refreshIfNeeded() async throws -> Bool {
        false
    }
}
