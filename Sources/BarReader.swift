import Cocoa

enum MenuPermission {
    static let host = "com.apple.MenuBarAgent"

    /// Only ask for the menu host. Opening an individual app menu requires
    /// permission for that app. Discovery never requests it in the background.
    static func check(_ id: String = host, prompt: Bool = false) -> Bool {
        var options = [String: Any]()
        if #available(macOS 27.3, *) {
            options[kAXTrustedCheckOptionTargetBundleIdentifier as String] = id
        }
        // The SDK declares the prompt option as a writable C global.
        if prompt { options["AXTrustedCheckOptionPrompt"] = true }
        return AXIsProcessTrustedWithOptions(options as CFDictionary)
    }
}

enum BarReader {
    // Only inspect the menu host. Do not traverse contents belonging to other apps.
    static func scan(press target: String? = nil) -> [String:String]? {
        read(press: target)?.items
    }

    static func read(press target: String? = nil, geometry: Bool = false) -> MenuReading? {
        guard MenuPermission.check(),
              let host = NSRunningApplication.runningApplications(withBundleIdentifier: MenuPermission.host).first else { return nil }
        if let target {
            guard Plan.eligible(target) else { return nil }
            guard MenuPermission.check(target) else { return MenuReading(items: [target: "permission"]) }
        }
        let end = ProcessInfo.processInfo.systemUptime + 1.4
        let root = AXUIElementCreateApplication(host.processIdentifier)
        var output = [String:String]()
        let verify = target == nil && CommandLine.arguments.contains("-debugLog")
        var indicators = Set<String>()
        func get(_ el: AXUIElement, _ key: String) -> AnyObject? {
            guard ProcessInfo.processInfo.systemUptime < end, !Task.isCancelled else { return nil }
            AXUIElementSetMessagingTimeout(el, 0.12)
            var result: CFTypeRef?
            guard AXUIElementCopyAttributeValue(el, key as CFString, &result) == .success else { return nil }
            return result
        }
        var bands = [MenuBand]()
        let overflowID = "menu-bar-overflow-indicator"
        func bounds(_ node: AXUIElement) -> CGRect? {
            guard let position = get(node, kAXPositionAttribute), let size = get(node, kAXSizeAttribute),
                  CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
            var point = CGPoint.zero
            var extent = CGSize.zero
            guard AXValueGetValue(position as! AXValue, .cgPoint, &point),
                  AXValueGetValue(size as! AXValue, .cgSize, &extent) else { return nil }
            return CGRect(origin: point, size: extent)
        }
        var unavailable: String?
        func press(_ node: AXUIElement, owner: pid_t, depth: Int) -> String? {
            guard depth <= 3, !Task.isCancelled, ProcessInfo.processInfo.systemUptime < end else { return nil }
            var pid: pid_t = 0
            guard AXUIElementGetPid(node, &pid) == .success, pid == owner else { return nil }
            let role = get(node, kAXRoleAttribute) as? String ?? "?"
            guard !["AXMenu", "AXMenuItem", "AXWindow", "AXApplication"].contains(role) else { return nil }
            var attrs: CFArray?
            AXUIElementCopyActionNames(node, &attrs)
            let actions = attrs as? [String] ?? []
            unavailable = "unsupported " + role + " actions=" + actions.joined(separator: ",")
            for action in [kAXPressAction, kAXShowMenuAction] where actions.contains(action) {
                guard !Task.isCancelled, ProcessInfo.processInfo.systemUptime < end else { return nil }
                AXUIElementSetMessagingTimeout(node, 0.35)
                let result = AXUIElementPerformAction(node, action as CFString)
                if result == .actionUnsupported || result == .invalidUIElement { continue }
                return String(result.rawValue)
            }
            for child in (get(node, kAXChildrenAttribute) as? [AXUIElement] ?? []).prefix(8) {
                if let response = press(child, owner: owner, depth: depth + 1) { return response }
            }
            return nil
        }
        var matchedPID: pid_t?
        guard let windows = get(root, kAXChildrenAttribute) as? [AXUIElement] else { return nil }
        for window in windows.prefix(64) where get(window, kAXRoleAttribute) as? String == "AXWindow" {
            let frame = geometry ? bounds(window) : nil
            var slots = [MenuBand.Slot]()
            var complete = true
            var queue: [(AXUIElement, Int?)] = [(window, nil)]
            var visited = 0
            while let (node, slot) = queue.popLast() {
                visited += 1
                guard visited <= 512, ProcessInfo.processInfo.systemUptime < end, !Task.isCancelled else { return nil }
                var pid: pid_t = 0
                guard AXUIElementGetPid(node, &pid) == .success else { continue }
                if verify, let id = get(node, kAXIdentifierAttribute) as? String {
                    if id == "com.apple.menuextra.focusmode" { indicators.insert("Focus") }
                    if id.hasPrefix("av-module-pill-") { indicators.insert("AV") }
                    if id.hasPrefix("live-activity-pill-") { indicators.insert("Live") }
                    if id == "live-activity-pill-com.apple.accessibility.AXVisualSupportAgent" { indicators.insert("Protection") }
                }
                if pid == host.processIdentifier {
                    if let children = get(node, kAXChildrenAttribute) as? [AXUIElement] {
                        if let frame, slot == nil, frame.height <= 70 {
                            for child in children.reversed() {
                                let identifier = get(child, kAXIdentifierAttribute) as? String
                                if identifier == "MenuBarRevealShield" { continue }
                                let box = bounds(child)
                                if box == nil { complete = false }
                                let overflow = identifier == overflowID
                                queue.append((child, slots.count))
                                slots.append(.init(frame: box ?? .zero, id: nil, overflow: overflow,
                                                   expandedOverflow: identifier == "menu-bar-overflow-indicator-expanded"))
                            }
                        } else {
                            for child in children.reversed() { queue.append((child, slot)) }
                        }
                    }
                } else if let app = NSRunningApplication(processIdentifier: pid), let id = app.bundleIdentifier {
                    if target == id, Plan.eligible(id), !Task.isCancelled {
                        matchedPID = pid
                        if let result = press(node, owner: pid, depth: 0) { return MenuReading(items: [id: result]) }
                    }
                    output[id] = app.localizedName ?? id
                    if let slot {
                        if let previous = slots[slot].id, previous != id { complete = false }
                        slots[slot].id = id
                    }
                }
            }
            if let frame, complete, !slots.isEmpty {
                let band = MenuBand(frame: frame, slots: slots)
                bands.append(band)
            }
        }
        if let target, let pid = matchedPID, !Task.isCancelled {
            let app = AXUIElementCreateApplication(pid)
            if let extra = get(app, kAXExtrasMenuBarAttribute), CFGetTypeID(extra) == AXUIElementGetTypeID() {
                let bar = extra as! AXUIElement
                if let items = get(bar, kAXChildrenAttribute) as? [AXUIElement], items.count == 1,
                   let response = press(items[0], owner: pid, depth: 0) { return MenuReading(items: [target: response]) }
            }
            if let unavailable { return MenuReading(items: [target: unavailable]) }
        }
        if verify {
            print("Indicators visible: \(indicators.sorted()), app items: \(output.keys.filter(Plan.eligible).count)")
            fflush(nil)
        }
        return target == nil && !output.isEmpty ? MenuReading(items: output, bands: bands) : nil
    }
}
