import AppKit

/// Finder“服务”通道的拷贝路径。
///
/// FinderSync 扩展在“应用程序”等系统目录不会被 Finder 询问菜单，
/// 服务通道不受该限制，用来补齐这些位置。
final class CopyPathServiceProvider: NSObject {
    @objc func copyPath(
        _ pboard: NSPasteboard,
        userData: String,
        error: AutoreleasingUnsafeMutablePointer<NSString?>?
    ) {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [
            .urlReadingFileURLsOnly: true,
        ]
        let urls = (pboard.readObjects(forClasses: [NSURL.self], options: options) as? [NSURL])?
            .map { $0 as URL } ?? []

        guard !urls.isEmpty else {
            error?.pointee = "没有可拷贝的文件路径" as NSString
            return
        }

        let paths = urls.map(\.path).joined(separator: "\n")
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(paths, forType: .string)
    }
}
