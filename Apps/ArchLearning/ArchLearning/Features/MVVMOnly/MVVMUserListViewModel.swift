//
//  MVVMUserListViewModel.swift
//  ArchLearning
//
//  Plain MVVM: no repository/use case layer. Networking is still behind an
//  injected `UserService` protocol, so this view model is as testable as
//  the Clean one, and API schema changes are absorbed by the DTO mapping
//  exactly as they are there. Testability and schema resilience come from
//  those seams, not from the number of layers.
//
//  The real difference is persistence: this view model owns the SwiftData
//  read/write and caching policy itself. That is simpler for one screen,
//  but the caching logic cannot be reused or swapped without touching the
//  view model, which is the tradeoff the Clean + MVVM screen avoids.
//

import Foundation
import Observation
import SwiftData

@MainActor
@Observable
final class MVVMUserListViewModel {
    enum ViewState: Equatable {
        case idle
        case loading
        case loaded([UserEntity])
        case error(String)
    }

    private(set) var state: ViewState = .idle
    private(set) var isRefreshing = false

    private let service: UserService
    private let modelContext: ModelContext

    init(service: UserService? = nil, modelContext: ModelContext) {
        self.service = service ?? ReqResUserService()
        self.modelContext = modelContext
    }

    func onAppear() async {
        guard state == .idle else { return }
        state = .loading

        let cached = fetchFromSwiftData()
        if !cached.isEmpty {
            state = .loaded(cached)
            return
        }
        await fetchRemoteAndSave()
    }

    func refresh() async {
        isRefreshing = true
        await fetchRemoteAndSave()
        isRefreshing = false
    }

    private func fetchRemoteAndSave() async {
        do {
            let users = try await service.fetchUsers()
            saveToSwiftData(users)
            state = .loaded(users)
        } catch {
            state = .error(error.localizedDescription)
        }
    }

    private func fetchFromSwiftData() -> [UserEntity] {
        let descriptor = FetchDescriptor<UserRecord>(sortBy: [SortDescriptor(\.id)])
        let records = (try? modelContext.fetch(descriptor)) ?? []
        return records.map { $0.toEntity() }
    }

    private func saveToSwiftData(_ users: [UserEntity]) {
        let existing = (try? modelContext.fetch(FetchDescriptor<UserRecord>())) ?? []
        for record in existing {
            modelContext.delete(record)
        }
        for user in users {
            modelContext.insert(UserRecord(entity: user))
        }
        try? modelContext.save()
    }
}
