import Cocoa

/// Plain mouse surface over the verified handle only. A menu-host click can
/// paint the whole status slot before AppKit delivers the button action.
/// There is no button cell, hover tint, animation, shadow or keyboard focus.
@MainActor
final class HandlePanel: NSPanel {
    enum Action: Equatable { case toggle(option: Bool), menu }
    private let activate: (Action) -> Void
    private let recheck: () -> Void
    private var down: NSEvent.EventType?
    private var commandObserver: Any?
    private var localCommandObserver: Any?

    init(frame: CGRect, activate: @escaping (Action) -> Void, recheck: @escaping () -> Void) {
        self.activate = activate
        self.recheck = recheck
        super.init(contentRect:frame,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        level = NSWindow.Level(rawValue:NSWindow.Level.statusBar.rawValue+2)
        animationBehavior = .none
        isOpaque = false
        // Fully clear pixels pass clicks through to MenuBarAgent. Use a
        // constant single shade, independent of press and appearance.
        backgroundColor = NSColor.black.withAlphaComponent(0.012)
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.stationary,.ignoresCycle]
        setAccessibilityElement(false)
        contentView?.setAccessibilityElement(false)
        let tracking = NSTrackingArea(rect:.zero,options:[.activeAlways,.inVisibleRect,.mouseEnteredAndExited],
                                      owner:self,userInfo:nil)
        contentView?.addTrackingArea(tracking)
    }

    override var canBecomeKey: Bool {false}
    override var canBecomeMain: Bool {false}

    private func endHover() {
        if let commandObserver {NSEvent.removeMonitor(commandObserver)}
        if let localCommandObserver {NSEvent.removeMonitor(localCommandObserver)}
        commandObserver = nil
        localCommandObserver = nil
    }

    func dismiss() {
        down = nil
        endHover()
        orderOut(nil)
        ignoresMouseEvents = false
    }

    // Only while the pointer is over this handle, let Command-drag go
    // straight to macOS. Observe modifier changes, never keys or text.
    private func updateCommand() {
        let command = NSEvent.modifierFlags.contains(.command)
        if command { down = nil }
        let wasPassing = ignoresMouseEvents
        if command != wasPassing { ignoresMouseEvents = command }
        if wasPassing && !command {
            if !frame.contains(NSEvent.mouseLocation) {endHover()}
            recheck()
        }
    }

    override func mouseEntered(with event: NSEvent) {
        guard isVisible, commandObserver == nil && localCommandObserver == nil else {return}
        commandObserver = NSEvent.addGlobalMonitorForEvents(matching:.flagsChanged) { [weak self] _ in
            self?.updateCommand()
        }
        localCommandObserver = NSEvent.addLocalMonitorForEvents(matching:.flagsChanged) { [weak self] e in
            self?.updateCommand()
            return e
        }
        updateCommand()
        recheck()
    }
    override func mouseExited(with event: NSEvent) {
        if !ignoresMouseEvents {endHover()}
    }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown, .rightMouseDown:
            down = !event.modifierFlags.contains(.command) && contentLayoutRect.contains(event.locationInWindow)
                ? event.type : nil
        case .leftMouseDragged, .rightMouseDragged:
            break
        case .leftMouseUp, .rightMouseUp:
            let first = down
            down = nil
            guard first == (event.type == .leftMouseUp ? .leftMouseDown : .rightMouseDown),
                  contentLayoutRect.contains(event.locationInWindow), !event.modifierFlags.contains(.command)
            else { return }
            if event.type == .rightMouseUp || event.modifierFlags.contains(.control) {activate(.menu)}
            else {activate(.toggle(option:event.modifierFlags.contains(.option)))}
        default: super.sendEvent(event)
        }
    }
}

/// The look of Tuck's menu bar button. Every style is a tiny template image
/// (the system tints it for light/dark menu bars) with a "tucked" and a
/// "peeking" variant.
enum IconStyle: String, CaseIterable {
    case chevron, dot, line, ellipsis

