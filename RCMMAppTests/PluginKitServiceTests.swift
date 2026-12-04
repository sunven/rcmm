import Foundation
import Testing
@testable import rcmm

@Suite("PluginKitService tests", .serialized)
struct PluginKitServiceTests {
    private let currentPath = "/Applications/rcmm Debug.app/Contents/PlugIns/RCMMFinderExtension.appex"
    private let debugID = "com.sunven.rcmm.debug.FinderExtension"
    private let releaseID = "com.sunven.rcmm.FinderExtension"

    @Test("确认当前安装启用后才停用另一版本并重启 Finder")
    func activatesDebugExtensionExclusively() throws {
        let runner = RecordingSystemCommandRunner(currentOutput: enabledOutput(path: currentPath))

        try activate(using: runner)

        #expect(runner.commands == [
            pluginKit(["-a", currentPath]),
            pluginKit(["-e", "use", "-i", debugID]),
            pluginKit(["-m", "-ADv", "-i", debugID]),
            pluginKit(["-e", "ignore", "-i", releaseID]),
            pluginKit(["-m", "-ADv", "-i", releaseID]),
            Command(executable: "/usr/bin/killall", arguments: ["Finder"]),
        ])
    }

    @Test("同名旧副本同时启用时先移除旧注册，再验证当前副本")
    func switchesAwayFromDuplicateInstallation() throws {
        let oldPath = "/Applications/old rcmm.app/Contents/PlugIns/RCMMFinderExtension.appex"
        let runner = RecordingSystemCommandRunner(
            currentOutput: enabledOutput(path: oldPath) + "\n" + enabledOutput(path: currentPath),
            currentOutputAfterRemoval: enabledOutput(path: currentPath)
        )

        try activate(using: runner)

        #expect(runner.commands == [
            pluginKit(["-a", currentPath]),
            pluginKit(["-e", "use", "-i", debugID]),
            pluginKit(["-m", "-ADv", "-i", debugID]),
            pluginKit(["-r", oldPath]),
            pluginKit(["-m", "-ADv", "-i", debugID]),
            pluginKit(["-e", "ignore", "-i", releaseID]),
            pluginKit(["-m", "-ADv", "-i", releaseID]),
            Command(executable: "/usr/bin/killall", arguments: ["Finder"]),
        ])
    }

    @Test("旧副本移除注册失败时保留另一构建，不重启 Finder")
    func failedDuplicateRemovalPreservesSibling() {
        let oldPath = "/Applications/old rcmm.app/Contents/PlugIns/RCMMFinderExtension.appex"
        let runner = RecordingSystemCommandRunner(
            currentOutput: enabledOutput(path: currentPath) + "\n" + enabledOutput(path: oldPath),
            failingArguments: ["-r", oldPath]
        )

        #expect(throws: (any Error).self) { try activate(using: runner) }

        #expect(runner.commands.last == pluginKit(["-r", oldPath]))
        expectSiblingUntouched(using: runner)
    }

    @Test("移除注册返回成功但旧副本仍存在时不能报告切换成功")
    func duplicateStillRegisteredDoesNotReportSuccess() {
        let oldPath = "/Applications/old rcmm.app/Contents/PlugIns/RCMMFinderExtension.appex"
        let runner = RecordingSystemCommandRunner(
            currentOutput: enabledOutput(path: currentPath) + "\n" + enabledOutput(path: oldPath)
        )

        #expect(throws: (any Error).self) { try activate(using: runner) }

        #expect(runner.commands.contains(pluginKit(["-r", oldPath])))
        #expect(runner.commands.filter { $0 == pluginKit(["-m", "-ADv", "-i", debugID]) }.count == 2)
        expectSiblingUntouched(using: runner)
    }

    @Test("切换命令成功但扩展未注册时必须报告失败，保留另一版本")
    func missingExtensionDoesNotReportSuccessOrDisableSibling() {
        let runner = RecordingSystemCommandRunner()

        #expect(throws: (any Error).self) { try activate(using: runner) }

        expectSiblingUntouched(using: runner)
        #expect(runner.commands.contains(pluginKit(["-m", "-ADv", "-i", debugID])))
    }

    @Test("注册失败时保留另一版本，不继续切换")
    func registrationFailureStopsActivation() {
        let runner = RecordingSystemCommandRunner(failingArguments: ["-a", currentPath])

        #expect(throws: (any Error).self) { try activate(using: runner) }

        #expect(runner.commands == [pluginKit(["-a", currentPath])])
    }

    @Test("启用命令失败时不会停用另一版本或重启 Finder")
    func electionFailurePreservesSibling() {
        let runner = RecordingSystemCommandRunner(failingArguments: ["-e", "use", "-i", debugID])

        #expect(throws: (any Error).self) { try activate(using: runner) }

        expectSiblingUntouched(using: runner)
    }

    @Test("同一 bundle ID 的旧副本启用不能算当前安装切换成功")
    func wrongInstallationDoesNotReportSuccess() {
        let runner = RecordingSystemCommandRunner(
            currentOutput: enabledOutput(path: "/Applications/old rcmm.app/Contents/PlugIns/RCMMFinderExtension.appex")
        )

        #expect(throws: (any Error).self) { try activate(using: runner) }

        expectSiblingUntouched(using: runner)
        #expect(!runner.commands.contains { $0.arguments.first == "-r" })
    }

    @Test("无法查询实际状态时不能报告切换成功")
    func queryFailureDoesNotReportSuccess() {
        let runner = RecordingSystemCommandRunner(failingArguments: ["-m", "-ADv", "-i", debugID])

        #expect(throws: (any Error).self) { try activate(using: runner) }

        expectSiblingUntouched(using: runner)
    }

    @Test("停用命令成功但另一版本仍启用时报告失败")
    func siblingStillEnabledDoesNotReportSuccess() {
        let runner = RecordingSystemCommandRunner(
            currentOutput: enabledOutput(path: currentPath),
            siblingOutput: "+    \(releaseID)(1.0)\tID-2\t2026-12-04\t/Applications/rcmm.app/Contents/PlugIns/RCMMFinderExtension.appex"
        )

        #expect(throws: (any Error).self) { try activate(using: runner) }

        #expect(runner.commands.contains(pluginKit(["-e", "ignore", "-i", releaseID])))
        #expect(!runner.commands.contains { $0.executable == "/usr/bin/killall" })
    }

    @Test("缺少内嵌扩展时不执行任何系统命令")
    func missingExtensionPathStopsActivation() {
        let runner = RecordingSystemCommandRunner()

        #expect(throws: (any Error).self) {
            try PluginKitService.activateCurrent(
                extensionBundleID: debugID,
                currentExtensionPath: nil,
                commandRunner: runner
            )
        }

        #expect(runner.commands.isEmpty)
    }

    private func activate(using runner: RecordingSystemCommandRunner) throws {
        try PluginKitService.activateCurrent(
            extensionBundleID: debugID,
            currentExtensionPath: currentPath,
            commandRunner: runner
        )
    }

    private func expectSiblingUntouched(using runner: RecordingSystemCommandRunner) {
        #expect(!runner.commands.contains(pluginKit(["-e", "ignore", "-i", releaseID])))
        #expect(!runner.commands.contains { $0.executable == "/usr/bin/killall" })
    }

    private func pluginKit(_ arguments: [String]) -> Command {
        Command(executable: "/usr/bin/pluginkit", arguments: arguments)
    }

    private func enabledOutput(path: String) -> String {
        "+    \(debugID)(1.0)\tID-1\t2026-12-04\t\(path)"
    }
}

