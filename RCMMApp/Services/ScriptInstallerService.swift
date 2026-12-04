import Foundation
import os.log
import RCMMShared

enum ScriptSyncStatus: Hashable, Sendable {
    case current
    case failed
    case stale
}

struct ScriptSyncResult: Hashable, Sendable {
    let entryID: String
    let displayName: String
    let fingerprint: String
    let status: ScriptSyncStatus
    let errorSummary: String?
}

final class ScriptInstallerService {
    private(set) var configurationError: String?
    private let logger = Logger(
        subsystem: "com.sunven.rcmm",
        category: "script"
    )

    private let compiler: AppleScriptCompiling
    private let sourceGenerator: ScriptSourceGenerator
    private let publishStore: ScriptPublishStore
    private let errorQueue: SharedErrorQueue
    private let configService: SharedConfigService
    private let fileManager: FileManager
    private let extensionBundleID: String
    private let scriptsDirectoryOverride: URL?

    init(
        compiler: AppleScriptCompiling = AppleScriptCompiler(),
        sourceGenerator: ScriptSourceGenerator = ScriptSourceGenerator(),
        publishStore: ScriptPublishStore = ScriptPublishStore(),
        errorQueue: SharedErrorQueue = SharedErrorQueue(),
        configService: SharedConfigService = SharedConfigService(),
        fileManager: FileManager = .default,
        extensionBundleID: String = RuntimeConfiguration.finderExtensionBundleID,
        scriptsDirectory: URL? = nil
    ) {
        self.compiler = compiler
        self.sourceGenerator = sourceGenerator
        self.publishStore = publishStore
        self.errorQueue = errorQueue
        self.configService = configService
        self.fileManager = fileManager
        self.extensionBundleID = extensionBundleID
        self.scriptsDirectoryOverride = scriptsDirectory
    }

    private var scriptsDirectory: URL {
        if let scriptsDirectoryOverride {
            return scriptsDirectoryOverride
        }

        return SharedPaths.extensionScriptsDirectory(
            finderExtensionBundleID: extensionBundleID
        )
    }

    /// 同步脚本文件：删除多余脚本，编译当前脚本，并写入 Finder 可读的发布状态。
    @discardableResult
    func syncScripts(with entries: [MenuEntry]) -> [ScriptSyncResult] {
        configurationError = nil
        let hadSavedEntriesData = configService.hasSavedEntriesData
        let savedEntries: [MenuEntry]
        do { savedEntries = try configService.loadEntriesOrThrow() }
        catch {
            configurationError = "读取配置失败，保留已发布资源：\(error.localizedDescription)"
            logger.error("\(self.configurationError ?? "")")
            return []
        }
        let entriesToSync = hadSavedEntriesData ? savedEntries : entries
        let refreshedEntries = NewFileTemplateMetadataPolicy.refreshingTemplateFingerprints(
            in: entriesToSync
        )
        if refreshedEntries != entriesToSync {
            do {
                try persistRefreshedNewFileTemplateFingerprints(
                    refreshedEntries,
                    hadSavedEntriesData: hadSavedEntriesData
                )
            } catch {
                configurationError = "保存模板信息失败，已停止发布：\(error.localizedDescription)"
                logger.error("\(self.configurationError ?? "")")
                return []
            }
        }
        let scriptBackedEntries = refreshedEntries.flatMap { entry -> [(MenuEntry, ScriptBackedMenuEntry)] in
            MenuEntryEvaluator.evaluate(entry).scriptBacked.map { scriptBackedEntry in
                (entry, scriptBackedEntry)
            }
        }
        let expectedIDs = Set(scriptBackedEntries.map(\.1.id))
        let currencyValidator = ScriptCurrencyValidator(configService: configService)

        do {
            try fileManager.createDirectory(
                at: scriptsDirectory,
                withIntermediateDirectories: true
            )
        } catch {
            let summary = "创建脚本目录失败: \(error.localizedDescription)"
            logger.error("\(summary)")
            return scriptBackedEntries.map { entry, scriptBackedEntry in
                recordFailure(
                    entry: entry,
                    scriptBackedEntry: scriptBackedEntry,
                    error: error,
                    kind: .scriptPublish,
                    currencyValidator: currencyValidator
                )
            }
        }

        removeObsoleteScripts(expectedIDs: expectedIDs)
        publishStore.removeAll(except: expectedIDs)

        let loadFailures = Set(errorQueue.loadAll().filter { $0.kind == .scriptLoad }.compactMap(\.runtimeScriptID))
        return scriptBackedEntries.map { entry, scriptBackedEntry in
            syncScript(
                for: entry,
                scriptBackedEntry: scriptBackedEntry,
                currencyValidator: currencyValidator,
                forceRebuild: loadFailures.contains(scriptBackedEntry.id)
            )
        }
    }

