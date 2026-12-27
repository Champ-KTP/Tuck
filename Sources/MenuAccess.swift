import Cocoa

/// A separate, exact-file grant for each of two independent features.
@MainActor
final class MenuAccess: NSObject, NSOpenSavePanelDelegate {
    enum Purpose { case visibility, layout }

    private static let base = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Group Containers", isDirectory: true)
    static let file = base.appendingPathComponent("group.com.apple.controlcenter/Library/Preferences/group.com.apple.controlcenter.plist")
    static let layoutFile = base.appendingPathComponent("com.apple.MenuBar/Library/Preferences/com.apple.MenuBar.plist")
    static let domain = file.deletingPathExtension().path
    private let purpose: Purpose
    private var target: URL { purpose == .layout ? Self.layoutFile : Self.file }
    private var bookmarkKey: String { purpose == .layout ? "perApp.layoutFile" : "perApp.controlCenterFile" }
    private static let scopedKey = "perApp.controlCenterScoped"

    init(_ purpose: Purpose = .visibility) {
        self.purpose = purpose
        super.init()
    }
    private var lease: MenuFileLease?
    private var panel: NSOpenPanel?
    var granted: Bool { lease != nil }
    var persistent: Bool { lease?.needsSave == false }
    var remembered: Bool { UserDefaults.standard.data(forKey: bookmarkKey) != nil }

    private func matches(_ url: URL) -> Bool {
        MenuFileLease.matches(url, file: target) && url.resolvingSymlinksInPath().path == target.path
    }

    func resume() {
        let defaults = UserDefaults.standard
        guard !granted, let bookmark = defaults.data(forKey: bookmarkKey) else { return }
        lease = MenuFileLease.resolve(bookmark, scoped: purpose == .layout || defaults.bool(forKey: Self.scopedKey), file: target)
    }

    // Do not overwrite the user's bookmark based on metadata alone. Even
    // a regular file may still be inaccessible to the preferences service.
    func confirmRead() {
        guard let lease, lease.needsSave, let data = lease.renew() else { return }
        let defaults = UserDefaults.standard
        defaults.set(data, forKey: bookmarkKey)
        if purpose == .visibility { defaults.set(true, forKey: Self.scopedKey) }
    }

    func forget() {
        close()
        UserDefaults.standard.removeObject(forKey: bookmarkKey)
        if purpose == .visibility { UserDefaults.standard.removeObject(forKey: Self.scopedKey) }
    }

    func close() { lease = nil }

    func choose(_ completion: @escaping (Bool) -> Void) {
        if let panel { panel.makeKeyAndOrderFront(nil); return }
        let picker = NSOpenPanel()
        panel = picker
        picker.title = purpose == .layout ? "Tuck • Icon Order" : "Tuck • Menu Bar Access"
        picker.message = purpose == .layout
            ? "Select com.apple.MenuBar.plist to keep your chosen icons together beside Tuck. Only the icon order is used. Cancel to keep the current order."
            : "Select group.com.apple.controlcenter.plist to let Tuck show and hide only the apps you choose."
        picker.prompt = "Allow"
        picker.canChooseDirectories = false
        picker.canChooseFiles = true
        picker.allowsMultipleSelection = false
        picker.canCreateDirectories = false
        picker.resolvesAliases = false
        picker.directoryURL = target.deletingLastPathComponent()
        picker.nameFieldStringValue = target.lastPathComponent
        picker.delegate = self
        NSApp.activate(ignoringOtherApps: true)
        picker.begin { [weak self] response in
            guard let self else { return }
            self.panel = nil
            guard response == .OK, let url = picker.url, self.matches(url) else { completion(false); return }
            self.lease = MenuFileLease(url, file: self.target, selected: true, needsSave: true)
            completion(self.granted)
        }
    }

    func panel(_ sender: Any, shouldEnable url: URL) -> Bool {
        url.hasDirectoryPath || MenuFileLease.matches(url, file: target)
    }
    func panel(_ sender: Any, validate url: URL) throws {
        if !matches(url) {
            throw NSError(domain: "Tuck", code: 1, userInfo: [NSLocalizedDescriptionKey: "Select only \(target.lastPathComponent)."])
        }
    }
}

/// One balanced scope for the exact chosen file. An implicit bookmark
/// from 2.3 is useful for migration only while its original grant works.
final class MenuFileLease {
    private let url: URL
    private let started: Bool
    private(set) var needsSave: Bool

    static func matches(_ url: URL, file: URL) -> Bool {
        url.isFileURL && (url.host ?? "").isEmpty && url.path == file.path && !url.hasDirectoryPath
    }

    init?(_ url: URL, file: URL, selected: Bool, needsSave: Bool) {
        guard Self.matches(url, file: file) else { return nil }
        let active = url.startAccessingSecurityScopedResource()
        // An Open panel can supply an already-active scope. Saved choices
        // must always start their own scope, even if a path happens to exist.
        guard active || selected else { return nil }
        self.url = url
        self.started = active
        self.needsSave = needsSave
        // Test read access without reading the plist or following symlinks.
        let fd = open(file.path, O_RDONLY | O_NOFOLLOW_ANY | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
    }

    deinit { if started { url.stopAccessingSecurityScopedResource() } }

    static func resolve(_ data: Data, scoped: Bool, file: URL) -> MenuFileLease? {
        var options: URL.BookmarkResolutionOptions = [.withoutUI, .withoutMounting, .withoutImplicitStartAccessing]
        if scoped { options.insert(.withSecurityScope) }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: options,
                                 relativeTo: nil, bookmarkDataIsStale: &stale) else { return nil }
        return MenuFileLease(url, file: file, selected: false, needsSave: !scoped || stale)
    }

    func renew() -> Data? {
        guard needsSave,
              let data = try? url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil),
              Self.resolve(data, scoped: true, file: url) != nil else { return nil }
        needsSave = false
        return data
    }
}
