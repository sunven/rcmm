import AppKit

/// Only the menu visibility fields belong to this feature. Shortcuts and other
/// presentation preferences remain owned by the system and the service provider.
enum SystemServicePreferences {
    private static let fields = [
        (legacy: "enabled_context_menu", mode: "ContextMenu"),
        (legacy: "enabled_services_menu", mode: "ServicesMenu"),
    ]

    static func state(record: Any?, defaultModes: Set<String>?) -> SystemServiceState {
        if let record, !(record is [String: Any]) { return .unknown }
        let dictionary = record as? [String: Any] ?? [:]
        if let modes = dictionary["presentation_modes"], !(modes is [String: Any]) {
            return .unknown
        }
        let modes = dictionary["presentation_modes"] as? [String: Any] ?? [:]
        var values: [Bool] = []
        for field in fields {
            let legacy = dictionary[field.legacy]
            let mode = modes[field.mode]
            if legacy != nil && boolean(legacy) == nil { return .unknown }
            if mode != nil && boolean(mode) == nil { return .unknown }
            if let legacy = boolean(legacy), let mode = boolean(mode), legacy != mode {
                return .unknown
            }
            guard let enabled = boolean(mode) ?? boolean(legacy) ?? defaultModes?.contains(field.mode) else {
                return .unknown
            }
            values.append(enabled)
        }
        if values.allSatisfy({ $0 }) { return .enabled }
        if values.allSatisfy({ !$0 }) { return .disabled }
        return .mixed
    }

    static func setting(_ enabled: Bool, in record: [String: Any]) -> [String: Any] {
        var result = record
        var modes = result["presentation_modes"] as? [String: Any] ?? [:]
        for field in fields {
            result[field.legacy] = enabled
            modes[field.mode] = enabled
        }
        result["presentation_modes"] = modes
        return result
    }

    /// Restore our fields only when they still match our attempted write. An
    /// intervening change belongs to its writer, including changes to shortcuts.
    static func restoring(
        original: [String: Any]?, attempted: [String: Any], current: [String: Any]
    ) -> [String: Any]? {
        var result = current
        var modes = result["presentation_modes"] as? [String: Any] ?? [:]
        let oldModes = original?["presentation_modes"] as? [String: Any] ?? [:]
        let attemptedModes = attempted["presentation_modes"] as? [String: Any] ?? [:]
        for field in fields {
            if equal(result[field.legacy], attempted[field.legacy]) {
                result[field.legacy] = original?[field.legacy]
            }
            if equal(modes[field.mode], attemptedModes[field.mode]) {
                modes[field.mode] = oldModes[field.mode]
            }
        }
        if current["presentation_modes"] == nil || current["presentation_modes"] is [String: Any] {
            if modes.isEmpty && original?["presentation_modes"] == nil {
                result.removeValue(forKey: "presentation_modes")
            } else {
                result["presentation_modes"] = modes
            }
        }
        return result.isEmpty && original == nil ? nil : result
    }

    static func equal(_ lhs: Any?, _ rhs: Any?) -> Bool {
        switch (lhs, rhs) {
        case (nil, nil): return true
        case let (lhs as NSObject, rhs as NSObject): return lhs.isEqual(rhs)
        default: return false
        }
    }

    private static func boolean(_ value: Any?) -> Bool? {
        guard let number = value as? NSNumber,
              number == 0 || number == 1 else { return nil }
        return number.boolValue
    }
}

protocol SystemServicePreferencesStoring {
    func readDefaultModes() -> [String: Set<String>]
    func read() throws -> [String: Any]
    func write(_ records: [String: Any]) throws
}

struct SystemServicePreferencesStore: SystemServicePreferencesStoring {
    private let domain = "pbs" as CFString
    private let key = "NSServicesStatus" as CFString

    func readDefaultModes() -> [String: Set<String>] {
        // Keyboard Settings uses this AppKit SPI to enumerate service actions.
        // Apple's built-in defaults cannot be inferred from NSRequiredContext.
        // Resolve it dynamically so unavailable SPI produces an unknown state.
        guard let handle = dlopen("/System/Library/Frameworks/AppKit.framework/AppKit", RTLD_LAZY) else {
            return [:]
        }
        defer { dlclose(handle) }
        guard let symbol = dlsym(handle, "_NSCopyServiceActions") else { return [:] }
        typealias CopyActions = @convention(c) () -> Unmanaged<AnyObject>?
        let copyActions = unsafeBitCast(symbol, to: CopyActions.self)
        guard let actions = copyActions()?.takeRetainedValue() as? NSArray else { return [:] }
        return SystemServiceDefaults.parse(actions)
    }

    func read() throws -> [String: Any] {
        guard CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) else {
            throw SystemServiceManagementError("无法读取系统服务偏好，请重试。")
        }
        guard let value = CFPreferencesCopyValue(
            key, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost
        ) else { return [:] }
        guard let records = value as? [String: Any] else {
            throw SystemServiceManagementError("系统服务偏好格式无法识别，请在系统设置中检查。")
        }
        return records
    }

    func write(_ records: [String: Any]) throws {
        CFPreferencesSetValue(
            key, records.isEmpty ? nil : records as CFDictionary,
            domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost
        )
        guard CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) else {
            throw SystemServiceManagementError("系统服务设置保存失败。")
        }
    }
}

enum SystemServiceDefaults {
    static func parse(_ actions: NSArray) -> [String: Set<String>] {
        var result: [String: Set<String>] = [:]
        var ambiguous = Set<String>()
        for case let action as NSObject in actions {
            guard let key = objectProperty("serviceIdentifier", of: action) as? String,
                  let modes = objectProperty("defaultPresentationModes", of: action) as? Set<String> else {
                continue
            }
            if result[key] != nil { ambiguous.insert(key) }
            result[key] = modes
        }
        for key in ambiguous { result.removeValue(forKey: key) }
        return result
    }

    private static func objectProperty(_ name: String, of object: NSObject) -> AnyObject? {
        let selector = NSSelectorFromString(name)
        guard object.responds(to: selector),
              let method = class_getInstanceMethod(type(of: object), selector),
              method_getNumberOfArguments(method) == 2 else { return nil }
        let returnType = method_copyReturnType(method)
        defer { free(returnType) }
        guard returnType.pointee == 64 else { return nil } // Objective-C object return type (@).
        return object.perform(selector)?.takeUnretainedValue()
    }
}

struct SystemServiceManagementError: LocalizedError {
    let message: String

    init(_ message: String) { self.message = message }

    var errorDescription: String? { message }
}
