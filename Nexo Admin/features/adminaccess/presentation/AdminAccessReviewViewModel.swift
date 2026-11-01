//
//  AdminAccessReviewViewModel.swift
//  Nexo Admin
//
//  Created by José Ruiz on 8/9/26.
//

import Combine
import Foundation

@MainActor
final class AdminAccessReviewViewModel: ObservableObject {
    enum State: Equatable {
        case idle
        case loading
        case loaded(AdminAccessReviewSnapshot)
        case failed(String)
        case forbidden
    }

    @Published private(set) var state: State = .idle
    private let repository: any AdminAccessReviewReading
    private let organizationId: String
    private let permissions: Set<String>

    init(repository: any AdminAccessReviewReading, organizationId: String, permissions: Set<String>) {
        self.repository = repository
        self.organizationId = organizationId
        self.permissions = permissions
    }

    func loadIfNeeded() async {
        guard state == .idle else { return }
        await refresh()
    }

    func refresh() async {
        guard state != .loading else { return }
        guard AdminAccessReviewPolicy.canRead(permissions) else {
            state = .forbidden
            return
        }
        guard !organizationId.isEmpty else {
            state = .failed(AdminAccessReviewError.organizationMismatch.localizedDescription)
            return
        }
        state = .loading
        do {
            let snapshot = try await repository.accessReviewSnapshot()
            try Task.checkCancellation()
            try snapshot.validate(organizationId: organizationId)
            state = .loaded(snapshot)
        } catch is CancellationError {
            state = .idle
        } catch {
            // A failed refresh clears the prior snapshot, including after a revoked grant.
            state = .failed(error.userFriendlyMessage)
        }
    }
}
