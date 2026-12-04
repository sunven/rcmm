import Foundation
import Testing
@testable import rcmm

struct SystemServiceCatalogTests {
    @Test("解析 pbs 数据描述，区分同一应用同一消息的两个服务并保留本地化标题")
    func parsesTerminalServices() throws {
        let services = try SystemServiceCatalog.parse("""
        (
            {
                NSBundleIdentifier = "com.apple.Terminal";
                NSBundlePath = "/System/Applications/Utilities/Terminal.app";
                NSMenuItem = { default = "New Terminal at Folder"; zh_CN = "终端窗口"; };
                NSMessage = newTerminalAtFolder;
                NSSendFileTypes = ("public.directory");
                NSRequiredContext = { NSTextContent = FilePath; };
                NSUUID = {length = 2, bytes = 0x0102};
            },
            {
                NSBundleIdentifier = "com.apple.Terminal";
                NSBundlePath = "/System/Applications/Utilities/Terminal.app";
                NSMenuItem = { default = "New Terminal Tab at Folder"; zh_CN = "终端标签页"; };
                NSMessage = newTerminalAtFolder;
                NSSendFileTypes = ("public.directory");
                NSRequiredContext = { NSTextContent = FilePath; };
                NSUserData = "New Tab";
                NSUUID = {length = 2, bytes = 0x0304};
            }
        )
        """, preferredLanguages: ["zh-Hans-CN"])

        #expect(services.count == 2)
        #expect(Set(services.map(\.id)).count == 2)
        #expect(Set(services.map(\.preferenceKey)).count == 2)
        #expect(Set(services.map(\.title)) == ["终端窗口", "终端标签页"])
    }

    @Test("文件路径文本与旧式文件列表均可发现，限定其他应用的服务被过滤")
    func filtersContextsAndFileTypes() throws {
        let base: [String: Any] = [
            "NSBundleIdentifier": "com.example.services",
            "NSBundlePath": "/Applications/Services.app",
            "NSMenuItem": ["default": "Test"],
            "NSMessage": "perform",
            "NSUUID": Data([1]),
        ]
        var textPath = base
        textPath["NSRequiredContext"] = ["NSTextContent": "FilePath"]
        textPath["NSSendTypes"] = ["public.plain-text"]
        var legacy = base
        legacy["NSUUID"] = Data([2])
        legacy["NSSendTypes"] = ["NSFilenamesPboardType"]
        var excluded = legacy
        excluded["NSUUID"] = Data([3])
        excluded["NSForbiddenContext"] = ["NSApplicationIdentifier": "com.apple.finder"]
        var otherApp = legacy
        otherApp["NSUUID"] = Data([4])
        otherApp["NSRequiredContext"] = ["NSApplicationIdentifier": ["com.example.editor"]]
        var alternatives = legacy
        alternatives["NSUUID"] = Data([5])
        alternatives["NSRequiredContext"] = [
            ["NSApplicationIdentifier": "com.example.editor"],
            ["NSApplicationIdentifier": "com.apple.finder"],
        ]

        let data = try PropertyListSerialization.data(
            fromPropertyList: [textPath, legacy, excluded, otherApp, alternatives, base],
            format: .xml, options: 0
        )
        let services = try SystemServiceCatalog.parse(String(decoding: data, as: UTF8.self))
        #expect(services.map(\.id).sorted() == [
            "com.example.services:01", "com.example.services:02", "com.example.services:05",
        ])
    }

    @Test("空目录与无法识别的目录格式分别处理")
    func emptyAndInvalidOutput() throws {
        #expect(try SystemServiceCatalog.parse("()") == [])
        #expect(throws: (any Error).self) {
            try SystemServiceCatalog.parse("unexpected output")
        }
    }
}
