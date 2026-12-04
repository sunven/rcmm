import Darwin
import Foundation

public final class SharedPreferencesStore: @unchecked Sendable {
    private static let defaultsLock = NSLock()
    private static let propertyListLockRegistryLock = NSLock()
    nonisolated(unsafe) private static var propertyListLocks: [String: NSLock] = [:]

    private enum Backend {
        case userDefaults(UserDefaults)
        case propertyList(URL)
    }

    private let backend: Backend
    private let fileManager: FileManager
    private let directoryPolicy: DirectoryPolicy

    /// 写入时对父目录的处理方式
    public enum DirectoryPolicy: Sendable {
        /// 目录不存在就创建（主 App 写 Application Scripts 目录时使用）
        case create
        /// 目录必须已存在，否则放弃写入。
        ///
        /// 扩展的沙盒容器只能由 containermanagerd 创建；主 App 抢先建目录会导致容器
        /// 缺少元数据，扩展下次启动时容器结构不完整。
        case requireExisting
    }

    public convenience init(defaults: UserDefaults? = nil) {
        if let defaults {
            self.init(userDefaults: defaults)
        } else {
            self.init(propertyListURL: SharedPaths.extensionScriptsPreferencesURL())
        }
    }

    public init(userDefaults: UserDefaults) {
        backend = .userDefaults(userDefaults)
        fileManager = .default
        directoryPolicy = .create
    }

    public init(
        propertyListURL: URL,
        directoryPolicy: DirectoryPolicy = .create,
        fileManager: FileManager = .default
    ) {
        backend = .propertyList(propertyListURL)
        self.fileManager = fileManager
        self.directoryPolicy = directoryPolicy
    }

    /// 迁移专用：旧版本写在 App Group 容器里的配置路径。
    ///
    /// 该容器会触发 macOS App Data（TCC）门禁，正常读写路径已迁到
    /// `SharedPaths.extensionScriptsPreferencesURL()`。
    public static func legacyAppGroupPreferencesURL(
        appGroupID: String = AppGroupConstants.appGroupID,
        fileManager: FileManager = .default
    ) -> URL? {
        guard let containerURL = fileManager.containerURL(
            forSecurityApplicationGroupIdentifier: appGroupID
        ) else {
            return nil
        }

        return containerURL
            .appendingPathComponent("Library/Preferences")
            .appendingPathComponent(appGroupID)
            .appendingPathExtension("plist")
    }

    public static func propertyListModificationDate(
        at url: URL,
        fileManager: FileManager = .default
    ) -> Date? {
        guard let attributes = try? fileManager.attributesOfItem(atPath: url.path) else {
            return nil
        }
        return attributes[.modificationDate] as? Date
    }

    public func data(forKey key: String) -> Data? {
        value(forKey: key) as? Data
    }

    public func string(forKey key: String) -> String? {
        value(forKey: key) as? String
    }

    public func bool(forKey key: String) -> Bool {
        value(forKey: key) as? Bool ?? false
    }

    public func object(forKey key: String) -> Any? {
        value(forKey: key)
    }

    public func modificationDate() -> Date? {
        switch backend {
        case .userDefaults:
            return nil
        case .propertyList(let url):
            return Self.propertyListModificationDate(at: url, fileManager: fileManager)
        }
    }

    /// Best-effort writes return failure instead of crashing. Critical callers use transaction.
    @discardableResult
    public func set(_ value: Any, forKey key: String) -> Bool {
        do {
            try transaction { $0[key] = value }
            return true
        } catch {
            NSLog("Shared preferences write failed: %@", error.localizedDescription)
            return false
        }
    }

    @discardableResult
    public func removeObject(forKey key: String) -> Bool {
        do {
            try transaction { $0.removeValue(forKey: key) }
            return true
        } catch {
            NSLog("Shared preferences removal failed: %@", error.localizedDescription)
            return false
        }
    }

