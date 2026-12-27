import AppKit

/// Read the on-screen rectangle of My Notch. No window titles, pixels,
/// audio, activity data or cross-app Accessibility permissions are needed.
@MainActor
enum BarDisplays {
    static let notchID = "com.champktp.mynotch"

    static func spaces() -> [BarSpace] {
        let screens = NSScreen.screens
        guard let top = screens.first?.frame.maxY else {return []}
        let ids = Set(NSRunningApplication.runningApplications(withBundleIdentifier:notchID).map(\.processIdentifier))
        var live = [CGRect]()
        if !ids.isEmpty, let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],
                                                           kCGNullWindowID) as? [[String:Any]] {
            for entry in info {
                guard let id = entry[kCGWindowOwnerPID as String] as? pid_t, ids.contains(id),
                      let level = entry[kCGWindowLayer as String] as? Int, level >= NSWindow.Level.statusBar.rawValue,
                      let box = entry[kCGWindowBounds as String] as? [String:Any],
                      let frame = CGRect(dictionaryRepresentation:box as CFDictionary) else {continue}
                live.append(frame)
            }
        }
        return screens.map { screen in
            let frame = CGRect(x:screen.frame.minX,y:top-screen.frame.maxY,
                               width:screen.frame.width,height:screen.frame.height)
            var notch: CGRect?
            if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea,
               left.maxX < right.minX {
                notch = CGRect(x:left.maxX,y:frame.minY,width:right.minX-left.maxX,height:ceil(right.height))
            }
            return BarSpace(screen:frame,menuHeight:ceil(max(screen.safeAreaInsets.top,NSStatusBar.system.thickness)),
                            notch:notch,live:live,running:!ids.isEmpty)
        }
    }

    static func coordinates(_ rect: CGRect) -> CGRect {
        CGRect(x:rect.minX,y:(NSScreen.screens.first?.frame.maxY ?? 0) - rect.maxY,
               width:rect.width,height:rect.height)
    }
}

struct StripItem: Equatable {
    let id: String
    let owner: String
    let name: String
    let tucked: Bool
}

@MainActor
private final class StripButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// A local wheel handler. It never consumes events intended for a neighbouring app.
@MainActor
final class IconStrip: NSPanel {
    private let clip = NSClipView()
    private let previous = StripButton()
    private let next = StripButton()
    private var model: StripLayout
    private var offset: CGFloat
    private var items: [StripItem]
    private let select: (StripItem)->Void
    private let moved: ()->Void
    private var lastInteraction = -Double.infinity

    // The menu host animates a resized status item independently of its
    // reported bounds. No shortcuts ever travel on that moving surface.
    private let controls = NSView()

    private let surface: GlassSurface
    private let inline: Bool

    private var closing = false

    /// The window never moves. Reverse from the current mask if the user
    /// changes direction, keeping the current page and every hit target.
    func setExpanded(_ open: Bool, animated: Bool) {
        closing = !open
        guard let layer = controls.layer else {return}
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard inline else {
            if let root = contentView?.layer {GlassSurface.fade(root,open:open,animated:animated)}
            return
        }
        surface.setExpanded(open,animated:animated)
        controls.isHidden = !open && !animated
        guard animated else {layer.mask = nil; return}
        let w = controls.bounds.width
        // The leading edge crosses the row in 161 ms, just behind
        // the 150 ms glass. Each point fades over the remaining 64 ms.
        let feather = w * 0.4
        let start: CGFloat
        if let prior = layer.mask {
            start = prior.presentation()?.frame.minX ?? (open ? -feather : w)
        } else { start = open ? w : -feather }
        let end = open ? -feather : w
        let mask = CAGradientLayer()
        mask.anchorPoint = CGPoint(x:0,y:0.5)
        mask.frame = CGRect(x:end,y:0,width:w+feather,height:controls.bounds.height)
        mask.startPoint = CGPoint(x:0,y:0.5)
        mask.endPoint = CGPoint(x:1,y:0.5)
        let opaque = CGColor(gray:0,alpha:1)
        mask.colors = [CGColor(gray:0,alpha:0),opaque,opaque]
        mask.locations = [0,NSNumber(value:Double(feather/(w+feather))),1]
        let slide = GlassSurface.reveal("position.x",from:start,to:end,
            duration:open ? 0.225 + 1.0/60 : GlassSurface.closeDuration,
            curve:.linear,hold:open ? 1.0/60 : 0)
        if open {
            CATransaction.setCompletionBlock { [weak layer,weak mask] in
                if let layer, let mask, layer.mask === mask { layer.mask = nil }
            }
        }
        layer.mask = mask
        mask.add(slide,forKey:"reveal")
    }

