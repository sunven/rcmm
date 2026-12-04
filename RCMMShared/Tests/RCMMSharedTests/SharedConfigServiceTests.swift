import Foundation
import Testing
@testable import RCMMShared

@Suite("SharedConfigService 读写测试", .serialized)
struct SharedConfigServiceTests {
    private struct LegacyMenuItemConfig: Codable, Equatable {
        let id: UUID
        var appName: String
        var bundleId: String?
        var appPath: String
        var customCommand: String?
        var executionMode: CustomCommandExecutionMode?
        var sortOrder: Int
        var isEnabled: Bool
    }

    let defaults: UserDefaults
    let service: SharedConfigService
    let suiteName: String

    init() {
        suiteName = "test.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
        service = SharedConfigService(defaults: defaults)
    }

    private func cleanup() {
        UserDefaults.standard.removePersistentDomain(forName: suiteName)
    }

    @Test("保存后可正确读取 entries")
    func saveAndLoadEntries() throws {
        let entries: [MenuEntry] = [
            .custom(MenuItemConfig(appName: "Terminal", appPath: "/Applications/Utilities/Terminal.app")),
            .builtIn(BuiltInMenuItem(type: .copyPath, isEnabled: true)),
            .composite(CompositeMenuItemConfig(name: "VS Code + Terminal", steps: [])),
        ]
        service.saveEntries(entries)
        let loaded = service.loadEntries()
        #expect(loaded.count == 3)
        #expect(loaded[0].displayName == "Terminal")
        #expect(loaded[1].displayName == "拷贝路径")
        #expect(loaded[2].displayName == "VS Code + Terminal")
        cleanup()
    }

    @Test("无数据时返回空数组")
    func emptyDefaults() {
        let loaded = service.loadEntries()
        #expect(loaded.isEmpty)
        cleanup()
    }

    @Test("覆盖写入替换旧数据")
    func overwrite() {
        service.saveEntries([.custom(MenuItemConfig(appName: "Old", appPath: "/old"))])
        service.saveEntries([.custom(MenuItemConfig(appName: "New", appPath: "/new"))])
        let loaded = service.loadEntries()
        #expect(loaded.count == 1)
        #expect(loaded[0].displayName == "New")
        cleanup()
    }

    @Test("混合数组保持顺序")
    func mixedOrderPreserved() {
        let entries: [MenuEntry] = [
            .builtIn(BuiltInMenuItem(type: .copyPath, isEnabled: true)),
            .custom(MenuItemConfig(appName: "Terminal", appPath: "/t")),
            .composite(CompositeMenuItemConfig(name: "Pair", steps: [])),
            .custom(MenuItemConfig(appName: "iTerm", appPath: "/i")),
        ]
        service.saveEntries(entries)
        let loaded = service.loadEntries()
        #expect(loaded[0].id == "builtIn.copyPath")
        #expect(loaded[1].displayName == "Terminal")
        #expect(loaded[2].displayName == "Pair")
        #expect(loaded[3].displayName == "iTerm")
        cleanup()
    }

    @Test("缺失 unified key 时从 legacy keys 迁移")
    func loadLegacyKeysWhenUnifiedEntriesMissing() throws {
        let legacyItems = [
            LegacyMenuItemConfig(
                id: UUID(),
                appName: "Warp",
                bundleId: "dev.warp.Warp-Stable",
                appPath: "/Applications/Warp.app",
                customCommand: nil,
                executionMode: nil,
                sortOrder: 0,
                isEnabled: true
            ),
            LegacyMenuItemConfig(
                id: UUID(),
                appName: "Cursor",
                bundleId: "com.todesktop.230313mzl4w4u92",
                appPath: "/Applications/Cursor.app",
                customCommand: nil,
                executionMode: nil,
                sortOrder: 1,
                isEnabled: false
            ),
        ]
        defaults.set(try JSONEncoder().encode(legacyItems), forKey: "rcmm.menu.items")
        defaults.set(true, forKey: "rcmm.copyPath.enabled")

        let loaded = service.loadEntries()

        #expect(loaded.count == 3)
        if loaded.count == 3 {
            #expect(loaded[0].displayName == "Warp")
            #expect(loaded[0].isEnabled == true)
            #expect(loaded[1].displayName == "Cursor")
            #expect(loaded[1].isEnabled == false)
            #expect(loaded[2].displayName == "拷贝路径")
            #expect(loaded[2].isBuiltIn == true)
        }
        #expect(defaults.data(forKey: SharedKeys.menuEntries) != nil)
        cleanup()
    }

