import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let copyPathServiceProvider = CopyPathServiceProvider()

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard !AppModel.isRunningTests else { return }
        NSApp.servicesProvider = copyPathServiceProvider
    }
}
