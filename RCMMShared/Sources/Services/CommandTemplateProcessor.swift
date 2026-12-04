import Foundation

/// 命令模板处理器：处理自定义命令中的 {app}、{bundle} 和 {path} 占位符，生成 AppleScript 命令字符串
public enum CommandTemplateProcessor: Sendable {
    /// 将命令模板转换为 AppleScript do shell script 命令
    ///
    /// - `{app}` 在编译时替换为 appPath
    /// - `{bundle}` 在编译时替换为 bundleId
    /// - `{path}` 在运行时通过 AppleScript 的 `quoted form of thePath` 替换
    ///
    /// - Returns: AppleScript 命令字符串（如 `do shell script "..." & quoted form of thePath`）
    public static func buildAppleScriptCommand(
        template: String,
        appPath: String,
        bundleId: String? = nil
    ) -> String {
        guard !hasUnsafePlaceholderContext(template) else {
            return "error \"占位符须直接用作 Shell 参数，不能嵌入引号、命令替换、here-document 或被转义。\""
        }
        return buildAppleScriptCommandWithQuotedPlaceholders(template: template, appPath: appPath, bundleId: bundleId)
    }

    /// Placeholder values are already shell quoted. Nesting them inside shell quotes
    /// can turn filenames into executable substitutions or split arguments.
    public static func hasUnsafePlaceholderContext(_ template: String) -> Bool {
        let hasPlaceholder = CommandPlaceholder.allCases.contains { template.contains($0.rawValue) }
        guard hasPlaceholder else { return false }
        // Shell quoting is not honored inside heredoc bodies. Do not interpolate there.
        if template.contains("<<") { return true }
        var quote: Character?
        var escaped = false
        var cursor = template.startIndex
        var substitutionDepth = 0
        var outerQuotes: [Character?] = []
        while cursor < template.endIndex {
            let remaining = template[cursor...]
            let character = template[cursor]
            if CommandPlaceholder.allCases.contains(where: { remaining.hasPrefix($0.rawValue) }),
               quote != nil || escaped || substitutionDepth > 0 { return true }
            if escaped {
                escaped = false
            } else if character == "\\" && quote != "'" {
                escaped = true
            } else if quote != "'" && quote != "`" && remaining.hasPrefix("$(") {
                // Each command substitution has its own quote context.
                outerQuotes.append(quote)
                quote = nil
                substitutionDepth += 1
                cursor = template.index(after: cursor)
            } else if let current = quote {
                if character == current { quote = nil }
            } else if character == "'" || character == "\"" || character == "`" {
                quote = character
            } else if substitutionDepth > 0 && character == "(" {
                outerQuotes.append(nil)
                substitutionDepth += 1
            } else if substitutionDepth > 0 && character == ")" {
                quote = outerQuotes.removeLast()
                substitutionDepth -= 1
            }
            cursor = template.index(after: cursor)
        }
        return false
    }

    public static func buildCurrentDirectoryAppleScriptCommand(
        command: String
    ) -> String {
        let escapedCommand = escapeForAppleScript(command)
        return """
        do shell script "cd " & quoted form of thePath & " && /bin/zsh -lc " & quoted form of "\(escapedCommand)"
        """
    }

    private static func buildAppleScriptCommandWithQuotedPlaceholders(
        template: String,
        appPath: String,
        bundleId: String?
    ) -> String {
        var expressionParts: [String] = []
        var cursor = template.startIndex

        while cursor < template.endIndex {
            let remaining = template[cursor...]
            let candidates = CommandPlaceholder.allCases.compactMap { placeholder -> (CommandPlaceholder, Range<String.Index>)? in
                guard let range = remaining.range(of: placeholder.rawValue) else { return nil }
                return (placeholder, range)
            }
            let nextPlaceholder = candidates.min { lhs, rhs in
                lhs.1.lowerBound < rhs.1.lowerBound
            }

            guard let (placeholder, placeholderRange) = nextPlaceholder else {
                appendLiteral(String(template[cursor...]), to: &expressionParts)
                break
            }

            appendLiteral(String(template[cursor..<placeholderRange.lowerBound]), to: &expressionParts)

            switch placeholder {
            case .app:
                expressionParts.append("quoted form of \"\(escapeForAppleScript(appPath))\"")
            case .bundle:
                expressionParts.append("quoted form of \"\(escapeForAppleScript(bundleId ?? ""))\"")
            case .path:
                expressionParts.append("quoted form of thePath")
            }
            cursor = placeholderRange.upperBound
        }

        if expressionParts.isEmpty {
            return "do shell script \"\""
        }
        return "do shell script \(expressionParts.joined(separator: " & "))"
    }

    private static func appendLiteral(_ literal: String, to expressionParts: inout [String]) {
        guard !literal.isEmpty else { return }
        expressionParts.append("\"\(escapeForAppleScript(literal))\"")
    }

    private enum CommandPlaceholder: String, CaseIterable {
        case app = "{app}"
        case bundle = "{bundle}"
        case path = "{path}"
    }

    /// 转义字符串以安全嵌入 AppleScript 双引号字符串
    public static func escapeForAppleScript(_ string: String) -> String {
        string
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }
}