    @Test("保存 unified entries 时同步镜像 legacy keys")
    func saveEntriesMirrorsLegacyKeys() throws {
        let entries: [MenuEntry] = [
            .custom(MenuItemConfig(appName: "Warp", appPath: "/Applications/Warp.app")),
            .builtIn(BuiltInMenuItem(type: .copyPath, isEnabled: false)),
            .custom(
                MenuItemConfig(
                    appName: "Code",
                    appPath: "/Applications/Visual Studio Code.app",
                    customCommand: "git pull",
                    executionMode: .currentDirectory,
                    isEnabled: false
                )
            ),
        ]

        service.saveEntries(entries)

        let legacyCopyPathEnabled = defaults.bool(forKey: "rcmm.copyPath.enabled")
        #expect(legacyCopyPathEnabled == false)

        guard let legacyData = defaults.data(forKey: "rcmm.menu.items") else {
            Issue.record("legacy menu items should be mirrored")
            cleanup()
            return
        }

        let legacyItems = try JSONDecoder().decode([LegacyMenuItemConfig].self, from: legacyData)
        #expect(legacyItems.count == 2)
        #expect(legacyItems[0].appName == "Warp")
        #expect(legacyItems[0].sortOrder == 0)
        #expect(legacyItems[0].isEnabled == true)
        #expect(legacyItems[1].appName == "Code")
        #expect(legacyItems[1].sortOrder == 1)
        #expect(legacyItems[1].executionMode == .currentDirectory)
        #expect(legacyItems[1].isEnabled == false)
        cleanup()
    }

    @Test("保存 entries 时保留未知 envelope")
    func saveEntriesPreservesUnknownEnvelopes() throws {
        let json = """
        [
          {
            "type": "future",
            "payload": {
              "id": "future-id",
              "name": "Future Entry",
              "enabled": true
            }
          }
        ]
        """
        defaults.set(Data(json.utf8), forKey: SharedKeys.menuEntries)

        service.saveEntries([
            .custom(MenuItemConfig(appName: "Terminal", appPath: "/t")),
        ])

        let envelopes = service.loadEntryEnvelopes()
        #expect(envelopes.count == 2)
        #expect(envelopes.compactMap(\.entry).count == 1)
        #expect(envelopes.contains { $0.isUnknown })
        #expect(service.loadEntries().map(\.displayName) == ["Terminal"])
        cleanup()
    }

    @Test("合并新建文件模板 fingerprint 时不覆盖当前用户配置")
    func mergeNewFileTemplateFingerprintsPreservesCurrentEntries() {
        let menuID = UUID(uuidString: "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa")!
        let matchingTemplateID = UUID(uuidString: "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb")!
        let deletedTemplateID = UUID(uuidString: "cccccccc-cccc-cccc-cccc-cccccccccccc")!
        let fingerprint = NewFileTemplateFingerprint(
            path: "/tmp/template.docx",
            fileSize: 10,
            modificationTime: 20
        )
        let currentEntries: [MenuEntry] = [
            .newFile(NewFileMenuConfig(
                id: menuID,
                name: "用户已改名",
                templates: [
                    NewFileTemplateConfig(
                        id: matchingTemplateID,
                        displayName: "word",
                        fileExtension: "docx",
                        creationMode: .copyTemplate,
                        templatePath: "/tmp/template.docx"
                    ),
                ]
            )),
            .custom(MenuItemConfig(appName: "用户新增", appPath: "/Applications/User.app")),
        ]
        let staleRefreshedEntries: [MenuEntry] = [
            .newFile(NewFileMenuConfig(
                id: menuID,
                name: "旧名称",
                templates: [
                    NewFileTemplateConfig(
                        id: matchingTemplateID,
                        displayName: "word",
                        fileExtension: "docx",
                        creationMode: .copyTemplate,
                        templatePath: "/tmp/template.docx",
                        templateFingerprint: fingerprint
                    ),
                    NewFileTemplateConfig(
                        id: deletedTemplateID,
                        displayName: "旧模板",
                        fileExtension: "docx",
                        creationMode: .copyTemplate,
                        templatePath: "/tmp/template.docx",
                        templateFingerprint: fingerprint
                    ),
                ]
            )),
        ]
        service.saveEntries(currentEntries)

        let didMerge = service.mergeNewFileTemplateFingerprints(from: staleRefreshedEntries)

        #expect(didMerge)
        let loaded = service.loadEntries()
        #expect(loaded.map(\.displayName) == ["用户已改名", "用户新增"])
        guard case .newFile(let config) = loaded.first else {
            Issue.record("Expected new file menu")
            cleanup()
            return
        }
        #expect(config.templates.map(\.id) == [matchingTemplateID])
        #expect(config.templates.first?.templateFingerprint == fingerprint)
        cleanup()
    }

