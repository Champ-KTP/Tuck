import Foundation

/// One bounded 0...100 setting for the bar and the floating background.
struct GlassFrost: Equatable {
    static let standard = GlassFrost(35)
    let percent: Int
    init(_ value: Double) {
        percent = value.isFinite ? Int(min(100, max(0, value)).rounded()) : 35
    }

    private var amount: CGFloat { CGFloat(percent) / 100 }
    var materialOpacity: CGFloat { 0.46 + 0.54 * amount }
    var bandTint: CGFloat { 0.043 + 0.15 * amount }
    var shelfTint: CGFloat { 0.06 + 0.70 * amount }
}

/// Small typed wrapper around UserDefaults for the app's own settings.
@MainActor
enum Preferences {
    private static let defaults = UserDefaults.standard

    private enum Key {
        static let frost = "glassFrost"
        static let autoHideEnabled = "autoHideEnabled"
        static let autoHideSeconds = "autoHideSeconds"
        static let tuckedApps = "tuckedApps"
    }

    static var frost: GlassFrost {
        get {
            guard let number = defaults.object(forKey: Key.frost) as? NSNumber,
                  CFGetTypeID(number) == CFNumberGetTypeID() else { return .standard }
            return GlassFrost(number.doubleValue)
        }
        set {
            if newValue == .standard { defaults.removeObject(forKey: Key.frost) }
            else { defaults.set(newValue.percent, forKey: Key.frost) }
        }
    }

    static var tuckFocus: Bool {
        get { defaults.bool(forKey: "perApp.tuckFocus") }
        set {
            if newValue { defaults.set(true, forKey: "perApp.tuckFocus") }
            else { defaults.removeObject(forKey: "perApp.tuckFocus") }
        }
    }

    static var floating: Bool {
        get { defaults.object(forKey: "tuck2.floating") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "tuck2.floating") }
    }
    static var pinned: [String:String] {
        get { defaults.dictionary(forKey: "tuck2.pins") as? [String:String] ?? [:] }
        set { defaults.set(newValue, forKey: "tuck2.pins") }
    }
    static var autoHideEnabled: Bool {
        get { defaults.object(forKey: Key.autoHideEnabled) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Key.autoHideEnabled) }
    }

    /// Seconds to wait after showing the tucked icons before hiding them again.
    static var autoHideSeconds: Double {
        get {
            let v = defaults.double(forKey: Key.autoHideSeconds)
            return v > 0 ? v : 10
        }
        set { defaults.set(newValue, forKey: Key.autoHideSeconds) }
    }

    /// Preserve unavailable choices until the user removes them.
    static var tuckedApps: [String] {
        get { defaults.stringArray(forKey: Key.tuckedApps) ?? [] }
        set { defaults.set(newValue, forKey: Key.tuckedApps) }
    }
}
