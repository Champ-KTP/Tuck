import AppKit
import Combine

/// A single unoutlined wash. The real menu bar already supplies its
/// backdrop; a second blur above the app glyphs would soften the glyphs.
@MainActor
final class GlassSurface: NSView {
    private let isMenu: Bool
    private let behindButtons: Bool
    private var frost: GlassFrost
    private var glass: NSGlassEffectView?
    private let wash = CAGradientLayer()

    init(size: CGSize, isMenu: Bool, frost: GlassFrost, behindButtons: Bool = false) {
        self.behindButtons = behindButtons
        self.isMenu = isMenu
        self.frost = frost
        super.init(frame: CGRect(origin:.zero,size:size))
        wantsLayer = true
        setAccessibilityElement(false)
        layer?.masksToBounds = true
        if isMenu {
            // Grow the glass inside its fixed view. The edge facing the
            // Tuck handle stays put, including on a secondary display.
            wash.anchorPoint = CGPoint(x:1,y:0.5)
            wash.cornerCurve = .continuous
            wash.cornerRadius = bounds.height / 2
            wash.masksToBounds = true
        } else {
            layer?.cornerRadius = min(18,bounds.height / 2)
            layer?.cornerCurve = .continuous
        }
        wash.frame = bounds
        wash.startPoint = .init(x:0.48,y:1)
        wash.endPoint = .init(x:0.52,y:0)
        wash.locations = [0,0.56,1]
        wash.zPosition = 1
        layer?.addSublayer(wash)
        accessibilityChanged()
        NSWorkspace.shared.notificationCenter.addObserver(self,selector:#selector(accessibilityChanged),
            name:NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,object:nil)
    }
    required init?(coder: NSCoder) { nil }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    @objc private func accessibilityChanged() {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency {
            glass?.removeFromSuperview()
            glass = nil
        } else if !isMenu && glass == nil {
            // Clip the floating material inside its own perimeter so the
            // automatic specular border lives entirely outside the panel.
            let view = NSGlassEffectView(frame:bounds.insetBy(dx:-24,dy:-24))
            view.style = .clear
            view.cornerRadius = 0
            view.contentView = NSView(frame:view.bounds)
            addSubview(view)
            glass = view
        }
        apply(frost)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        if wash.superlayer != nil { apply(frost) }
    }

    // During a close, wait until the leftmost icons begin to disappear
    // before the glass retreats. Both finish in the same transaction.
    static let closeDuration = 0.15
    var besideTuck = true

    static func reveal(_ property: String, from: CGFloat, to: CGFloat, duration: CFTimeInterval,
                       curve: CAMediaTimingFunctionName, hold: CFTimeInterval) -> CAKeyframeAnimation {
        let animation = CAKeyframeAnimation(keyPath:property)
        animation.duration = duration
        if hold > 0 {
            animation.values = [from,from,to]
            animation.keyTimes = [0,NSNumber(value:hold/duration),1]
            animation.timingFunctions = [CAMediaTimingFunction(name:.linear),CAMediaTimingFunction(name:curve)]
        } else {
            animation.values = [from,to]
            animation.timingFunction = CAMediaTimingFunction(name:curve)
        }
        return animation
    }

    static func fade(_ layer: CALayer, open: Bool, animated: Bool) {
        let previous = layer.animation(forKey:"reveal") == nil ? nil : layer.presentation()?.opacity
        layer.removeAnimation(forKey:"reveal")
        let alpha: Float = open ? 1 : 0
        layer.opacity = alpha
        guard animated else {return}
        let fade = CABasicAnimation(keyPath:"opacity")
        fade.fromValue = previous ?? (1-alpha)
        fade.toValue = alpha
        fade.duration = 0.12
        layer.add(fade,forKey:"reveal")
    }

    func setExpanded(_ open: Bool, animated: Bool) {
        guard isMenu else {return}
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard besideTuck else {
            Self.fade(wash,open:open,animated:animated)
            return
        }
        let end: CGFloat = open ? bounds.width : 0
        let start: CGFloat
        if wash.animation(forKey:"unfold") != nil {
            start = wash.presentation()?.bounds.width ?? end
        } else { start = open ? 0 : bounds.width }
        wash.removeAnimation(forKey:"unfold")
        wash.bounds.size.width = end
        guard animated else {return}
        let grow = Self.reveal("bounds.size.width",from:start,to:end,
            duration:open ? 0.15 + 1.0/60 : Self.closeDuration,
            curve:open ? .easeOut : .easeIn,hold:open ? 1.0/60 : 0.05)
        wash.add(grow,forKey:"unfold")
    }

