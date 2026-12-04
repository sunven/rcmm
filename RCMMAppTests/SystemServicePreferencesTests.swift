import Foundation
import Testing
@testable import rcmm

struct SystemServicePreferencesTests {
    @Test("原生默认显示模式可为空或部分启用，缺失时保留未知状态")
    func handlesNativeDefaults() {
        #expect(SystemServicePreferences.state(record: nil, defaultModes: nil) == .unknown)
        #expect(SystemServicePreferences.state(record: nil, defaultModes: ["ServicesMenu"]) == .mixed)
        let enabled = SystemServicePreferences.setting(true, in: [:])
        #expect(SystemServicePreferences.state(record: enabled, defaultModes: nil) == .enabled)

        let defaults = SystemServiceDefaults.parse([
            NativeServiceDefaultsStub(key: "text-edit", modes: []),
            NativeServiceDefaultsStub(key: "folder-actions", modes: ["ContextMenu", "ServicesMenu"]),
            NativeServiceDefaultsStub(key: "duplicate", modes: []),
            NativeServiceDefaultsStub(key: "duplicate", modes: ["ContextMenu"]),
            NSObject(),
        ])
        #expect(defaults["text-edit"] == [])
        #expect(defaults["folder-actions"] == ["ContextMenu", "ServicesMenu"])
        #expect(defaults["duplicate"] == nil)
    }

    @Test("默认值、显式开关、部分启用与无效状态分别解析")
    func resolvesStates() {
        #expect(SystemServicePreferences.state(record: nil, defaultModes: ["ContextMenu", "ServicesMenu"]) == .enabled)
        #expect(SystemServicePreferences.state(record: nil, defaultModes: []) == .disabled)
        #expect(SystemServicePreferences.state(record: ["enabled_context_menu": false], defaultModes: ["ContextMenu", "ServicesMenu"]) == .mixed)
        #expect(SystemServicePreferences.state(record: ["presentation_modes": "invalid"], defaultModes: ["ContextMenu", "ServicesMenu"]) == .unknown)
        #expect(SystemServicePreferences.state(record: ["enabled_context_menu": "yes"], defaultModes: ["ContextMenu", "ServicesMenu"]) == .unknown)
        #expect(SystemServicePreferences.state(record: [
            "enabled_context_menu": true,
            "presentation_modes": ["ContextMenu": false],
        ], defaultModes: ["ContextMenu", "ServicesMenu"]) == .unknown)

        let disabled = SystemServicePreferences.setting(false, in: [:])
        #expect(SystemServicePreferences.state(record: disabled, defaultModes: ["ContextMenu", "ServicesMenu"]) == .disabled)
    }

    @Test("写入和恢复保留快捷键、其他显示模式和未知字段")
    func preservesUnownedFields() throws {
        let original: [String: Any] = [
            "key_equivalent": "@k",
            "presentation_modes": ["TouchBar": true],
            "future_field": ["custom": 42],
        ]
        let attempted = SystemServicePreferences.setting(false, in: original)
        #expect(attempted["key_equivalent"] as? String == "@k")
        #expect((attempted["presentation_modes"] as? [String: Any])?["TouchBar"] as? Bool == true)
        let restored = try #require(SystemServicePreferences.restoring(
            original: original, attempted: attempted, current: attempted
        ))
        #expect(NSDictionary(dictionary: restored).isEqual(to: original))
    }

    @Test("恢复仅处理仍属于本次操作的字段，保留外部新设置")
    func preservesConcurrentChanges() throws {
        let attempted = SystemServicePreferences.setting(false, in: [:])
        var current = attempted
        current["key_equivalent"] = "@n"
        current["enabled_context_menu"] = true
        current["presentation_modes"] = ["ContextMenu": true, "ServicesMenu": false, "TouchBar": true]
        let restored = try #require(SystemServicePreferences.restoring(
            original: nil, attempted: attempted, current: current
        ))
        #expect(restored["key_equivalent"] as? String == "@n")
        #expect(restored["enabled_context_menu"] as? Bool == true)
        #expect(restored["enabled_services_menu"] == nil)
        let modes = try #require(restored["presentation_modes"] as? [String: Any])
        #expect(modes["ContextMenu"] as? Bool == true)
        #expect(modes["TouchBar"] as? Bool == true)
        #expect(modes["ServicesMenu"] == nil)
    }

    @Test("恢复缺省记录与外部修改后的未知格式")
    func restoresAbsenceAndPreservesUnknownFormat() throws {
        let attempted = SystemServicePreferences.setting(false, in: [:])
        #expect(SystemServicePreferences.restoring(original: nil, attempted: attempted, current: attempted) == nil)
        var changed = attempted
        changed["presentation_modes"] = "new-format"
        let restored = try #require(SystemServicePreferences.restoring(original: nil, attempted: attempted, current: changed))
        #expect(restored["presentation_modes"] as? String == "new-format")
    }
}

private final class NativeServiceDefaultsStub: NSObject {
    @objc let serviceIdentifier: String
    @objc let defaultPresentationModes: NSSet

    init(key: String, modes: Set<String>) {
        serviceIdentifier = key
        defaultPresentationModes = modes as NSSet
    }
}