    /// Keep the visual reference at the edge the user was browsing.
    struct Cursor {
        let item: String
        let column: Int
    }

    var cursor: Cursor? {
        let first = Int((offset / model.stride).rounded())
        let column = first + model.columns > model.selected.upperBound ? model.columns-1 : 0
        guard items.indices.contains(first+column) else {return nil}
        return Cursor(item:items[first+column].id,column:column)
    }

    init(frame: CGRect, inline: Bool, layout: StripLayout, items: [StripItem], glass: GlassBand, cursor: Cursor? = nil,
         select: @escaping (StripItem)->Void, moved: @escaping ()->Void) {
        self.inline = inline
        let height = min(26,frame.height-2)
        let inset = max(0,layout.arrow-2)
        surface = glass.stripBackground(CGSize(width:frame.width-2*inset,height:height))
        self.model = layout
        self.offset = layout.start
        self.items = items
        self.select = select
        self.moved = moved
        super.init(contentRect:frame,styleMask:[.nonactivatingPanel,.borderless],backing:.buffered,defer:true)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        animationBehavior = .none
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        level = NSWindow.Level(rawValue:NSWindow.Level.statusBar.rawValue + 1)
        collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.stationary,.ignoresCycle]
        let root = NSView(frame:CGRect(origin:.zero,size:frame.size))
        root.wantsLayer = true
        root.layer?.masksToBounds = true
        controls.wantsLayer = true
        if inline {
            // Give the empty area on each side of the chevrons a hit
            // surface, without outlining them or drawing a second band.
            controls.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.012).cgColor
            root.layer?.cornerRadius = frame.height / 2
        } else {
            root.layer?.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(0.96).cgColor
            root.layer?.cornerRadius = min(16,frame.height/2)
        }
        contentView = root
        let h = frame.height
        clip.frame = root.bounds.insetBy(dx:layout.arrow,dy:0)
        clip.drawsBackground = false
        clip.wantsLayer = true
        clip.layer?.masksToBounds = true
        clip.layer?.cornerRadius = min(5,h/2)
        // The glass belongs to the viewport. Scrolling the document under
        // it cannot reveal a gap at either end, even on an outside shortcut.
        surface.setFrameOrigin(.init(x:inset,y:(h-height)/2))
        root.addSubview(surface)
        controls.frame = root.bounds
        controls.layer?.masksToBounds = true
        root.addSubview(controls)
        controls.addSubview(clip)
        if layout.arrow > 0 {
            for (button,left) in [(previous,true),(next,false)] {
                button.frame = CGRect(x:left ? 0 : frame.width-layout.arrow,y:0,width:layout.arrow,height:h)
                let symbol = left ? "chevron.left" : "chevron.right"
                button.image = NSImage(systemSymbolName:symbol,accessibilityDescription:nil)?
                    .withSymbolConfiguration(.init(pointSize:9,weight:.medium))
                let label = left ? "Scroll left" : "Scroll right"
                configure(button,label:label,action:#selector(page(_:)))
                button.toolTip = label
                button.setAccessibilityHelp(label)
                controls.addSubview(button)
            }
        }
        populate(cursor)
    }

    /// Refresh in place when an app joins or leaves without changing
    /// the size of the row. Preserve the shortcut under the user's eye.
    func update(items next: [StripItem]) -> Bool {
        guard next != items else { return true }
        guard let before = next.firstIndex(where: \.tucked) else {return false}
        let count = next.filter(\.tucked).count
        guard let layout = StripLayout(room:model.width,before:before,count:count,after:next.count-before-count),
              layout.columns == model.columns, layout.stride == model.stride,
              layout.arrow == model.arrow else {return false}
        let position = cursor
        items = next
        model = layout
        populate(position)
        return true
    }

    private func populate(_ cursor: Cursor?) {
        let h = clip.frame.height
        let document = NSView(frame:CGRect(x:0,y:0,width:CGFloat(model.total)*model.stride,height:h))
        // The mask already removes the padding in a launcher icon. Match
        // native status artwork while keeping the full column as its target.
        let side = max(10,min(16,model.stride-6,h-4))
        for (index,item) in items.enumerated() {
            let button = StripButton(frame:CGRect(x:CGFloat(index)*model.stride,y:0,width:model.stride,height:h))
            button.image = MenuGlyph.image(id:item.id,owner:item.owner,name:item.name,side:side)
            button.alphaValue = item.tucked || NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? 1 : 0.90
            configure(button,label:item.name,action:#selector(chosen(_:)))
            button.tag = index
            let section = item.tucked ? "Tucked" : "Menu bar"
            button.toolTip = item.name + " · " + section
            button.setAccessibilityHelp(section)
            document.addSubview(button)
        }
        clip.documentView = document
        var start = model.start
        if let cursor, let i = items.firstIndex(where:{ $0.id == cursor.item }) {
            start = CGFloat(i - min(model.columns-1,cursor.column)) * model.stride
        }
        move(to:start, user:false)
    }

    private func configure(_ button: NSButton, label: String, action: Selector) {
        button.title = ""
        button.imagePosition = .imageOnly
        button.imageScaling = .scaleProportionallyDown
        button.isBordered = false
        button.contentTintColor = .labelColor
        button.setButtonType(.momentaryChange)
        button.setAccessibilityLabel(label)
        button.target = self
        button.action = action
    }

    @objc private func chosen(_ sender: NSButton) {
        guard !closing, sender.superview === clip.documentView, items.indices.contains(sender.tag) else { return }
        select(items[sender.tag])
    }

    @objc private func page(_ sender: NSButton) {
        move(to:model.next(offset,by:sender === previous ? -1 : 1))
    }

    private func move(to value: CGFloat, user: Bool = true) {
        guard !closing || !user else {return}
        if user, controls.layer?.mask != nil {
            controls.layer?.mask = nil
            surface.setExpanded(true,animated:false)
        }
        offset = model.clamp(value)
        // A new document starts at the selected page, never at page zero.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        clip.scroll(to:NSPoint(x:offset,y:0))
        CATransaction.commit()
        previous.isEnabled = offset > 0.01
        next.isEnabled = offset < model.maxOffset - 0.01
        previous.alphaValue = previous.isEnabled ? 0.72 : 0.14
        next.alphaValue = next.isEnabled ? 0.72 : 0.14
        let now = ProcessInfo.processInfo.systemUptime
        if user && now - lastInteraction > 0.85 { lastInteraction = now; moved() }
    }

    /// Only accept a pointer press once that part of the row is visible.
    /// VoiceOver actions and the separate Tuck handle stay available.
    private func revealed(at x: CGFloat) -> Bool {
        if closing {return false}
        guard let mask = controls.layer?.mask else { return true }
        guard let edge = mask.presentation()?.frame.minX else { return false }
        return x >= edge + controls.bounds.width * 0.1
    }

    /// Transparent parts of a status window may be routed to the
    /// underlying Tuck button. Only handle points inside our own strip.
    func handleStatusClick(at point: NSPoint) -> Bool {
        guard isVisible, frame.contains(point) else { return false }
        let x = point.x - frame.minX
        guard revealed(at:x) else { return true }
        if x < model.arrow { page(previous) }
        else if x >= frame.width - model.arrow { page(next) }
        else {
            let index = Int(floor((x - model.arrow + clip.bounds.minX) / model.stride))
            if items.indices.contains(index) { select(items[index]) }
        }
        return true
    }

    func scroll(dx: CGFloat, dy: CGFloat, precise: Bool, ended: Bool) {
        let position = model.wheel(offset,dx:dx,dy:dy,precise:precise)
        move(to:ended ? model.next(position,by:0) : position)
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown && !revealed(at:event.locationInWindow.x) { return }
        guard event.type == .scrollWheel else { super.sendEvent(event); return }
        scroll(dx:event.scrollingDeltaX,dy:event.scrollingDeltaY,precise:event.hasPreciseScrollingDeltas,
               ended:event.momentumPhase.contains(.ended) || event.phase.contains(.ended))
    }
}
