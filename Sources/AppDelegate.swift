import Cocoa

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var controller: TuckController?
    func applicationDidFinishLaunching(_ notification: Notification) {
        let c = TuckController()
        controller = c
        c.start()
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        controller?.showChooser()
        return true
    }
    func applicationWillTerminate(_ notification: Notification) { controller?.shutdown() }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}