    private func syncScript(
        for entry: MenuEntry,
        scriptBackedEntry: ScriptBackedMenuEntry,
        currencyValidator: ScriptCurrencyValidator,
        forceRebuild: Bool
    ) -> ScriptSyncResult {
        guard currencyValidator.isStillCurrent(scriptBackedEntry) else {
            logger.debug("跳过过期脚本同步结果: \(scriptBackedEntry.id, privacy: .public)")
            return staleResult(for: scriptBackedEntry)
        }

        let finalURL = scriptURL(for: scriptBackedEntry.id)
        if !forceRebuild, let state = publishStore.state(for: scriptBackedEntry.id),
           state.status == .current, state.fingerprint == scriptBackedEntry.fingerprint,
           artifactsExist(for: entry, script: scriptBackedEntry),
           currencyValidator.isStillCurrent(scriptBackedEntry) {
            removePublishErrors(for: scriptBackedEntry.id)
            return ScriptSyncResult(entryID: scriptBackedEntry.id, displayName: scriptBackedEntry.displayName,
                                    fingerprint: scriptBackedEntry.fingerprint, status: .current, errorSummary: nil)
        }
        let tempURL = scriptsDirectory
            .appendingPathComponent(".\(scriptBackedEntry.id).\(UUID().uuidString)")
            .appendingPathExtension("scpt")

        let source: String
        do {
            source = try sourceGenerator.generate(
                for: entry,
                scriptBackedEntry: scriptBackedEntry
            )
        } catch {
            try? fileManager.removeItem(at: finalURL)
            return recordFailure(
                    entry: entry,
                    scriptBackedEntry: scriptBackedEntry,
                    error: error,
                    kind: .scriptCompile,
                    currencyValidator: currencyValidator
                )
            }

        do {
            try compiler.compile(source: source, outputURL: tempURL)
        } catch {
            try? fileManager.removeItem(at: tempURL)
            try? fileManager.removeItem(at: finalURL)
            return recordFailure(
                    entry: entry,
                    scriptBackedEntry: scriptBackedEntry,
                    error: error,
                    kind: .scriptCompile,
                    currencyValidator: currencyValidator
                )
            }

        guard currencyValidator.isStillCurrent(scriptBackedEntry) else {
            try? fileManager.removeItem(at: tempURL)
            logger.debug("丢弃过期脚本编译结果: \(scriptBackedEntry.id, privacy: .public)")
            return staleResult(for: scriptBackedEntry)
        }

        do {
            try publishArtifacts(
                entry: entry,
                scriptBackedEntry: scriptBackedEntry,
                tempScriptURL: tempURL,
                finalScriptURL: finalURL
            )
            try publishStore.upsertOrThrow(
                ScriptPublishState(
                    entryID: scriptBackedEntry.id,
                    status: .current,
                    fingerprint: scriptBackedEntry.fingerprint
                )
            )
            removePublishErrors(for: scriptBackedEntry.id)

            logger.info("脚本发布成功: \(scriptBackedEntry.displayName, privacy: .public)")
            return ScriptSyncResult(
                entryID: scriptBackedEntry.id,
                displayName: scriptBackedEntry.displayName,
                fingerprint: scriptBackedEntry.fingerprint,
                status: .current,
                errorSummary: nil
            )
        } catch {
            try? fileManager.removeItem(at: tempURL)
            try? fileManager.removeItem(at: finalURL)
            return recordFailure(
                entry: entry,
                scriptBackedEntry: scriptBackedEntry,
                error: error,
                kind: .scriptPublish,
                currencyValidator: currencyValidator
            )
        }
    }

    private func artifactsExist(for entry: MenuEntry, script: ScriptBackedMenuEntry) -> Bool {
        func isRegularFile(_ url: URL) -> Bool {
            (try? fileManager.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType) == .typeRegular
        }
        guard isRegularFile(scriptURL(for: script.id)) else { return false }
        if case .newFile(let menu) = entry,
           case .newFileTemplate(_, let id) = script.source,
           let template = menu.templates.first(where: { $0.id == id }), template.creationMode == .copyTemplate {
            return isRegularFile(scriptsDirectory.appendingPathComponent(
                NewFileScriptBuilder.templateResourceName(for: script.id, fileExtension: template.fileExtension)
            ))
        }
        return true
    }

