import Foundation

/// Only the per-host presentation of the Focus menu extra. No access to the
/// active Focus, notification rules, schedules, audio, or other modules.
@MainActor
final class FocusIcon {
    enum Original: Int {
        case systemDefault = -1, visible = 2, alwaysVisible = 18
        var value: Int? { self == .systemDefault ? nil : rawValue }
    }
    enum Failure: Error { case unsupported, storage, changed }
    private static let hidden = 8
    private var original: Original?
    private let read: () throws -> Int?
    private let write: (Int?) throws -> Void
    private let record: (Original?) throws -> Void
    var ownsSwitch: Bool { original != nil }

    init(original: Original?, read: @escaping () throws -> Int?,
         write: @escaping (Int?) throws -> Void, record: @escaping (Original?) throws -> Void) {
        self.original = original
        self.read = read
        self.write = write
        self.record = record
    }

    static func live() -> FocusIcon {
        let key = "FocusModes" as CFString
        let domain = "com.apple.controlcenter" as CFString
        let recovery = "perApp.restoreFocus"
        let defaults = UserDefaults.standard
        let previous = (defaults.object(forKey: recovery) as? Int).flatMap(Original.init)
        func sync() throws {
            guard CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, kCFPreferencesCurrentHost)
                else { throw Failure.storage }
        }
        return FocusIcon(original: previous, read: {
            try sync()
            guard let raw = CFPreferencesCopyValue(key, domain, kCFPreferencesCurrentUser, kCFPreferencesCurrentHost) else { return nil }
            guard CFGetTypeID(raw) == CFNumberGetTypeID(), let n = raw as? Int, n >= 0 else { throw Failure.unsupported }
            return n
        }, write: { value in
            let number = value.map { NSNumber(value: $0) }
            CFPreferencesSetValue(key, number, domain, kCFPreferencesCurrentUser, kCFPreferencesCurrentHost)
            try sync()
        }, record: { original in
            if let original { defaults.set(original.rawValue, forKey: recovery) }
            else { defaults.removeObject(forKey: recovery) }
            guard defaults.synchronize() else { throw Failure.storage }
        })
    }

    private func save(_ value: Original?) throws {
        try record(value)
        original = value
    }

    func apply(hidden: Bool) throws {
        guard original != nil || hidden else { return }
        let current = try read()
        if let original {
            // If another app or the user changed this key, leave their new value.
            guard current == Self.hidden else {
                try save(nil)
                if hidden { throw Failure.changed }
                return
            }
            if hidden { return }
            try write(original.value)
            guard try read() == original.value else { throw Failure.storage }
            try save(nil)
            return
        }
        if current == Self.hidden || current == 24 { return }
        let before: Original
        switch current {
        case nil: before = .systemDefault
        case 2: before = .visible
        case 18: before = .alwaysVisible
        default: throw Failure.unsupported
        }
        try save(before)
        guard try read() == current else {
            try save(nil)
            throw Failure.changed
        }
        try write(Self.hidden)
        guard try read() == Self.hidden else { throw Failure.storage }
    }
}