    func apply(_ value: GlassFrost) {
        frost = value
        let dark = effectiveAppearance.bestMatch(from:[.darkAqua,.aqua]) == .darkAqua
        let contrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        let base: CGFloat
        let white: CGFloat
        let light: CGFloat
        if isMenu {
            base = contrast ? min(0.13, value.bandTint) : value.bandTint
            white = dark ? 0.94 : 1
            light = 0.025
        } else {
            base = glass == nil ? 1 : max(contrast ? 0.66 : 0, value.shelfTint)
            white = dark ? 0.14 : 0.99
            light = dark ? 0.06 : 0.04
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        glass?.alphaValue = value.materialOpacity
        // Keep the centre darker behind light menu symbols. A soft
        // highlight across the top keeps the group visible on black.
        let shades: [CGFloat] = dark && behindButtons ? [0.82,0.035,0.34] : [white,white,white]
        wash.colors = zip(shades,[light,0,-light * 0.52]).map { shade, shift in
            let alpha = !isMenu && glass == nil ? 1 : min(1,max(0,base+shift))
            return NSColor(calibratedWhite:shade,alpha:alpha).cgColor
        }
        CATransaction.commit()
    }
}

/// One click-through band for the revealed set on each display.
@MainActor
final class GlassBand: ObservableObject {
    @Published private(set) var frost = Preferences.frost
    private weak var shelf: GlassSurface?
    private weak var strip: GlassSurface?
    private var dragging = false

    func stripBackground(_ size: CGSize) -> GlassSurface {
        let background = GlassSurface(size: size, isMenu: true, frost: frost, behindButtons: true)
        strip = background
        return background
    }

    func setFrost(_ value: Double) {
        let next = GlassFrost(value)
        guard next != frost else { return }
        frost = next
        for panel in panels { (panel.contentView as? GlassSurface)?.apply(next) }
        shelf?.apply(next)
        strip?.apply(next)
        if !dragging { Preferences.frost = next }
    }

    func editing(_ active: Bool) {
        dragging = active
        if !active && Preferences.frost != frost { Preferences.frost = frost }
    }

    func floatingContent(_ buttons: NSView, size: CGSize) -> NSView {
        let background = GlassSurface(size: size, isMenu: false, frost: frost)
        let root = NSView(frame: background.frame)
        root.addSubview(background)
        buttons.frame = root.bounds
        root.addSubview(buttons)
        shelf = background
        return root
    }

    private var panels: [NSPanel] = []

    var hasVisibleGroup: Bool { panels.contains(where: \.isVisible) }

    func setExpanded(_ open: Bool, animated: Bool) {
        for panel in panels where panel.isVisible {
            (panel.contentView as? GlassSurface)?.setExpanded(open,animated:animated)
        }
    }

    func close() {
        for window in panels {
            window.orderOut(nil)
            window.contentView = nil
        }
        panels.removeAll()
    }

    private func panel(_ frame: CGRect) -> NSPanel {
        let window = NSPanel(contentRect: frame, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: true)
        window.isOpaque = false
        window.backgroundColor = .clear
        // Disable the system's separate shrink-on-dismiss animation. A
        // quick hide must remove the old capsule before the icons move.
        window.animationBehavior = .none
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        window.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        window.setAccessibilityElement(false)
        window.contentView = GlassSurface(size: frame.size, isMenu: true, frost: frost)
        return window
    }

    @discardableResult
    func show(_ groups: [MenuBand.Group]) -> Int {
        let screens = NSScreen.screens
        guard let top = screens.first?.frame.maxY else { close(); return 0 }
        var frames = [(frame: CGRect, beside: Bool)]()
        for screen in screens {
            var notch: CGRect?
            if let l = screen.auxiliaryTopLeftArea, let r = screen.auxiliaryTopRightArea, r.minX > l.maxX {
                notch = CGRect(x: l.maxX, y: l.minY, width: r.minX - l.maxX, height: l.height)
            }
            for group in groups {
                guard let rect = MenuBand.displayFrame(group.frame,top:top,screen:screen.frame,notch:notch) else {continue}
                frames.append((rect,group.besideTuck))
                break
            }
        }
        if panels.count == frames.count && panels.allSatisfy(\.isVisible) {
            // Overflow can shift a whole strip after the first measurement.
            // Keep the same window even if its final origin or width changes.
            for (window, target) in zip(panels, frames) {
                let surface = window.contentView as? GlassSurface
                guard window.frame != target.frame || surface?.besideTuck != target.beside else {continue}
                let frame = target.frame
                let resize = window.frame.size != frame.size
                window.setFrame(frame, display: false, animate: false)
                if resize || surface?.besideTuck != target.beside {
                    let replacement = GlassSurface(size:frame.size,isMenu:true,frost:frost)
                    replacement.besideTuck = target.beside
                    window.contentView = replacement
                }
            }
            return panels.count
        }
        close()
        for (frame,beside) in frames {
            let window = panel(frame)
            let animated = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            if let surface = window.contentView as? GlassSurface {
                surface.besideTuck = beside
                surface.setExpanded(true,animated:animated)
            }
            window.orderFrontRegardless()
            panels.append(window)
        }
        return panels.filter(\.isVisible).count
    }
}
