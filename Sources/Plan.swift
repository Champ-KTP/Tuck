import Foundation

enum Plan {
    static let own = "com.champ.tuck"
    static func eligible(_ id: String) -> Bool {
        let key = id.lowercased()
        return !key.isEmpty && key != own && key != "com.apple" && !key.hasPrefix("com.apple.") &&
            !key.hasPrefix(own + ".") && !key.contains("/") && !key.contains("\0")
    }

    enum ReadDecision { case use, retry, waitForEvent }

    static func decide(_ menu: [String: String]?, retry: Bool) -> ReadDecision {
        if menu?[own] != nil { return .use }
        return retry ? .retry : .waitForEvent
    }

    struct Entry: Equatable {
        let owner: String
        let item: String
    }

    /// Use AX to identify the actual menu item, and the OS table to group
    /// helpers. Never resolve an ambiguous name by guessing which app it is.
    struct Catalog {
        var entries = [String: Entry]()
        var saved = [String]()
        var pins = [String: String]()

        init(names: [String], pins old: [String: String], known: [String: String],
             table: MenuTable, owned: Set<String>) {
            var labels = [String: String]()
            var aliases = [String: Set<String>]()
            var items = [String: String]()
            for id in known.keys.sorted() {
                guard let owner = table.owner(of: id), var label = known[id],
                      table.allowed[owner] == true || owned.contains(owner) else { continue }
                aliases[label, default: []].insert(owner)
                if owner != id && label.hasSuffix(" Helper") { label.removeLast(" Helper".count) }
                if label.isEmpty { label = owner }
                aliases[label, default: []].insert(owner)
                if items[owner] == nil || owner == id {
                    items[owner] = id
                    labels[owner] = label
                }
            }
            var title = [String: String]()
            for (owner, label) in labels {
                let pinnedElsewhere = old[label].map { table.owner(of: $0) != owner } ?? false
                let name = aliases[label]?.count == 1 && !pinnedElsewhere ? label : "\(label) (\(owner))"
                guard let item = items[owner] else { continue }
                entries[name] = Entry(owner: owner, item: item)
                title[owner] = name
            }
            var used = Set<String>()
            for original in names {
                let owner: String?
                if let pin = old[original] { owner = table.owner(of: pin) }
                else if let matches = aliases[original], matches.count == 1 { owner = matches.first }
                else { owner = entries[original]?.owner }
                if let owner, let name = title[owner], let item = items[owner] {
                    if used.insert(name).inserted { saved.append(name); pins[name] = item }
                } else if used.insert(original).inserted {
                    saved.append(original)
                    if let pin = old[original], Plan.eligible(pin) { pins[original] = pin }
                }
            }
        }
    }
}

/// A login can precede the availability of the file or the preferences
/// service. After this sequence only an external event can cause a new read.
struct AccessRetry {
    // Display wake can precede login by much longer than a menu refresh.
    // File and menu failures have independent, finite budgets.
    static let menu = AccessRetry(delays: [3500, 8000, 16000, 32000])
    private var failures = 0
    private let delays: [Int]
    init(delays: [Int] = [1200, 3500, 8000, 16000]) { self.delays = delays }

    mutating func delay(remembered: Bool) -> Int? {
        guard remembered else { return nil }
        guard failures < delays.count else { return nil }
        defer { failures += 1 }
        return delays[failures]
    }
}

enum Connection {
    case working, ready, permission, access, failed, incompatible, retry

    func retryOnWake(remembered: Bool) -> Bool {
        self == .failed || self == .working || (self == .access && remembered)
    }

    var title: String {
        switch self {
        case .working: return "Reading menu bar…"
        case .ready: return "Connected"
        case .permission: return "Accessibility access needed"
        case .access: return "Menu bar file unavailable"
        case .failed: return "Menu bar unavailable"
        case .incompatible: return "Unsupported menu bar format"
        case .retry: return "Couldn’t update the menu bar"
        }
    }

    var detail: String {
        switch self {
        case .permission: return "Tuck uses Accessibility to find icons and open their menus."
        case .access: return "Select only group.com.apple.controlcenter.plist. Tuck uses the individual app switches in that file."
        case .incompatible: return "Tuck stopped to protect your existing settings. Check your macOS version."
        case .retry: return "Check the app switches and retry to restore any pending changes."
        default: return "Your choices are saved on this Mac."
        }
    }

    var action: String? {
        switch self {
        case .ready, .working: return nil
        case .permission: return "Allow Accessibility"
        case .access: return "Choose File…"
        default: return "Retry"
        }
    }
}

enum ClickAction: String, CaseIterable {
    case bar = "Floating Bar"
    case toggle = "Show / Hide"

    static func resolve(floating: Bool, option: Bool) -> Self {
        floating && !option ? .bar : .toggle
    }
}