    var title: String {
        switch self {
        case .chevron: return "Thin Chevron  ‹"
        case .dot: return "Dot  •"
        case .line: return "Line  |"
        case .ellipsis: return "Ellipsis  ···"
        }
    }

    static var current: IconStyle {
        get { IconStyle(rawValue: UserDefaults.standard.string(forKey: "iconStyle") ?? "") ?? .dot }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "iconStyle") }
    }

    // The host may still report the collapsed button when space is
    // reserved. Both marks must fit the same canvas, including Line's pair.
    var handleWidth: CGFloat {
        switch self {
        case .chevron, .dot, .line: return 9
        case .ellipsis: return 15
        }
    }

    /// An empty template alone does not suppress the button's pressed
    /// background. Make the whole control transparent before resizing it.
    /// NSButton still handles clicks while transparent.
    @MainActor
    func display(on button: NSButton, collapsed: Bool, leadingSpace: CGFloat, reserving: Bool) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            context.allowsImplicitAnimation = false
            if reserving {
                button.isTransparent = true
                button.highlight(false)
            }
            button.image = image(collapsed:collapsed,leadingSpace:leadingSpace,reserving:reserving)
            button.setAccessibilityLabel("Tuck")
            if !reserving { button.isTransparent = false }
        }
    }

    /// `collapsed` = icons are tucked away.
    func image(collapsed: Bool, leadingSpace: CGFloat = 0, reserving: Bool = false) -> NSImage {
        let height: CGFloat = 18
        let style = self
        let image = NSImage(size: NSSize(width: handleWidth + leadingSpace, height: height), flipped: false) { rect in
            // AppKit sizes a status button before the menu host moves it.
            // Only the handle belongs here. The shortcuts and glass live
            // in the stationary panel once the slot is clear.
            if reserving { return true }
            NSColor.black.setStroke()
            NSColor.black.setFill()
            let midX = rect.midX + leadingSpace / 2, midY = rect.midY
            switch style {
            case .chevron:
                // Hairline chevron, 4.5 × 9 pt.
                let path = NSBezierPath()
                path.lineWidth = 1.3
                path.lineCapStyle = .round
                path.lineJoinStyle = .round
                let dx: CGFloat = collapsed ? 2.25 : -2.25
                path.move(to: NSPoint(x: midX + dx, y: midY + 4.5))
                path.line(to: NSPoint(x: midX - dx, y: midY))
                path.line(to: NSPoint(x: midX + dx, y: midY - 4.5))
                path.stroke()
            case .dot:
                if collapsed {
                    NSBezierPath(ovalIn: NSRect(x: midX - 2.5, y: midY - 2.5, width: 5, height: 5)).fill()
                } else {
                    let ring = NSBezierPath(ovalIn: NSRect(x: midX - 3, y: midY - 3, width: 6, height: 6))
                    ring.lineWidth = 1.2
                    ring.stroke()
                }
            case .line:
                let xs: [CGFloat] = collapsed ? [midX] : [midX - 2, midX + 2]
                for x in xs {
                    NSBezierPath(roundedRect: NSRect(x: x - 0.7, y: midY - 5.5, width: 1.4, height: 11),
                                 xRadius: 0.7, yRadius: 0.7).fill()
                }
            case .ellipsis:
                if collapsed {
                    for offset in [-4.5, 0, 4.5] as [CGFloat] {
                        NSBezierPath(ovalIn: NSRect(x: midX + offset - 1.25, y: midY - 1.25, width: 2.5, height: 2.5)).fill()
                    }
                } else {
                    NSBezierPath(roundedRect: NSRect(x: midX - 4.5, y: midY - 0.7, width: 9, height: 1.4),
                                 xRadius: 0.7, yRadius: 0.7).fill()
                }
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = collapsed ? "Show tucked icons" : "Hide tucked icons"
        return image
    }
}
