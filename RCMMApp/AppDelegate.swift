import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let copyPathServiceProvider = CopyPathServiceProvider()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.servicesProvider = copyPathServiceProvider
    }
}
