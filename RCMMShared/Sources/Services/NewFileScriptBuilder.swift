import Foundation

public enum NewFileScriptBuilderError: LocalizedError, Hashable, Sendable {
    case unsupportedSource
    case templateNotFound

    public var errorDescription: String? {
        switch self {
        case .unsupportedSource:
            return "脚本项不是新建文件模板。"
        case .templateNotFound:
            return "找不到对应的新建文件模板。"
        }
    }
}

public enum NewFileScriptBuilder: Sendable {
    public static func templateResourceName(for scriptID: String, fileExtension: String) -> String {
        let normalizedExtension = fileExtension
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
        if normalizedExtension.isEmpty {
            return "\(scriptID).template"
        }
        return "\(scriptID).template.\(normalizedExtension)"
    }

    public static func source(
        for menu: NewFileMenuConfig,
        scriptBackedEntry: ScriptBackedMenuEntry
    ) throws -> String {
        guard case .newFileTemplate(_, let templateID) = scriptBackedEntry.source else {
            throw NewFileScriptBuilderError.unsupportedSource
        }
        guard let template = menu.templates.first(where: { $0.id == templateID }) else {
            throw NewFileScriptBuilderError.templateNotFound
        }

        return source(for: template, scriptID: scriptBackedEntry.id)
    }

    public static func source(
        for template: NewFileTemplateConfig,
        scriptID: String
    ) -> String {
        let baseName = escapeForAppleScript(template.baseName.trimmingCharacters(in: .whitespacesAndNewlines))
        let fileExtension = escapeForAppleScript(template.fileExtension.trimmingCharacters(in: .whitespacesAndNewlines))

        let creationCommand: String
        switch template.creationMode {
        case .emptyFile:
            creationCommand = """
            do shell script "/usr/bin/touch " & quoted form of stagingPath
            """
        case .textContent:
            let content = Data((template.initialContent ?? "").utf8).base64EncodedString()
            creationCommand = """
            do shell script "/usr/bin/printf %s " & quoted form of "\(content)" & " | /usr/bin/base64 -D > " & quoted form of stagingPath
            """
        case .copyTemplate:
            let resourceName = escapeForAppleScript(
                templateResourceName(for: scriptID, fileExtension: template.fileExtension)
            )
            creationCommand = """
            set templatePath to applicationScriptsPath() & "\(resourceName)"
            do shell script "/bin/cp -p " & quoted form of templatePath & " " & quoted form of stagingPath
            """
        }

        return """
        use framework "Foundation"
        use scripting additions

        on openApp(thePath)
        set destinationDirectory to normalizeDirectory(thePath)
        set stagingDirectory to do shell script "/usr/bin/mktemp -d " & quoted form of (destinationDirectory & "/.rcmm-new.XXXXXXXX")
        set stagingPath to stagingDirectory & "/content"
        try
        \(creationCommand)
        set finalPath to publishUniqueFile(stagingPath, destinationDirectory, "\(baseName)", "\(fileExtension)")
        on error errorMessage number errorNumber
        do shell script "/bin/rm -rf " & quoted form of stagingDirectory
        error errorMessage number errorNumber
        end try
        do shell script "/bin/rm -rf " & quoted form of stagingDirectory
        do shell script "/usr/bin/open -R " & quoted form of finalPath
        end openApp

        on normalizeDirectory(thePath)
        set isDirectory to do shell script "/bin/test -d " & quoted form of thePath & " && /bin/echo yes || /bin/echo no"
        if isDirectory is "yes" then
        return thePath
        end if
        return do shell script "/usr/bin/dirname " & quoted form of thePath
        end normalizeDirectory

        on publishUniqueFile(stagingPath, destinationDirectory, baseName, fileExtension)
        set fileManager to current application's NSFileManager's defaultManager()
        set directoryPrefix to destinationDirectory & "/"
        if fileExtension is "" then
        set suffix to ""
        else
        set suffix to "." & fileExtension
        end if
        set indexNumber to 1
        set stagedData to missing value
        repeat
        if indexNumber is 1 then
        set candidate to directoryPrefix & baseName & suffix
        else
        set candidate to directoryPrefix & baseName & " " & indexNumber & suffix
        end if
        -- link(2) creates exactly this path atomically, never replacing or following it.
        set {didLink, linkError} to fileManager's linkItemAtPath:stagingPath toPath:candidate |error|:(reference)
        if didLink then return candidate
        if (linkError's code() as integer) is not 516 then -- NSFileWriteFileExistsError
        -- Volumes such as exFAT cannot hard-link. Exclusive creation still prevents
        -- collisions and symlink traversal; map the staged content where possible.
        if stagedData is missing value then
        set {stagedData, readError} to current application's NSData's dataWithContentsOfFile:stagingPath options:(current application's NSDataReadingMappedIfSafe) |error|:(reference)
        if stagedData is missing value then error (readError's localizedDescription() as text)
        end if
        set {didWrite, writeError} to stagedData's writeToFile:candidate options:(current application's NSDataWritingWithoutOverwriting) |error|:(reference)
        if didWrite then return candidate
        if (writeError's code() as integer) is not 516 then error (writeError's localizedDescription() as text)
        end if
        set indexNumber to indexNumber + 1
        end repeat
        end publishUniqueFile

        on applicationScriptsPath()
        set scriptPath to POSIX path of (path to me)
        set scriptDirectory to do shell script "/usr/bin/dirname " & quoted form of scriptPath
        return scriptDirectory & "/"
        end applicationScriptsPath
        """
    }

    private static func escapeForAppleScript(_ value: String) -> String {
        CommandTemplateProcessor.escapeForAppleScript(value)
    }
}