    private func publishArtifacts(
        entry: MenuEntry,
        scriptBackedEntry: ScriptBackedMenuEntry,
        tempScriptURL: URL,
        finalScriptURL: URL
    ) throws {
        let templateResource = try prepareTemplateResourceIfNeeded(
            entry: entry,
            scriptBackedEntry: scriptBackedEntry
        )

        do {
            try publishFile(tempURL: tempScriptURL, finalURL: finalScriptURL)
            if let templateResource {
                try publishFile(
                    tempURL: templateResource.tempURL,
                    finalURL: templateResource.finalURL
                )
                removeTemplateResources(
                    for: scriptBackedEntry.id,
                    keeping: templateResource.resourceName
                )
            }
        } catch {
            if let templateResource {
                try? fileManager.removeItem(at: templateResource.tempURL)
            }
            throw error
        }
    }

    private func prepareTemplateResourceIfNeeded(
        entry: MenuEntry,
        scriptBackedEntry: ScriptBackedMenuEntry
    ) throws -> PendingTemplateResource? {
        guard case .newFile(let config) = entry,
              case .newFileTemplate(_, let templateID) = scriptBackedEntry.source,
              let template = config.templates.first(where: { $0.id == templateID }),
              template.creationMode == .copyTemplate else {
            removeTemplateResources(for: scriptBackedEntry.id, keeping: nil)
            return nil
        }

        guard let sourcePath = template.templatePath?
            .trimmingCharacters(in: .whitespacesAndNewlines),
            !sourcePath.isEmpty else {
            throw NSError(
                domain: "ScriptInstallerService",
                code: 10,
                userInfo: [NSLocalizedDescriptionKey: "复制模板缺少源文件路径"]
            )
        }

        let resourceName = NewFileScriptBuilder.templateResourceName(
            for: scriptBackedEntry.id,
            fileExtension: template.fileExtension
        )
        let finalURL = scriptsDirectory.appendingPathComponent(resourceName)
        let tempURL = scriptsDirectory
            .appendingPathComponent(".\(resourceName).\(UUID().uuidString)")

        try fileManager.copyItem(
            at: URL(fileURLWithPath: sourcePath),
            to: tempURL
        )

        return PendingTemplateResource(
            tempURL: tempURL,
            finalURL: finalURL,
            resourceName: resourceName
        )
    }

    private func publishFile(tempURL: URL, finalURL: URL) throws {
        if fileManager.fileExists(atPath: finalURL.path) {
            _ = try fileManager.replaceItemAt(
                finalURL,
                withItemAt: tempURL,
                backupItemName: nil,
                options: [.usingNewMetadataOnly]
            )
        } else {
            try fileManager.moveItem(at: tempURL, to: finalURL)
        }
    }

    private func staleResult(for scriptBackedEntry: ScriptBackedMenuEntry) -> ScriptSyncResult {
        ScriptSyncResult(
            entryID: scriptBackedEntry.id,
            displayName: scriptBackedEntry.displayName,
            fingerprint: scriptBackedEntry.fingerprint,
            status: .stale,
            errorSummary: nil
        )
    }

    private func recordFailure(
        entry: MenuEntry,
        scriptBackedEntry: ScriptBackedMenuEntry,
        error: Error,
        kind: ErrorRecordKind,
        currencyValidator: ScriptCurrencyValidator
    ) -> ScriptSyncResult {
        guard currencyValidator.isStillCurrent(scriptBackedEntry) else {
            return staleResult(for: scriptBackedEntry)
        }

        let summary = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        publishStore.upsert(
            ScriptPublishState(
                entryID: scriptBackedEntry.id,
                status: .compileFailed,
                fingerprint: scriptBackedEntry.fingerprint,
                errorSummary: summary
            )
        )

        errorQueue.upsert(
            ErrorRecord(
                source: "app",
                message: failureMessage(kind: kind, summary: summary),
                context: entry.displayName,
                key: errorKey(
                    entryID: scriptBackedEntry.id,
                    fingerprint: scriptBackedEntry.fingerprint,
                    kind: kind
                ),
                kind: kind
            )
        )

        logger.error("脚本发布失败: \(scriptBackedEntry.displayName, privacy: .public): \(summary, privacy: .public)")
        return ScriptSyncResult(
            entryID: scriptBackedEntry.id,
            displayName: scriptBackedEntry.displayName,
            fingerprint: scriptBackedEntry.fingerprint,
            status: .failed,
            errorSummary: summary
        )
    }

