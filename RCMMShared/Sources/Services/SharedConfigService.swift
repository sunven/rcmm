import Foundation

public final class SharedConfigService: @unchecked Sendable {
    private let preferences: SharedPreferencesStore

    public init(defaults: UserDefaults? = nil) {
        preferences = SharedPreferencesStore(defaults: defaults)
    }

    public init(preferences: SharedPreferencesStore) { self.preferences = preferences }

    public func saveEntriesOrThrow(_ entries: [MenuEntry]) throws {
        try preferences.transaction { values in
            if values[SharedKeys.menuEntries] == nil { _ = try legacyEntries(values) }
            let unknown = try decodeEnvelopes(values).filter(\.isUnknown)
            try encode(entries, unknown: unknown, into: &values)
        }
    }

    @discardableResult
    public func saveEntries(_ entries: [MenuEntry]) -> Bool {
        do { try saveEntriesOrThrow(entries); return true }
        catch { NSLog("Menu configuration save failed: %@", error.localizedDescription); return false }
    }

    @discardableResult
    public func mergeNewFileTemplateFingerprintsOrThrow(from refreshedEntries: [MenuEntry]) throws -> Bool {
        try preferences.transaction { values in
            let envelopes = try decodeEnvelopes(values)
            let current = envelopes.compactMap(\.entry)
            let merged = NewFileTemplateMetadataPolicy.mergingTemplateFingerprints(from: refreshedEntries, into: current)
            guard merged != current else { return false }
            try encode(merged, unknown: envelopes.filter(\.isUnknown), into: &values)
            return true
        }
    }

    @discardableResult
    public func mergeNewFileTemplateFingerprints(from refreshedEntries: [MenuEntry]) -> Bool {
        do { return try mergeNewFileTemplateFingerprintsOrThrow(from: refreshedEntries) }
        catch { NSLog("Template metadata save failed: %@", error.localizedDescription); return false }
    }

    /// Used by initialization and publication: errors must not become an empty configuration.
    public func loadEntriesOrThrow() throws -> [MenuEntry] {
        let values = try preferences.snapshot()
        if values[SharedKeys.menuEntries] != nil { return try decodeEnvelopes(values).compactMap(\.entry) }
        // Legacy migration shares the normal write transaction, so a concurrent edit wins.
        let legacy = try legacyEntries(values)
        guard !legacy.isEmpty else { return [] }
        return try preferences.transaction { latest in
            if latest[SharedKeys.menuEntries] != nil { return try decodeEnvelopes(latest).compactMap(\.entry) }
            let entries = try legacyEntries(latest)
            try encode(entries, unknown: [], into: &latest)
            return entries
        }
    }

    public func loadEntries() -> [MenuEntry] {
        do { return try loadEntriesOrThrow() }
        catch { NSLog("Menu configuration read failed: %@", error.localizedDescription); return [] }
    }

    public func loadEntryEnvelopes() -> [MenuEntryEnvelope] {
        do { return try decodeEnvelopes(preferences.snapshot()) }
        catch { NSLog("Menu envelope read failed: %@", error.localizedDescription); return [] }
    }

    private func decodeEnvelopes(_ values: [String: Any]) throws -> [MenuEntryEnvelope] {
        guard let value = values[SharedKeys.menuEntries] else { return [] }
        guard let data = value as? Data else { throw CocoaError(.propertyListReadCorrupt) }
        do { return try JSONDecoder().decode([MenuEntryEnvelope].self, from: data) }
        catch {
            if let entries = try? JSONDecoder().decode([MenuEntry].self, from: data) {
                return entries.map(MenuEntryEnvelope.init(entry:))
            }
            throw error
        }
    }

    public var hasSavedEntriesData: Bool { preferences.object(forKey: SharedKeys.menuEntries) != nil }
    public func modificationDate() -> Date? { preferences.modificationDate() }

    public func saveMenuPresentationModeOrThrow(_ mode: MenuPresentationMode) throws {
        try preferences.transaction { $0[SharedKeys.menuPresentationMode] = mode.rawValue }
    }

    @discardableResult
    public func saveMenuPresentationMode(_ mode: MenuPresentationMode) -> Bool {
        do { try saveMenuPresentationModeOrThrow(mode); return true }
        catch { NSLog("Menu presentation save failed: %@", error.localizedDescription); return false }
    }

    public func loadMenuPresentationMode() -> MenuPresentationMode {
        guard let raw = preferences.string(forKey: SharedKeys.menuPresentationMode) else { return .flat }
        return MenuPresentationMode(rawValue: raw) ?? .flat
    }

    private func legacyEntries(_ values: [String: Any]) throws -> [MenuEntry] {
        var entries: [MenuEntry] = []
        if let value = values[SharedKeys.legacyMenuItems] {
            guard let data = value as? Data else { throw CocoaError(.propertyListReadCorrupt) }
            entries = try JSONDecoder().decode([MenuItemConfig].self, from: data).map(MenuEntry.custom)
        }
        if let enabled = values[SharedKeys.legacyCopyPathEnabled] as? Bool {
            entries.append(.builtIn(BuiltInMenuItem(type: .copyPath, isEnabled: enabled)))
        }
        return entries
    }

    private func encode(_ entries: [MenuEntry], unknown: [MenuEntryEnvelope], into values: inout [String: Any]) throws {
        values[SharedKeys.menuEntries] = try JSONEncoder().encode(entries.map(MenuEntryEnvelope.init(entry:)) + unknown)
        let customItems = entries.compactMap { entry -> MenuItemConfig? in
            if case .custom(let config) = entry { return config }
            return nil
        }
        let legacy = customItems.enumerated().map { LegacyMenuItemConfig(item: $0.element, sortOrder: $0.offset) }
        values[SharedKeys.legacyMenuItems] = try JSONEncoder().encode(legacy)
        values[SharedKeys.legacyCopyPathEnabled] = entries.contains {
            if case .builtIn(let item) = $0 { return item.type == .copyPath && item.isEnabled }
            return false
        }
    }
}

private struct LegacyMenuItemConfig: Codable {
    let id: UUID
    let appName: String
    let bundleId: String?
    let appPath: String
    let customCommand: String?
    let executionMode: CustomCommandExecutionMode
    let sortOrder: Int
    let isEnabled: Bool

    init(item: MenuItemConfig, sortOrder: Int) {
        id = item.id
        appName = item.appName
        bundleId = item.bundleId
        appPath = item.appPath
        customCommand = item.customCommand
        executionMode = item.executionMode
        self.sortOrder = sortOrder
        isEnabled = item.isEnabled
    }
}