    /// A read failure is distinct from an absent file. Never overwrite an unreadable plist.
    public func snapshot() throws -> [String: Any] {
        switch backend {
        case .userDefaults(let defaults):
            Self.defaultsLock.lock()
            defer { Self.defaultsLock.unlock() }
            return defaults.dictionaryRepresentation()
        case .propertyList:
            return try withLockedPropertyList(exclusive: false) { try loadPropertyListUnlocked() }
        }
    }

    /// Serializes the complete read/modify/write across store instances. The plist
    /// backend also locks across processes; injected UserDefaults are for isolated tests.
    /// The closure must only use its values argument, not reenter this store.
    @discardableResult
    public func transaction<T>(_ mutate: (inout [String: Any]) throws -> T) throws -> T {
        switch backend {
        case .userDefaults(let defaults):
            Self.defaultsLock.lock()
            defer { Self.defaultsLock.unlock() }
            let original = defaults.dictionaryRepresentation()
            var values = original
            let result = try mutate(&values)
            for key in original.keys where values[key] == nil { defaults.removeObject(forKey: key) }
            for (key, value) in values {
                let previous = original[key].map { [key: $0] } ?? [:]
                if !NSDictionary(dictionary: [key: value]).isEqual(to: previous) {
                    defaults.set(value, forKey: key)
                }
            }
            return result
        case .propertyList:
            return try withLockedPropertyList(exclusive: true) {
                var values = try loadPropertyListUnlocked()
                let original = values
                let result = try mutate(&values)
                if !NSDictionary(dictionary: original).isEqual(to: values) {
                    try savePropertyListUnlocked(values)
                }
                return result
            }
        }
    }

    private func value(forKey key: String) -> Any? {
        do { return try snapshot()[key] }
        catch {
            NSLog("Shared preferences read failed: %@", error.localizedDescription)
            return nil
        }
    }

    private func loadPropertyListUnlocked() throws -> [String: Any] {
        guard case .propertyList(let url) = backend else { return [:] }
        let data: Data
        do { data = try Data(contentsOf: url) }
        catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoSuchFileError {
            return [:]
        }
        guard let values = try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] else {
            throw CocoaError(.propertyListReadCorrupt)
        }
        return values
    }

    private func savePropertyListUnlocked(_ values: [String: Any]) throws {
        guard case .propertyList(let url) = backend else { return }
        let data = try PropertyListSerialization.data(fromPropertyList: values, format: .binary, options: 0)
        try data.write(to: url, options: .atomic)
    }

    private func withLockedPropertyList<T>(exclusive: Bool, _ body: () throws -> T) throws -> T {
        guard case .propertyList(let url) = backend else { return try body() }
        let inProcessLock = Self.propertyListLock(for: url)
        inProcessLock.lock()
        defer { inProcessLock.unlock() }
        // The extension cannot create lock files in Application Scripts. Atomic writes
        // provide a complete snapshot for read-only callers.
        guard exclusive else { return try body() }
        let descriptor = try openLockFile(for: url)
        defer { close(descriptor) }
        while flock(descriptor, LOCK_EX) != 0 {
            if errno != EINTR { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        }
        defer { flock(descriptor, LOCK_UN) }
        return try body()
    }

    private static func propertyListLock(for url: URL) -> NSLock {
        let key = url.standardizedFileURL.path

        propertyListLockRegistryLock.lock()
        defer { propertyListLockRegistryLock.unlock() }

        if let lock = propertyListLocks[key] {
            return lock
        }

        let lock = NSLock()
        propertyListLocks[key] = lock
        return lock
    }

    private func openLockFile(for url: URL) throws -> Int32 {
        let lockURL = url.appendingPathExtension("lock")
        let directory = lockURL.deletingLastPathComponent()
        switch directoryPolicy {
        case .create:
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        case .requireExisting:
            var isDirectory = ObjCBool(false)
            guard fileManager.fileExists(atPath: directory.path, isDirectory: &isDirectory), isDirectory.boolValue else {
                throw CocoaError(.fileNoSuchFile)
            }
        }
        let descriptor = open(lockURL.path, O_CREAT | O_RDWR, S_IRUSR | S_IWUSR)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        return descriptor
    }
}
