import Foundation

/// Actor isolation serializes directory reads, writes and restoration. All work
/// inside an operation is synchronous so it cannot interleave at an await point.
actor SystemServicesService: SystemServicesManaging {
    private let commandRunner: any SystemCommandRunning
    private let preferences: any SystemServicePreferencesStoring
    private let pbs = URL(fileURLWithPath: "/System/Library/CoreServices/pbs")

    init(
        commandRunner: any SystemCommandRunning = SystemCommandRunner(),
        preferences: any SystemServicePreferencesStoring = SystemServicePreferencesStore()
    ) {
        self.commandRunner = commandRunner
        self.preferences = preferences
    }

    func load() throws -> [SystemServiceEntry] {
        let entries = try catalog()
        let records: [String: Any]
        do {
            records = try preferences.read()
        } catch {
            return entries.map { entry in
                var unknown = entry
                unknown.detail = error.localizedDescription
                return unknown
            }
        }
        let counts = Dictionary(grouping: entries, by: \.preferenceKey).mapValues(\.count)
        let defaults = preferences.readDefaultModes()
        return entries.map { entry in
            var result = entry
            guard counts[entry.preferenceKey] == 1 else {
                result.detail = "同名服务对应多个系统记录，请在系统设置中管理。"
                return result
            }
            result.state = SystemServicePreferences.state(
                record: records[entry.preferenceKey], defaultModes: defaults[entry.preferenceKey]
            )
            if result.state == .unknown {
                result.detail = "无法确定菜单启用状态，请刷新或打开系统服务设置。"
            }
            return result
        }
    }

    func setEnabled(_ enabled: Bool, service: SystemServiceEntry) throws {
        let matching = try catalog().filter { $0.preferenceKey == service.preferenceKey }
        guard matching.count == 1, matching[0].id == service.id else {
            throw SystemServiceManagementError("服务注册信息已变化，请刷新后重试。")
        }
        var records = try preferences.read()
        let defaultModes = preferences.readDefaultModes()[service.preferenceKey]
        let original = records[service.preferenceKey] as? [String: Any]
        guard SystemServicePreferences.state(
            record: records[service.preferenceKey], defaultModes: defaultModes
        ) != .unknown else {
            throw SystemServiceManagementError("无法确定服务的当前状态，请刷新后重试。")
        }
        let attempted = SystemServicePreferences.setting(enabled, in: original ?? [:])
        records[service.preferenceKey] = attempted
        do {
            try preferences.write(records)
            try refreshSystemMenus()
            let actual = try preferences.read()
            guard SystemServicePreferences.state(
                record: actual[service.preferenceKey], defaultModes: defaultModes
            ) == (enabled ? .enabled : .disabled) else {
                throw SystemServiceManagementError("系统读取结果与本次修改不一致。")
            }
        } catch {
            let cause = error.localizedDescription
            do {
                try restore(original: original, attempted: attempted, key: service.preferenceKey)
            } catch {
                throw SystemServiceManagementError("\(cause) 恢复结果暂时无法确认，请刷新或打开系统设置。")
            }
            throw SystemServiceManagementError("\(cause) 已尝试恢复本次修改，请查看重新读取的服务状态。")
        }
    }

    private func catalog() throws -> [SystemServiceEntry] {
        let result = try commandRunner.run(executable: pbs, arguments: ["-dump"])
        guard result.terminationStatus == 0 else {
            throw SystemServiceManagementError("无法读取系统服务目录，请刷新重试。")
        }
        return try SystemServiceCatalog.parse(result.stdout)
    }

    private func refreshSystemMenus() throws {
        let result = try commandRunner.run(executable: pbs, arguments: ["-update"])
        guard result.terminationStatus == 0 else {
            throw SystemServiceManagementError("系统服务菜单刷新失败。")
        }
    }

    private func restore(original: [String: Any]?, attempted: [String: Any], key: String) throws {
        var latest = try preferences.read()
        guard let current = latest[key] as? [String: Any] else { return }
        latest[key] = SystemServicePreferences.restoring(
            original: original, attempted: attempted, current: current
        )
        try preferences.write(latest)
        try refreshSystemMenus()
    }
}
