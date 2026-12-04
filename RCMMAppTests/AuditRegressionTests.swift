import Foundation
import Testing
import RCMMShared
@testable import rcmm

@Suite("审计修复回归", .serialized)
@MainActor
struct AuditRegressionTests {
    @Test("测试宿主的默认模型不启动真实服务")
    func testHostUsesIsolatedModel() {
        #expect(AppModel.isRunningTests)
        let model = AppModel()
        #expect(model.appCoordinator.publishTask == nil)
        #expect(!model.extensionHealthMonitor.isMonitoring)
        #expect(model.appCoordinator.configStore.configurationError == nil)
    }

    @Test("迁移失败时不初始化或发布默认配置")
    func failedMigrationBlocksInitialization() throws {
        let h = try PipelineHarness()
        defer { h.cleanup() }
        let store = MenuConfigStore(configService: h.configService, publishStore: h.publishStore,
                                    errorQueue: h.errorQueue, initializationError: "migration failed")
        let coordinator = h.makeCoordinator(configStore: store, startsServices: true)
        #expect(coordinator.publishTask == nil)
        #expect(!h.configService.hasSavedEntriesData)
        #expect(!store.saveEntries())
        #expect(!h.configService.hasSavedEntriesData)
    }

    @Test("损坏的菜单数据不触发默认值初始化或脚本清理")
    func corruptConfigurationIsPreserved() async throws {
        let h = try PipelineHarness()
        defer { h.cleanup() }
        let original = Data(#"[{"type":"builtIn","payload":{"type":"futureBuiltin","isEnabled":true}}]"#.utf8)
        h.defaults.set(original, forKey: SharedKeys.menuEntries)
        let script = h.scriptsDirectory.appendingPathComponent("keep.scpt")
        try Data("keep".utf8).write(to: script)
        let store = h.makeConfigStore()
        #expect(store.configurationError != nil)
        let result = await h.pipeline.publishCurrentConfiguration()
        #expect(result.configurationError != nil)
        #expect(h.defaults.data(forKey: SharedKeys.menuEntries) == original)
        #expect(try Data(contentsOf: script) == Data("keep".utf8))
        #expect(h.compiler.compiledSources.isEmpty)
        #expect(h.iconPublisher.publishedEntries.isEmpty)
    }

    @Test("合法空配置保持为空")
    func emptyConfigurationDoesNotBecomeDefaults() throws {
        let h = try PipelineHarness()
        defer { h.cleanup() }
        h.configService.saveEntries([])
        #expect(h.makeConfigStore().menuEntries.isEmpty)
        #expect(h.configService.loadEntries().isEmpty)
    }

    @Test("模板名称校验包含其他模板，文本内容保留首尾空白")
    func draftValidationAndTextPreservation() async throws {
        let h = try PipelineHarness()
        defer { h.cleanup() }
        let first = NewFileTemplateConfig(displayName: "first", fileExtension: "txt", creationMode: .textContent)
        let second = NewFileTemplateConfig(displayName: "second", fileExtension: "txt", creationMode: .emptyFile)
        let menu = NewFileMenuConfig(templates: [first, second])
        h.configService.saveEntries([.newFile(menu)])
        let coordinator = h.makeCoordinator()
        let drafts = SettingsDraftStore(coordinator: coordinator)
        let key = SettingsDraftStore.Key.template(menuID: menu.id, templateID: first.id)
        var edited = first
        edited.displayName = second.displayName
        drafts.updateTemplate(edited, menuID: menu.id)
        #expect(!drafts.canSave(key))
        #expect(drafts.issues(for: key).contains { $0.code == .duplicateTemplateName })
        edited.displayName = first.displayName
        edited.initialContent = "\tcommand\n"
        drafts.updateTemplate(edited, menuID: menu.id)
        #expect(drafts.save(key))
        await coordinator.waitForCurrentPublication()
        let loaded = try #require(h.configService.loadEntries().compactMap { entry -> NewFileMenuConfig? in
            if case .newFile(let menu) = entry { return menu }; return nil
        }.first)
        #expect(loaded.templates.first?.initialContent == "\tcommand\n")
        #expect(loaded.templates[1] == second)
    }

    @Test("写盘失败保留草稿、回滚已保存状态并停止发布")
    func failedSaveRetainsDraft() async throws {
        let h = try PipelineHarness()
        defer { h.cleanup() }
        let url = h.temporaryRoot.appendingPathComponent("config.plist")
        let service = SharedConfigService(preferences: SharedPreferencesStore(propertyListURL: url))
        let item = MenuItemConfig(appName: "Command", appPath: "", customCommand: "pwd", executionMode: .currentDirectory)
        try service.saveEntriesOrThrow([.custom(item)])
        let store = MenuConfigStore(configService: service, publishStore: h.publishStore, errorQueue: h.errorQueue)
        let coordinator = AppCoordinator(configStore: store, scriptCompilationPipeline: h.pipeline, startsServices: false)
        let drafts = SettingsDraftStore(coordinator: coordinator)
        let key = SettingsDraftStore.Key.command(item.id)
        var edited = item
        edited.customCommand = "ls"
        drafts.updateCommand(edited)
        try FileManager.default.removeItem(at: url)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        #expect(!drafts.save(key))
        await Task.yield()
        #expect(drafts.hasChanges(key))
        #expect(drafts.command(for: item).customCommand == "ls")
        #expect(store.menuEntries.contains(.custom(item)))
        #expect(store.configurationError != nil)
        #expect(coordinator.publishTask == nil)
        #expect(h.compiler.compiledSources.isEmpty)
    }

    @Test("旧版仅有菜单数组和复制路径开关的配置完整迁移")
    func migrationCopiesLegacyMenuItems() throws {
        let h = try PipelineHarness()
        defer { h.cleanup() }
        let oldURL = h.temporaryRoot.appendingPathComponent("old.plist")
        let newURL = h.temporaryRoot.appendingPathComponent("new.plist")
        let old = SharedPreferencesStore(propertyListURL: oldURL)
        let item = MenuItemConfig(appName: "Legacy", appPath: "/legacy.app")
        old.set(try JSONEncoder().encode([item]), forKey: SharedKeys.legacyMenuItems)
        old.set(false, forKey: SharedKeys.legacyCopyPathEnabled)
        let destination = SharedPreferencesStore(propertyListURL: newURL)
        let migration = ConfigurationMigrationService(destination: destination, legacyURL: { oldURL })
        #expect(migration.migrateIfNeeded())
        let entries = try SharedConfigService(preferences: destination).loadEntriesOrThrow()
        #expect(entries == [.custom(item), .builtIn(BuiltInMenuItem(type: .copyPath, isEnabled: false))])
        #expect(destination.bool(forKey: "rcmm.migration.completed"))
        // A failed destination must remain retryable.
        let blocked = h.temporaryRoot.appendingPathComponent("blocked.plist")
        try FileManager.default.createDirectory(at: blocked, withIntermediateDirectories: false)
        let blockedStore = SharedPreferencesStore(propertyListURL: blocked)
        #expect(!ConfigurationMigrationService(destination: blockedStore, legacyURL: { oldURL }).migrateIfNeeded())
        try FileManager.default.removeItem(at: blocked)
        #expect(!blockedStore.bool(forKey: "rcmm.migration.completed"))
        #expect(ConfigurationMigrationService(destination: blockedStore, legacyURL: { oldURL }).migrateIfNeeded())
    }

    @Test("旧版内置 Shell 模板迁移为安全引用")
    func unsafePresetIsMigrated() throws {
        let h = try PipelineHarness()
        defer { h.cleanup() }
        let composite = CompositeMenuItemConfig(name: "Preset", steps: [
            CompositeCommandStep(kind: .shell, name: "Path", commandTemplate: #"echo "当前目标：{path}""#)
        ])
        h.configService.saveEntries([.composite(composite)])
        let store = h.makeConfigStore()
        let entry = try #require(store.menuEntries.first { $0.id == composite.id.uuidString })
        guard case .composite(let saved) = entry else { Issue.record("Expected composite"); return }
        #expect(saved.steps[0].commandTemplate == "printf '当前目标：%s\\n' {path}")
        #expect(!MenuEntryEvaluator.evaluate(entry).scriptBacked.isEmpty)
    }

    @Test("自定义 app 和用户目录终端采用实际应用路径并安全引用")
    func customAndTerminalPathsAreQuoted() throws {
        for bundle in [nil, "org.alacritty", "net.kovidgoyal.kitty", "com.github.wez.wezterm"] as [String?] {
            let path = "/Users/test/Applications/My Terminal.app"
            let item = MenuItemConfig(appName: "Terminal", bundleId: bundle, appPath: path,
                customCommand: bundle == nil ? "printf '%s\\n' {app} {path}" : nil)
            let entry = MenuEntry.custom(item)
            let script = try #require(MenuEntryEvaluator.evaluate(entry).scriptBacked.first)
            let source = try ScriptSourceGenerator().generate(for: entry, scriptBackedEntry: script)
            #expect(source.contains("quoted form of \"\(path)\""))
            #expect(!source.contains("\"/Applications/"))
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).scpt")
            defer { try? FileManager.default.removeItem(at: url) }
            try AppleScriptCompiler().compile(source: source, outputURL: url)
        }
    }

    @Test("相同配置复用脚本；缺失资源、失败状态或配置变更会重建")
    func incrementalCompilationRepairsMissingArtifacts() async throws {
        let h = try PipelineHarness()
        defer { h.cleanup() }
        let resource = h.temporaryRoot.appendingPathComponent("template.txt")
        try Data("template".utf8).write(to: resource)
        let template = NewFileTemplateConfig(displayName: "txt", fileExtension: "txt", creationMode: .copyTemplate, templatePath: resource.path)
        let menu = NewFileMenuConfig(templates: [template])
        h.configService.saveEntries([.newFile(menu)])
        let first = await h.pipeline.publishCurrentConfiguration()
        let id = try #require(first.results.first?.entryID)
        #expect(first.results.first?.status == .current)
        _ = await h.pipeline.publishCurrentConfiguration()
        #expect(h.compiler.compiledSources.count == 1)
        try FileManager.default.removeItem(at: h.scriptsDirectory.appendingPathComponent("\(id).scpt"))
        _ = await h.pipeline.publishCurrentConfiguration()
        #expect(h.compiler.compiledSources.count == 2)
        let publishedResource = h.scriptsDirectory.appendingPathComponent(NewFileScriptBuilder.templateResourceName(for: id, fileExtension: "txt"))
        try FileManager.default.removeItem(at: publishedResource)
        _ = await h.pipeline.publishCurrentConfiguration()
        #expect(h.compiler.compiledSources.count == 3)
        h.publishStore.upsert(ScriptPublishState(entryID: id, status: .compileFailed, fingerprint: first.results[0].fingerprint))
        _ = await h.pipeline.publishCurrentConfiguration()
        #expect(h.compiler.compiledSources.count == 4)
        // A pre-fix fingerprint cannot reuse an old generated script.
        h.publishStore.upsert(ScriptPublishState(entryID: id, status: .current, fingerprint: "old-source-version"))
        _ = await h.pipeline.publishCurrentConfiguration()
        #expect(h.compiler.compiledSources.count == 5)
        var edited = menu
        edited.templates[0].baseName = "Renamed"
        h.configService.saveEntries([.newFile(edited)])
        _ = await h.pipeline.publishCurrentConfiguration()
        #expect(h.compiler.compiledSources.count == 6)
        h.errorQueue.upsert(ErrorRecord(source: "extension", message: "cannot load existing file",
                                       key: "script.\(id).scriptLoad", kind: .scriptLoad))
        _ = await h.pipeline.publishCurrentConfiguration()
        #expect(h.compiler.compiledSources.count == 7)
    }
}
