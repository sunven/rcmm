import Foundation
import Testing
@testable import rcmm

@Suite(.serialized)
@MainActor
struct SystemServicesCoordinatorTests {
    @Test("回到前台刷新采用系统外部修改后的状态")
    func refreshesExternalChanges() async {
        let service = CoordinatorServiceStub()
        let coordinator = SystemServicesCoordinator(service: service, restartFinder: {})
        await coordinator.refresh()
        #expect(coordinator.services.first?.state == .enabled)
        await service.changeExternally(to: .disabled)
        await coordinator.refresh()
        #expect(coordinator.services.first?.state == .disabled)
    }

    @Test("写入期间的重复操作被抑制，刷新延后读取最终状态")
    func serializesUserActions() async throws {
        let service = CoordinatorServiceStub()
        let coordinator = SystemServicesCoordinator(service: service, restartFinder: {})
        await coordinator.refresh()
        let entry = try #require(coordinator.services.first)
        await service.suspendNextWrite()
        let first = Task { await coordinator.setEnabled(false, entry: entry) }
        await service.waitForWrite()
        await coordinator.refresh()
        await coordinator.setEnabled(true, entry: entry)
        #expect(coordinator.changingServiceID == entry.id)
        await service.resumeWrite()
        await first.value
        #expect(coordinator.services.first?.state == .disabled)
        #expect(await service.writes == 1)
        #expect(!coordinator.isBusy)
    }

    @Test("刷新失败使旧列表进入未知状态，成功重试恢复")
    func invalidatesStaleStateOnFailure() async {
        let service = CoordinatorServiceStub()
        let coordinator = SystemServicesCoordinator(service: service, restartFinder: {})
        await coordinator.refresh()
        await service.setReadFailure(true)
        await coordinator.refresh()
        #expect(coordinator.services.count == 1)
        #expect(coordinator.services.first?.state == .unknown)
        #expect(coordinator.errorMessage != nil)
        await service.setReadFailure(false)
        await coordinator.refresh()
        #expect(coordinator.services.first?.state == .enabled)
        #expect(coordinator.errorMessage == nil)
    }
}

private actor CoordinatorServiceStub: SystemServicesManaging {
    private var entry = SystemServiceEntry(
        id: "test", title: "Test", defaultTitle: "Test",
        bundleIdentifier: "com.example", bundlePath: "/Applications/Test.app",
        providerName: "Test", message: "perform", state: .enabled
    )
    private var readFailure = false
    private var shouldSuspend = false
    private var continuation: CheckedContinuation<Void, Never>?
    private var writeStarted: CheckedContinuation<Void, Never>?
    private(set) var writes = 0

    func load() throws -> [SystemServiceEntry] {
        if readFailure { throw SystemServiceManagementError("read failed") }
        return [entry]
    }

    func setEnabled(_ enabled: Bool, service: SystemServiceEntry) async throws {
        writes += 1
        if shouldSuspend {
            await withCheckedContinuation { continuation in
                self.continuation = continuation
                writeStarted?.resume()
                writeStarted = nil
            }
        }
        entry.state = enabled ? .enabled : .disabled
    }

    func changeExternally(to state: SystemServiceState) { entry.state = state }
    func setReadFailure(_ value: Bool) { readFailure = value }
    func suspendNextWrite() { shouldSuspend = true }

    func waitForWrite() async {
        if continuation != nil { return }
        await withCheckedContinuation { writeStarted = $0 }
    }

    func resumeWrite() {
        shouldSuspend = false
        continuation?.resume()
        continuation = nil
    }
}
