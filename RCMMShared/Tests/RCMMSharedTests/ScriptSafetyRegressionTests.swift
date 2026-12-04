import Foundation
import Testing
@testable import RCMMShared

@Suite("脚本执行安全回归", .serialized)
struct ScriptSafetyRegressionTests {
    @Test("路径中的空格、引号和命令替换字符作为一个参数传入")
    func placeholdersRemainSingleLiteralArguments() throws {
        let path = "/tmp/$(printf INJECTED) 'quoted' \"file\"; `printf BAD`"
        let app = "/Applications/My $(printf BAD) 'App'.app"
        let command = CommandTemplateProcessor.buildAppleScriptCommand(
            template: "printf '%s|' {app}/Contents/MacOS/tool {path} {path}.bak", appPath: app
        )
        let source = "set thePath to \"\(CommandTemplateProcessor.escapeForAppleScript(path))\"\n" + command
        let result = try executeAppleScript(source)
        #expect(result == "\(app)/Contents/MacOS/tool|\(path)|\(path).bak|")
    }

    @Test("带引号或被转义的占位符被拒绝", arguments: [
        #"echo "当前目标：{path}""#, #"open -a "{app}" {path}"#, "echo '{path}'", #"echo \{path}"#, "echo `echo {path}`", #"echo "$(echo "{path}")""#,
        "cat <<EOF\n{path}\nEOF", "echo $(basename {path})"
    ])
    func unsafePlaceholderContextsAreBlocked(_ template: String) throws {
        let item = MenuItemConfig(appName: "Test", appPath: "/app", customCommand: template)
        #expect(MenuEntryEvaluator.evaluate(.custom(item)).errors.contains { $0.code == .unsafePlaceholderContext })
        let composite = CompositeMenuItemConfig(name: "Test", steps: [
            CompositeCommandStep(kind: .shell, name: "Step", commandTemplate: template)
        ])
        #expect(MenuEntryEvaluator.evaluate(.composite(composite)).scriptBacked.isEmpty)
        let command = CommandTemplateProcessor.buildAppleScriptCommand(template: template, appPath: "/app")
        #expect(throws: (any Error).self) { try executeAppleScript("set thePath to \"/tmp/$(printf BAD)\"\n" + command) }
    }

    @Test("新建文件并发执行不覆盖文件且不跟随符号链接", arguments: NewFileCreationMode.allCases, [false, true])
    func newFilesAreExclusive(_ mode: NewFileCreationMode, forceExclusiveWrite: Bool) throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("rcmm-create-\(UUID())")
        defer { try? fm.removeItem(at: root) }
        let destination = root.appendingPathComponent("dest")
        try fm.createDirectory(at: destination, withIntermediateDirectories: true)
        let outside = root.appendingPathComponent("outside.txt")
        try fm.createSymbolicLink(at: destination.appendingPathComponent("new.txt"), withDestinationURL: outside)
        try fm.createDirectory(at: destination.appendingPathComponent("new 2.txt"), withIntermediateDirectories: false)
        let existing = destination.appendingPathComponent("new 3.txt")
        try Data("existing".utf8).write(to: existing)
        let expected = mode == .emptyFile ? Data() : Data("\tcommand\n".utf8)
        let resource = root.appendingPathComponent(NewFileScriptBuilder.templateResourceName(for: "test", fileExtension: "txt"))
        try expected.write(to: resource)
        let template = NewFileTemplateConfig(displayName: "txt", baseName: "new", fileExtension: "txt",
            creationMode: mode, templatePath: resource.path, initialContent: "\tcommand\n")
        var source = NewFileScriptBuilder.source(for: template, scriptID: "test")
        if forceExclusiveWrite {
            // Exercise the no-hard-link fallback without depending on an external volume.
            source = source.replacingOccurrences(
                of: "set {didLink, linkError} to fileManager's linkItemAtPath:stagingPath toPath:candidate |error|:(reference)",
                with: "set didLink to false\nset linkError to current application's NSError's errorWithDomain:\"NSCocoaErrorDomain\" code:512 userInfo:(missing value)"
            )
        }
        // Avoid opening Finder during tests; all filesystem operations are production code.
        source = source.replacingOccurrences(of: "do shell script \"/usr/bin/open -R \" & quoted form of finalPath", with: "return finalPath")
        source += "\non run argv\nreturn openApp(item 1 of argv)\nend run\n"
        let scriptURL = root.appendingPathComponent("test.applescript")
        try source.write(to: scriptURL, atomically: true, encoding: .utf8)
        var running: [(Process, Pipe)] = []
        for _ in 0..<8 {
            let process = Process()
            let pipe = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = [scriptURL.path, destination.path]
            process.standardOutput = pipe
            process.standardError = pipe
            try process.run()
            running.append((process, pipe))
        }
        var created = Set<String>()
        for (process, pipe) in running {
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let output = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .newlines)
            try #require(process.terminationStatus == 0, "\(output)")
            created.insert(output)
            #expect(try Data(contentsOf: URL(fileURLWithPath: output)) == expected)
        }
        #expect(created.count == 8)
        #expect(!fm.fileExists(atPath: outside.path))
        #expect(try Data(contentsOf: existing) == Data("existing".utf8))
        #expect(try fm.contentsOfDirectory(atPath: destination.appendingPathComponent("new 2.txt").path).isEmpty)
        #expect(try fm.contentsOfDirectory(atPath: destination.path).allSatisfy { !$0.hasPrefix(".rcmm-new.") })
    }

    private func executeAppleScript(_ source: String) throws -> String {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", source]
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let output = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .newlines)
        guard process.terminationStatus == 0 else {
            throw NSError(domain: "ScriptTest", code: Int(process.terminationStatus), userInfo: [NSLocalizedDescriptionKey: output])
        }
        return output
    }
}