private struct Command: Equatable {
    let executable: String
    let arguments: [String]
}

private final class RecordingSystemCommandRunner: SystemCommandRunning, @unchecked Sendable {
    private(set) var commands: [Command] = []
    private let currentOutput: String
    private let currentOutputAfterRemoval: String?
    private let siblingOutput: String
    private let failingArguments: [String]?

    init(
        currentOutput: String = "  (no matches)",
        currentOutputAfterRemoval: String? = nil,
        siblingOutput: String = "  (no matches)",
        failingArguments: [String]? = nil
    ) {
        self.currentOutput = currentOutput
        self.currentOutputAfterRemoval = currentOutputAfterRemoval
        self.siblingOutput = siblingOutput
        self.failingArguments = failingArguments
    }

    func run(executable: URL, arguments: [String]) throws -> SystemCommandResult {
        commands.append(Command(executable: executable.path, arguments: arguments))
        if arguments == failingArguments {
            return SystemCommandResult(stdout: "", stderr: "command failed", terminationStatus: 1)
        }
        let stdout: String
        if arguments == ["-m", "-ADv", "-i", "com.sunven.rcmm.debug.FinderExtension"] {
            stdout = commands.contains { $0.arguments.first == "-r" }
                ? (currentOutputAfterRemoval ?? currentOutput)
                : currentOutput
        } else if arguments == ["-m", "-ADv", "-i", "com.sunven.rcmm.FinderExtension"] {
            stdout = siblingOutput
        } else {
            stdout = ""
        }
        return SystemCommandResult(stdout: stdout, stderr: "", terminationStatus: 0)
    }
}