    private func removeObsoleteScripts(expectedIDs: Set<String>) {
        let existingScripts = (try? fileManager.contentsOfDirectory(
            at: scriptsDirectory,
            includingPropertiesForKeys: nil
        )) ?? []

        for scriptURL in existingScripts {
            let obsoleteID: String?
            if scriptURL.pathExtension == "scpt" {
                obsoleteID = scriptURL.deletingPathExtension().lastPathComponent
            } else if let id = templateResourceScriptID(from: scriptURL) {
                obsoleteID = id
            } else {
                obsoleteID = nil
            }

            guard let id = obsoleteID, !expectedIDs.contains(id) else { continue }
            do {
                try fileManager.removeItem(at: scriptURL)
                publishStore.remove(entryID: id)
                logger.info("删除多余脚本资源: \(id, privacy: .public)")
            } catch {
                logger.warning("删除多余脚本资源失败: \(id, privacy: .public): \(error.localizedDescription)")
            }
        }
    }

    private func removeTemplateResources(for scriptID: String, keeping resourceName: String?) {
        let existingScripts = (try? fileManager.contentsOfDirectory(
            at: scriptsDirectory,
            includingPropertiesForKeys: nil
        )) ?? []

        for url in existingScripts {
            guard templateResourceScriptID(from: url) == scriptID,
                  url.lastPathComponent != resourceName else {
                continue
            }
            try? fileManager.removeItem(at: url)
        }
    }

    private func templateResourceScriptID(from url: URL) -> String? {
        let name = url.lastPathComponent
        guard let range = name.range(of: ".template") else {
            return nil
        }
        let id = String(name[..<range.lowerBound])
        return id.isEmpty ? nil : id
    }

    private func scriptURL(for entryID: String) -> URL {
        scriptsDirectory
            .appendingPathComponent(entryID)
            .appendingPathExtension("scpt")
    }

    private func persistRefreshedNewFileTemplateFingerprints(
        _ refreshedEntries: [MenuEntry],
        hadSavedEntriesData: Bool
    ) throws {
        if hadSavedEntriesData || configService.hasSavedEntriesData {
            try configService.mergeNewFileTemplateFingerprintsOrThrow(from: refreshedEntries)
        } else {
            try configService.saveEntriesOrThrow(refreshedEntries)
        }
    }

    private func errorKey(
        entryID: String,
        fingerprint: String,
        kind: ErrorRecordKind
    ) -> String {
        "script.\(entryID).\(fingerprint).\(kind.rawValue)"
    }

    private func removePublishErrors(for entryID: String) {
        let keyPrefix = "script.\(entryID)."
        errorQueue.removeAll { record in
            guard let key = record.key,
                  key.hasPrefix(keyPrefix),
                  let kind = record.kind else {
                return false
            }
            return kind == .scriptCompile || kind == .scriptPublish
        }
    }

    private func failureMessage(kind: ErrorRecordKind, summary: String) -> String {
        switch kind {
        case .scriptCompile:
            return "脚本编译失败: \(summary)"
        case .scriptPublish:
            return "脚本发布失败: \(summary)"
        case .scriptLoad:
            return "脚本文件不存在或无法加载: \(summary)"
        case .scriptExecution:
            return "脚本执行失败: \(summary)"
        case .menuRouting:
            return "菜单路由失败: \(summary)"
        }
    }
}

private struct PendingTemplateResource {
    let tempURL: URL
    let finalURL: URL
    let resourceName: String
}

private final class ScriptCurrencyValidator {
    private let configService: SharedConfigService
    private var cachedModificationDate: Date?
    private var cachedCurrentScripts: Set<ScriptCurrencyKey> = []

    init(configService: SharedConfigService) {
        self.configService = configService
    }

    func isStillCurrent(_ scriptBackedEntry: ScriptBackedMenuEntry) -> Bool {
        refreshCacheIfNeeded()
        return cachedCurrentScripts.contains(
            ScriptCurrencyKey(
                id: scriptBackedEntry.id,
                fingerprint: scriptBackedEntry.fingerprint
            )
        )
    }

    private func refreshCacheIfNeeded() {
        let modificationDate = configService.modificationDate()
        if let modificationDate,
           cachedModificationDate == modificationDate {
            return
        }

        cachedCurrentScripts = Set(
            MenuEntryEvaluator.evaluate(
                NewFileTemplateMetadataPolicy.refreshingTemplateFingerprints(
                    in: configService.loadEntries()
                )
            )
                .map { ScriptCurrencyKey(id: $0.id, fingerprint: $0.fingerprint) }
        )
        cachedModificationDate = modificationDate
    }
}

private struct ScriptCurrencyKey: Hashable {
    let id: String
    let fingerprint: String
}
