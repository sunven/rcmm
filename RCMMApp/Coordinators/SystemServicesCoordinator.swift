import Foundation
import Observation

protocol SystemServicesManaging: Sendable {
    func load() async throws -> [SystemServiceEntry]
    func setEnabled(_ enabled: Bool, service: SystemServiceEntry) async throws
}

@Observable
@MainActor
final class SystemServicesCoordinator {
    private(set) var services: [SystemServiceEntry] = []
    private(set) var isRefreshing = false
    private(set) var changingServiceID: String?
    private(set) var errorMessage: String?
    private(set) var notice: String?
    private(set) var isRestartingFinder = false

    private let service: any SystemServicesManaging
    private let restartFinderAction: @Sendable () throws -> Void
    @ObservationIgnored private var refreshRequested = false

    var isBusy: Bool {
        isRefreshing || changingServiceID != nil || isRestartingFinder
    }

    init(
        service: any SystemServicesManaging,
        restartFinder: @escaping @Sendable () throws -> Void
    ) {
        self.service = service
        self.restartFinderAction = restartFinder
    }

    func dismissFeedback() {
        notice = nil
        errorMessage = nil
    }

    func refresh() async {
        guard !isBusy else {
            refreshRequested = true
            return
        }
        isRefreshing = true
        notice = nil
        repeat {
            refreshRequested = false
            do {
                services = try await service.load()
                errorMessage = nil
            } catch {
                errorMessage = error.localizedDescription
                services = services.map { entry in
                    var unknown = entry
                    unknown.state = .unknown
                    unknown.detail = error.localizedDescription
                    return unknown
                }
            }
        } while refreshRequested
        isRefreshing = false
    }

    func setEnabled(_ enabled: Bool, entry: SystemServiceEntry) async {
        guard !isBusy,
              let current = services.first(where: { $0.id == entry.id }),
              current.state != .unknown else { return }
        changingServiceID = entry.id
        errorMessage = nil
        notice = nil
        var operationError: String?
        do {
            try await service.setEnabled(enabled, service: current)
        } catch {
            operationError = error.localizedDescription
        }
        changingServiceID = nil
        await refresh()
        if let operationError {
            errorMessage = operationError
        } else if services.first(where: { $0.id == entry.id })?.state == (enabled ? .enabled : .disabled) {
            notice = "已更新“\(entry.title)”的服务设置，请重新打开右键菜单。"
        } else if errorMessage == nil {
            errorMessage = "服务状态在刷新时发生变化，请查看当前状态后重试。"
        }
    }

    func restartFinder() async {
        guard !isBusy else { return }
        isRestartingFinder = true
        errorMessage = nil
        notice = nil
        do {
            let restart = restartFinderAction
            try await Task.detached(priority: .userInitiated) {
                try restart()
            }.value
            notice = "Finder 已重启，请重新打开右键菜单。"
        } catch {
            errorMessage = error.localizedDescription
        }
        isRestartingFinder = false
        if refreshRequested { await refresh() }
    }
}
