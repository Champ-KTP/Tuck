import Cocoa

@main
@MainActor
enum TuckMain {
    static func main() {
        let app = NSApplication.shared
        if let id = Bundle.main.bundleIdentifier,
           let alreadyRunning = NSRunningApplication.runningApplications(withBundleIdentifier: id)
            .first(where: { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier && !$0.isTerminated }) {
            alreadyRunning.activate(options: [])
            return
        }
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}
