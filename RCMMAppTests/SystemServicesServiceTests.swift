import Foundation
import Testing
@testable import rcmm

@Suite(.serialized)
struct SystemServicesServiceTests {
    @Test("启停写入后重新读取，保留其他服务和快捷键")
    func togglesOneService() async throws {
        let runner = ServicesCommandRunner()
        let store = MemoryServicePreferences()
        let service = SystemServicesService(commandRunner: runner, preferences: store)
        let entry = try #require(try await service.load().first)
        store.records = [entry.preferenceKey: ["key_equivalent": "@k"], "other": ["enabled_context_menu": true]]
        try await service.setEnabled(false, service: entry)
        let disabled = try #require(try await service.load().first)
        #expect(disabled.state == .disabled)
        #expect((store.records[entry.preferenceKey] as? [String: Any])?["key_equivalent"] as? String == "@k")
        #expect(store.records["other"] != nil)
        try await service.setEnabled(true, service: disabled)
        let enabled = try #require(try await service.load().first)
        #expect(enabled.state == .enabled)
        #expect(runner.refreshCount == 2)
    }

    @Test("刷新失败恢复原值，并保留恢复时发现的外部修改")
    func restoresAfterRefreshFailure() async throws {
        let runner = ServicesCommandRunner()
        let store = MemoryServicePreferences()
        let service = SystemServicesService(commandRunner: runner, preferences: store)
        let entry = try #require(try await service.load().first)
        runner.failNextRefresh = true
        runner.onRefresh = {
            var current = store.records[entry.preferenceKey] as? [String: Any] ?? [:]
            current["key_equivalent"] = "@e"
            store.records[entry.preferenceKey] = current
            store.records["external"] = ["enabled_context_menu": false]
        }
        do {
            try await service.setEnabled(false, service: entry)
            Issue.record("Expected refresh failure")
        } catch {
            #expect(error.localizedDescription.contains("恢复"))
        }
        #expect(store.records["external"] != nil)
        let restored = try #require(store.records[entry.preferenceKey] as? [String: Any])
        #expect(restored["key_equivalent"] as? String == "@e")
        #expect(restored["enabled_context_menu"] == nil)
        #expect(restored["enabled_services_menu"] == nil)
    }

    @Test("读取偏好失败保留目录并标记未知")
    func readFailureKeepsCatalog() async throws {
        let store = MemoryServicePreferences()
        store.failRead = true
        let service = SystemServicesService(commandRunner: ServicesCommandRunner(), preferences: store)
        let entry = try #require(try await service.load().first)
        #expect(entry.state == .unknown)
        #expect(entry.detail != nil)
        #expect(entry.providerName == "Services")
    }

    @Test("原生默认状态不可用时标记未知并阻止修改缺省记录")
    func unavailableDefaultsDoNotInventState() async throws {
        let store = MemoryServicePreferences()
        store.defaults = [:]
        let service = SystemServicesService(commandRunner: ServicesCommandRunner(), preferences: store)
        let entry = try #require(try await service.load().first)
        #expect(entry.state == .unknown)
        await #expect(throws: (any Error).self) {
            try await service.setEnabled(false, service: entry)
        }
        #expect(store.writeCount == 0)
    }

    @Test("陈旧服务身份与未知状态不能写入")
    func rejectsStaleAndUnknownState() async throws {
        let runner = ServicesCommandRunner()
        let store = MemoryServicePreferences()
        let service = SystemServicesService(commandRunner: runner, preferences: store)
        let entry = try #require(try await service.load().first)
        runner.identity = "0203"
        await #expect(throws: (any Error).self) {
            try await service.setEnabled(false, service: entry)
        }
        runner.identity = "0102"
        store.records[entry.preferenceKey] = "unsupported"
        await #expect(throws: (any Error).self) {
            try await service.setEnabled(false, service: entry)
        }
        #expect(store.writeCount == 0)
    }
}

private final class MemoryServicePreferences: SystemServicePreferencesStoring, @unchecked Sendable {
    var records: [String: Any] = [:]
    var defaults: [String: Set<String>] = [
        "com.example.services - Service - perform": ["ContextMenu", "ServicesMenu"],
    ]

    func readDefaultModes() -> [String: Set<String>] { defaults }
    var failRead = false
    var writeCount = 0

    func read() throws -> [String: Any] {
        if failRead { throw SystemServiceManagementError("test read failure") }
        return records
    }

    func write(_ records: [String: Any]) throws {
        writeCount += 1
        self.records = records
    }
}

private final class ServicesCommandRunner: SystemCommandRunning, @unchecked Sendable {
    var identity = "0102"
    var failNextRefresh = false
    var refreshCount = 0
    var onRefresh: (() -> Void)?

    func run(executable: URL, arguments: [String]) throws -> SystemCommandResult {
        if arguments == ["-dump"] {
            return SystemCommandResult(stdout: """
            ({
                NSBundleIdentifier = "com.example.services";
                NSBundlePath = "/Applications/Services.app";
                NSMenuItem = { default = "Service"; };
                NSMessage = perform;
                NSRequiredContext = { NSTextContent = FilePath; };
                NSSendTypes = ("public.plain-text");
                NSUUID = {length = 2, bytes = 0x\(identity)};
            })
            """, stderr: "", terminationStatus: 0)
        }
        refreshCount += 1
        onRefresh?()
        let failed = failNextRefresh
        failNextRefresh = false
        return SystemCommandResult(stdout: "", stderr: "", terminationStatus: failed ? 1 : 0)
    }
}