    @Test("未知 unified entries 不触发 legacy 迁移")
    func unknownUnifiedEntriesDoNotMigrateLegacyKeys() throws {
        let legacyItems = [
            LegacyMenuItemConfig(
                id: UUID(),
                appName: "Legacy",
                bundleId: nil,
                appPath: "/legacy",
                customCommand: nil,
                executionMode: nil,
                sortOrder: 0,
                isEnabled: true
            ),
        ]
        let json = """
        [
          {
            "type": "future",
            "payload": { "id": "future-id" }
          }
        ]
        """
        defaults.set(try JSONEncoder().encode(legacyItems), forKey: "rcmm.menu.items")
        defaults.set(Data(json.utf8), forKey: SharedKeys.menuEntries)

        let loaded = service.loadEntries()

        #expect(loaded.isEmpty)
        cleanup()
    }

    @Test("菜单展示方式缺失时默认平铺")
    func defaultMenuPresentationModeIsFlat() {
        #expect(service.loadMenuPresentationMode() == .flat)
        cleanup()
    }

    @Test("菜单展示方式可保存和读取")
    func saveAndLoadMenuPresentationMode() {
        service.saveMenuPresentationMode(.nestedUnderRCMM)
        #expect(service.loadMenuPresentationMode() == .nestedUnderRCMM)
        cleanup()
    }

    @Test("菜单展示方式无效值回退平铺")
    func invalidMenuPresentationModeFallsBackToFlat() {
        defaults.set("unknown", forKey: SharedKeys.menuPresentationMode)
        #expect(service.loadMenuPresentationMode() == .flat)
        cleanup()
    }
}

@Suite("配置故障保护")
struct ConfigurationFailureRegressionTests {
    @Test("未知内置类型导致解码失败时禁止覆盖原始配置")
    func malformedEntryCannotBeOverwritten() {
        let suite = "corrupt.config.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let original = Data(#"[{"type":"builtIn","payload":{"type":"futureBuiltin","isEnabled":true}}]"#.utf8)
        defaults.set(original, forKey: SharedKeys.menuEntries)
        let service = SharedConfigService(defaults: defaults)
        service.saveEntries([.builtIn(BuiltInMenuItem(type: .copyPath, isEnabled: true))])
        #expect(defaults.data(forKey: SharedKeys.menuEntries) == original)
    }
}

@Suite("模板元数据事务回归", .serialized)
struct MetadataTransactionRegressionTests {
    @Test("元数据读取被暂停时，并发用户保存仍能保留全部编辑")
    func concurrentEditSurvivesMetadataMerge() throws {
        let suite = "metadata.transaction.\(UUID())"
        let defaults = PausingDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let service = SharedConfigService(defaults: defaults)
        var template = NewFileTemplateConfig(displayName: "txt", fileExtension: "txt", creationMode: .copyTemplate, templatePath: "/tmp/source.txt")
        let menu = NewFileMenuConfig(templates: [template])
        service.saveEntries([.newFile(menu)])
        template.templateFingerprint = NewFileTemplateFingerprint(path: "/tmp/source.txt", fileSize: 4, modificationTime: 1)
        var refreshed = menu
        refreshed.templates = [template]
        let refreshedEntries: [MenuEntry] = [.newFile(refreshed)]
        let savedEntries: [MenuEntry] = [.newFile(menu), .custom(MenuItemConfig(appName: "用户新增", appPath: "/new"))]
        defaults.pauseNextRead()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global().async {
            service.mergeNewFileTemplateFingerprints(from: refreshedEntries)
            group.leave()
        }
        let began = defaults.readStarted.wait(timeout: .now() + 3)
        #expect(began == .success)
        let writeFinished = DispatchSemaphore(value: 0)
        group.enter()
        DispatchQueue.global().async {
            service.saveEntries(savedEntries)
            writeFinished.signal()
            group.leave()
        }
        // On the old implementation the user save completes while the stale read is held.
        // With a transaction it waits until the metadata merge releases the lock.
        _ = writeFinished.wait(timeout: .now() + 0.1)
        defaults.resumeRead.signal()
        group.wait()
        #expect(service.loadEntries().map(\.displayName) == savedEntries.map(\.displayName))
    }
}

private final class PausingDefaults: UserDefaults, @unchecked Sendable {
    let readStarted = DispatchSemaphore(value: 0)
    let resumeRead = DispatchSemaphore(value: 0)
    private let stateLock = NSLock()
    private var shouldPause = false
    func pauseNextRead() { stateLock.lock(); shouldPause = true; stateLock.unlock() }
    private func pauseIfNeeded() {
        stateLock.lock()
        let pause = shouldPause
        shouldPause = false
        stateLock.unlock()
        if pause { readStarted.signal(); _ = resumeRead.wait(timeout: .now() + 5) }
    }
    override func dictionaryRepresentation() -> [String: Any] {
        let snapshot = super.dictionaryRepresentation()
        pauseIfNeeded()
        return snapshot
    }
    override func object(forKey key: String) -> Any? {
        let value = super.object(forKey: key)
        if key == SharedKeys.menuEntries { pauseIfNeeded() }
        return value
    }
}
