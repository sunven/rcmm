import Foundation

struct SystemServiceEntry: Identifiable, Sendable, Equatable {
    let id: String
    let title: String
    let defaultTitle: String
    let bundleIdentifier: String
    let bundlePath: String
    let providerName: String
    let message: String
    var state: SystemServiceState = .unknown
    var detail: String?

    var preferenceKey: String {
        "\(bundleIdentifier) - \(defaultTitle) - \(message)"
    }
}

enum SystemServiceState: Sendable, Equatable {
    case enabled
    case disabled
    case mixed
    case unknown

    var title: String {
        switch self {
        case .enabled: return "已启用"
        case .disabled: return "已停用"
        case .mixed: return "部分启用"
        case .unknown: return "状态未知"
        }
    }
}

enum SystemServiceCatalog {
    static func parse(
        _ output: String,
        preferredLanguages: [String] = Locale.preferredLanguages
    ) throws -> [SystemServiceEntry] {
        // pbs prints NSData using its debug description, which is not a plist literal.
        let expression = try NSRegularExpression(
            pattern: #"\{length = \d+, bytes = 0x([0-9a-fA-F]+)\}"#
        )
        let normalized = expression.stringByReplacingMatches(
            in: output,
            range: NSRange(output.startIndex..., in: output),
            withTemplate: "<$1>"
        )
        guard let declarations = try PropertyListSerialization.propertyList(
            from: Data(normalized.utf8), options: [], format: nil
        ) as? [[String: Any]] else {
            throw CatalogError.invalidFormat
        }

        var seenIDs = Set<String>()
        return declarations.compactMap { declaration -> SystemServiceEntry? in
            guard isFileService(declaration),
                  allowsFinder(declaration),
                  let titles = declaration["NSMenuItem"] as? [String: String],
                  let defaultTitle = titles["default"], !defaultTitle.isEmpty,
                  let bundleID = declaration["NSBundleIdentifier"] as? String,
                  let path = declaration["NSBundlePath"] as? String,
                  let message = declaration["NSMessage"] as? String,
                  let identity = declaration["NSUUID"] as? Data else {
                return nil
            }
            let id = bundleID + ":" + identity.map { String(format: "%02x", $0) }.joined()
            guard seenIDs.insert(id).inserted else { return nil }

            let bundleURL = URL(fileURLWithPath: path)
            let bundle = Bundle(url: bundleURL)
            let providerName = bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
                ?? bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String
                ?? bundleURL.deletingPathExtension().lastPathComponent
            return SystemServiceEntry(
                id: id,
                title: localizedTitle(titles, preferredLanguages: preferredLanguages),
                defaultTitle: defaultTitle,
                bundleIdentifier: bundleID,
                bundlePath: path,
                providerName: providerName,
                message: message
            )
        }.sorted {
            let providerOrder = $0.providerName.localizedStandardCompare($1.providerName)
            if providerOrder != .orderedSame { return providerOrder == .orderedAscending }
            return $0.title.localizedStandardCompare($1.title) == .orderedAscending
        }
    }

    private static func localizedTitle(
        _ titles: [String: String], preferredLanguages: [String]
    ) -> String {
        let localizations = titles.keys.filter { $0 != "default" }
        let preferred = Bundle.preferredLocalizations(
            from: localizations, forPreferences: preferredLanguages
        )
        return preferred.first.flatMap { titles[$0] } ?? titles["default"] ?? ""
    }

    private static func isFileService(_ declaration: [String: Any]) -> Bool {
        if let types = declaration["NSSendFileTypes"] as? [String], !types.isEmpty {
            return true
        }
        let fileTypes: Set<String> = ["public.file-url", "NSFilenamesPboardType"]
        if let types = declaration["NSSendTypes"] as? [String],
           !fileTypes.isDisjoint(with: types) {
            return true
        }
        return contexts(declaration["NSRequiredContext"]).contains {
            strings($0["NSTextContent"]).contains("FilePath")
        }
    }

    private static func allowsFinder(_ declaration: [String: Any]) -> Bool {
        let required = contexts(declaration["NSRequiredContext"])
        let allowed = required.isEmpty || required.contains { context in
            let applications = strings(context["NSApplicationIdentifier"])
            return applications.isEmpty || applications.contains("com.apple.finder")
        }
        let forbidden = contexts(declaration["NSForbiddenContext"])
        let excludesFinder = forbidden.contains { context in
            // Only an unconditional application exclusion can rule out the service here.
            context.count == 1
                && strings(context["NSApplicationIdentifier"]).contains("com.apple.finder")
        }
        return allowed && !excludesFinder
    }

    private static func contexts(_ value: Any?) -> [[String: Any]] {
        if let dictionary = value as? [String: Any] { return [dictionary] }
        return value as? [[String: Any]] ?? []
    }

    private static func strings(_ value: Any?) -> [String] {
        if let string = value as? String { return [string] }
        return value as? [String] ?? []
    }

    enum CatalogError: LocalizedError {
        case invalidFormat

        var errorDescription: String? {
            "无法解析系统服务目录，请刷新重试。"
        }
    }
}
