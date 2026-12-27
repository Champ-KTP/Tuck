import AppKit

/// An invisible local fixture. No menu bar items, system preferences,
/// accessibility events, screenshots or external applications are used.
@main @MainActor
enum StripAppKit {
    static func main() {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let glass = GlassBand()
        let layout = StripLayout(room:163,before:1,count:7,after:1)!
        let items = (0..<layout.total).map { index in
            StripItem(id:"org.example.test\(index)",owner:"org.example.test\(index)",
                      name:"Item \(index)",tucked:layout.selected.contains(index))
        }
        var actions = [String]()
        var movements = 0
        let panel = IconStrip(frame:CGRect(x:0,y:0,width:layout.width,height:28),inline:true,
                              layout:layout,items:items,glass:glass,select:{ actions.append($0.name) },
                              moved:{ movements += 1 })
        guard let root = panel.contentView, let controls = root.subviews.last,
              let clip = controls.subviews.compactMap({ $0 as? NSClipView }).first,
              let document = clip.documentView, let wash = root.subviews.first,
              let surface = wash.layer?.sublayers?.first as? CAGradientLayer else {fatalError("Missing strip")}
        let fixed = wash.frame
        let box = panel.frame
        func assertGlass() {
            precondition(wash.superview === root && wash.frame == fixed)
            precondition(panel.frame == box && controls.frame == root.bounds && controls.superview === root)
            precondition(root.layer?.masksToBounds == true && controls.layer?.masksToBounds == true)
            precondition(clip.superview === controls && wash !== controls && surface.mask == nil)
            precondition(wash.frame.minX <= clip.frame.minX && wash.frame.maxX >= clip.frame.maxX)
            precondition(root.bounds.contains(wash.frame))
            precondition(surface.bounds.size == wash.bounds.size && !surface.isHidden)
            precondition(clip.documentView?.subviews.allSatisfy { $0 is NSButton } == true)
        }
        assertGlass()
        precondition(!panel.isVisible && !panel.hasShadow && !panel.ignoresMouseEvents)
        precondition(document.subviews.count == items.count)
        precondition(clip.layer?.masksToBounds == true)
        precondition(wash.layer?.borderWidth == 0 && wash.layer?.sublayers?.count == 1)
        precondition(wash.layer?.sublayers?.first is CAGradientLayer)
        precondition(clip.bounds.minX == layout.start)
        let y = clip.frame.midY
        func button(_ x: CGFloat) -> NSButton {
            guard let b = root.hitTest(CGPoint(x:x,y:y)) as? NSButton else { fatalError("Hit outside button") }
            return b
        }
        func activate(_ button: NSButton) {
            precondition(button.sendAction(button.action,to:button.target))
        }
        func checkButtons() {
            for n in 0..<layout.columns {
                let x = layout.arrow + (CGFloat(n)+0.5)*layout.stride
                let b = button(x)
                precondition(!b.isTransparent && b.image?.isTemplate == true)
                let frame = b.convert(b.bounds,to:root)
                precondition(clip.frame.contains(frame) && abs(frame.midX-x)<0.1)
            }
        }
        let startFrames = controls.subviews.map(\.frame)
        panel.setExpanded(true,animated:true)
        guard let layer = controls.layer else { fatalError("Missing control layer") }
        checkReveal(in:panel)
        precondition(startFrames == controls.subviews.map(\.frame) && clip.bounds.minX == layout.start)
        checkButtons()
        panel.setExpanded(true,animated:false)
        precondition(layer.mask == nil && layer.animation(forKey:"reveal") == nil && layer.opacity == 1)
        precondition(surface.animation(forKey:"unfold") == nil && surface.frame == wash.bounds)
        precondition(startFrames == controls.subviews.map(\.frame) && clip.bounds.minX == layout.start)
        panel.setExpanded(true,animated:true)
        panel.scroll(dx:0,dy:0,precise:true,ended:true)
        precondition(layer.mask == nil && surface.animation(forKey:"unfold") == nil)
        assertGlass()

        let below = IconStrip(frame:box,inline:false,layout:layout,items:items,
                              glass:glass,select:{_ in},moved:{})
        let bottomLayer = below.contentView!.layer!
        below.setExpanded(true,animated:true)
        precondition(bottomLayer.mask == nil && bottomLayer.animation(forKey:"reveal") != nil)
        precondition(below.contentView!.subviews[0].layer!.sublayers!.first!.animation(forKey:"unfold") == nil)
        below.setExpanded(true,animated:false)
        precondition(bottomLayer.animation(forKey:"reveal") == nil)
        below.setExpanded(false,animated:true)
        precondition(bottomLayer.opacity == 0 && bottomLayer.mask == nil)
        below.setExpanded(true,animated:false)
        precondition(bottomLayer.opacity == 1)
        let left = button(8), right = button(layout.width-8)
        precondition(left.image != nil && right.image != nil)
        precondition(left.isEnabled && right.isEnabled)
        let start = layout.arrow + layout.stride/2
        panel.setExpanded(false,animated:true)
        guard let mask = layer.mask,
              let slide = mask.animation(forKey:"reveal") as? CAKeyframeAnimation,
              let fold = surface.animation(forKey:"unfold") as? CAKeyframeAnimation else {
            fatalError("Missing closing animation")
        }
        precondition(mask.frame.minX == box.width && surface.bounds.width == 0)
        precondition(slide.duration == fold.duration && fold.duration == 0.15)
        precondition(fold.keyTimes![1].doubleValue > 0 && fold.values?.count == 3)
        precondition(surface.frame.maxX == wash.bounds.maxX && panel.frame == box)
        activate(button(start))
        activate(left)
        panel.scroll(dx:1000,dy:0,precise:true,ended:true)
        precondition(actions.isEmpty && clip.bounds.minX == layout.start && layer.mask === mask)
        panel.setExpanded(true,animated:true)
        precondition(layer.mask !== mask && layer.mask!.frame.minX < 0)
        panel.setExpanded(false,animated:false)
        precondition(controls.isHidden && layer.mask == nil && surface.bounds.width == 0)
        panel.setExpanded(true,animated:false)
        precondition(!controls.isHidden && surface.frame == wash.bounds)
        assertGlass()
        for i in 0..<layout.columns {
            let b = button(start + CGFloat(i)*layout.stride)
            precondition(layout.selected.contains(b.tag) && b.image?.isTemplate == true)
            precondition(max(b.image!.size.width,b.image!.size.height) == 16 && !b.isBordered)
            precondition(b.frame.width == layout.stride && b.frame.height == 28)
            precondition(b.contentTintColor == NSColor.labelColor)
        }
        panel.scroll(dx:15,dy:-2,precise:true,ended:false)
        precondition(clip.bounds.minX == layout.start - 15)
        assertGlass()
        panel.scroll(dx:5,dy:0,precise:true,ended:true)
        precondition(clip.bounds.minX == layout.start - layout.stride)
        panel.scroll(dx:0,dy:-1,precise:false,ended:false)
        precondition(clip.bounds.minX == layout.start)
        for _ in 0..<items.count where left.isEnabled { activate(left) }
        precondition(clip.bounds.minX == 0 && !left.isEnabled && right.isEnabled)
        precondition(!left.isTransparent && !right.isTransparent && left.superview === controls && right.superview === controls)
        precondition(surface.mask == nil && layer.animation(forKey:"reveal") == nil)
        checkButtons()
        assertGlass()
        activate(button(start))
        var seen = Set<Int>()
        for _ in 0...layout.total {
            for i in 0..<layout.columns { seen.insert(button(start + CGFloat(i)*layout.stride).tag) }
            if right.isEnabled { activate(right) }
            assertGlass()
        }
        precondition(seen == Set(0..<layout.total))
        precondition(clip.bounds.minX == layout.maxOffset && left.isEnabled && !right.isEnabled)
        checkButtons()
        activate(button(start + CGFloat(layout.columns-1)*layout.stride))
        precondition(actions == ["Item 0","Item 8"] && movements > 0)
        // Rightmost external shortcut stays within one stationary wash.
        let oldButton = button(start + CGFloat(layout.columns-1)*layout.stride)
        let added = StripItem(id:"new.test.id",owner:"new.test.id",name:"New",tucked:false)
        precondition(panel.update(items:[added]+items))
        precondition(!right.isEnabled && panel.cursor?.item == items.last?.id)
        precondition(clip.bounds.minX == layout.maxOffset + layout.stride)
        assertGlass()
        activate(oldButton)
        precondition(actions.count == 2) // stale actions must never open the wrong app
        let refreshed = button(start + CGFloat(layout.columns-1)*layout.stride)
        activate(refreshed)
        precondition(actions.last == "Item 8" && refreshed.image?.isTemplate == true)
        precondition(panel.update(items:items+[added]))
        precondition(right.isEnabled && panel.cursor?.item == items.last?.id)
        activate(right)
        activate(button(start + CGFloat(layout.columns-1)*layout.stride))
        precondition(actions.last == "New" && !right.isEnabled)
        checkButtons()
        let newMark = button(start + CGFloat(layout.columns-1)*layout.stride).image!
        precondition(max(newMark.size.width,newMark.size.height) == 16)
        precondition(panel.update(items:items))
        precondition(clip.bounds.minX == layout.start)
        assertGlass()
        let currentDoc = clip.documentView
        precondition(panel.update(items:items))
        precondition(currentDoc === clip.documentView)
        precondition(!panel.update(items:[]))
        precondition(!panel.update(items:[items[1]]))
        glass.editing(true)
        for value in [0.0,4.0,50.0,100.0] {
            glass.setFrost(value)
            for distance: CGFloat in [1000,-1000,3,-1,8,-150,60,5] {
                panel.scroll(dx:distance,dy:0,precise:true,ended:false)
                assertGlass()
            }
        }
        for before in [0,1,7] {
            for after in [0,1,5] {
                for room: CGFloat in [58,84,163,300] {
                    let l = StripLayout(room:room,before:before,count:7,after:after)!
                    let entries = (0..<l.total).map { n in StripItem(id:"test.\(n)",owner:"test.\(n)",name:"A\(n)",tucked:l.selected.contains(n)) }
                    let row = IconStrip(frame:CGRect(x:0,y:0,width:l.width,height:28),inline:true,layout:l,
                                        items:entries,glass:glass,select:{_ in},moved:{})
                    row.setExpanded(true,animated:true)
                    checkReveal(in:row)
                    row.setExpanded(false,animated:true)
                    precondition(row.contentView?.subviews.last?.layer?.mask?.frame.minX == l.width)
                    row.setExpanded(true,animated:false)
                    let root = row.contentView!
                    let band = root.subviews[0]
                    let boundary = band.frame
                    let viewport = root.subviews.last!.subviews.compactMap { $0 as? NSClipView }.first!
                    for dx: CGFloat in [0,4000,-4000,11,-9,-120,320,0] {
                        row.scroll(dx:dx,dy:0,precise:true,ended:true)
                        let range = viewport.frame.intersection(band.frame)
                        precondition(band.frame == boundary && range.width == viewport.frame.width)
                        precondition(viewport.bounds.minX >= 0 && viewport.bounds.minX <= l.maxOffset)
                        let i = Int(viewport.bounds.minX/l.stride)
                        for col in 0..<l.columns {
                            let x = l.arrow + (CGFloat(col)+0.5)*l.stride
                            let hit = root.hitTest(CGPoint(x:x,y:14)) as? NSButton
                            precondition(hit?.tag == i+col && hit?.image?.isTemplate == true)
                            let size = hit!.image!.size
                            precondition(max(size.width,size.height) == 16)
                            precondition(hit!.frame.width == l.stride && hit!.frame.height == 28)
                        }
                    }
                }
            }
        }
        let native = GlassSurface(size:CGSize(width:160,height:26),isMenu:true,frost:GlassFrost(50))
        let tint = native.layer!.sublayers!.first!
        native.setExpanded(true,animated:true)
        precondition(tint.animation(forKey:"unfold") != nil)
        native.setExpanded(false,animated:true)
        precondition(tint.bounds.width == 0 && tint.position.x == 160)
        native.setExpanded(true,animated:false)
        native.besideTuck = false
        native.setExpanded(false,animated:true)
        precondition(tint.animation(forKey:"unfold") == nil && tint.opacity == 0 && tint.bounds.width == 160)
        native.setExpanded(true,animated:false)
        precondition(tint.opacity == 1 && tint.animation(forKey:"reveal") == nil)
        checkPrimaryClick()
        checkPressedButton()
        checkReservations()
        checkTemplates()
        let buttons = NSView(frame:NSRect(x:0,y:0,width:320,height:60))
        let floating = glass.floatingContent(buttons,size:buttons.frame.size)
        let base = floating.subviews[0]
        precondition(base.layer?.masksToBounds == true && base.layer?.borderWidth == 0)
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency {
            let native = base.subviews.compactMap { $0 as? NSGlassEffectView }
            precondition(native.count == 1 && native[0].frame.contains(base.bounds.insetBy(dx:-20,dy:-20)))
        }
        precondition(floating.hitTest(NSPoint(x:40,y:30)) === buttons)
        print("Passed unchanging press surface, held clicks, off-target cancellation, isolated compact hit areas at both widths, all four handle widths, Line strokes, pressed and transparent status buttons, cancellation, right-anchored glass, stationary shortcuts, interrupted reveal and return, reduced motion, fixed glass, 36 layouts, both ends, dynamic shortcuts, glyph masks, navigation, click routing and Floating Bar material.")
    }

    private static func checkReveal(in row: IconStrip) {
        guard let root = row.contentView, let band = root.subviews.first,
              let wash = band.layer?.sublayers?.first,
              let controls = root.subviews.last?.layer,
              let mask = controls.mask as? CAGradientLayer,
              let slide = mask.animation(forKey:"reveal") as? CAKeyframeAnimation,
              let grow = wash.animation(forKey:"unfold") as? CAKeyframeAnimation,
              let leading = slide.values as? [NSNumber], let widths = grow.values as? [NSNumber]
        else { fatalError("Missing glass or shortcut reveal") }
        let w = root.bounds.width
        precondition(row.animationBehavior == .none && !row.isVisible)
        precondition(controls.frame == root.bounds && controls.opacity == 1)
        precondition(controls.animation(forKey:"position") == nil && controls.animation(forKey:"transform") == nil)
        precondition(controls.animation(forKey:"reveal") == nil && wash.animation(forKey:"position") == nil)
        precondition(wash.frame == band.bounds && wash.anchorPoint.x == 1 && wash.position.x == band.bounds.maxX)
        precondition(wash.masksToBounds && wash.cornerRadius == band.bounds.height / 2)
        precondition(grow.keyPath == "bounds.size.width" && slide.keyPath == "position.x")
        precondition(widths.map(\.doubleValue) == [0,0,band.bounds.width])
        precondition(leading.map(\.doubleValue) == [w,w,-0.4*w])
        precondition(mask.anchorPoint.x == 0 && mask.frame.minX < 0 && abs(mask.frame.maxX-w) < 0.01)
        precondition(mask.startPoint.x == 0 && mask.endPoint.x == 1 && mask.locations?.count == 3)
        let fadeStart = slide.keyTimes![1].doubleValue * slide.duration
        let growStart = grow.keyTimes![1].doubleValue * grow.duration
        precondition(abs(fadeStart-growStart)<0.00001 && growStart>0 && growStart<0.025)
        let sweep = (slide.duration-fadeStart) * w / mask.bounds.width
        precondition(grow.duration-growStart <= sweep && slide.duration < 0.25)
        for step in 0...32 {
            let progress = CGFloat(step)/32
            let edge = band.frame.maxX - band.bounds.width*progress
            precondition(edge >= root.bounds.minX && edge <= root.bounds.maxX)
        }
    }

    @MainActor private final class Counter: NSObject {
        var count = 0
        @objc func activate(_ sender: NSButton) { count += 1 }
    }

    /// Hold the pointer down without asking the native status cell to track.
    /// AXPress bypasses this path and cannot check the mouse-down state.
    private static func checkPrimaryClick() {
        var actions = [HandlePanel.Action]()
        let frame = CGRect(x:-30000,y:-30000,width:25,height:38)
        let panel = HandlePanel(frame:frame,activate:{actions.append($0)},recheck:{})
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        defer {panel.dismiss()}
        precondition(!panel.canBecomeKey && !panel.canBecomeMain && !panel.hasShadow)
        precondition(!panel.isOpaque && !panel.isAccessibilityElement())
        let background = panel.backgroundColor!
        precondition(background.alphaComponent <= 0.02)
        func send(_ type:NSEvent.EventType,_ flags:NSEvent.ModifierFlags = [],x:CGFloat = 12) {
            let event = NSEvent.mouseEvent(with:type,location:CGPoint(x:x,y:19),modifierFlags:flags,
                timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:panel.windowNumber,
                context:nil,eventNumber:1,clickCount:1,pressure:1)!
            NSApp.sendEvent(event)
            precondition(panel.backgroundColor == background && panel.contentView?.subviews.isEmpty == true)
        }
        for _ in 0..<2 {
            actions.removeAll()
            send(.leftMouseDown)
            send(.leftMouseDragged)
            RunLoop.current.run(until:Date(timeIntervalSinceNow:0.08))
            precondition(actions.isEmpty && panel.backgroundColor == background && !panel.isKeyWindow)
            send(.leftMouseUp)
            send(.leftMouseUp)
            send(.leftMouseDown)
            send(.leftMouseDragged,x:-4)
            send(.leftMouseUp,x:-4)
            send(.leftMouseDown,.command)
            send(.leftMouseUp,.command)
            send(.leftMouseDown,x:26)
            send(.leftMouseUp)
            precondition(actions == [.toggle(option:false)])
            send(.leftMouseDown,.option)
            send(.leftMouseUp,.option)
            send(.rightMouseDown)
            send(.rightMouseUp)
            send(.leftMouseDown,.control)
            send(.leftMouseUp,.control)
            precondition(actions == [.toggle(option:false),.toggle(option:true),.menu,.menu])
        }
        send(.leftMouseDown)
        panel.dismiss()
        send(.leftMouseUp)
        precondition(actions.count == 4 && !panel.isVisible)
    }

    private static func checkPressedButton() {
        let counter = Counter()
        let button = NSStatusBarButton(frame:NSRect(x:0,y:0,width:27,height:24))
        button.title = ""
        button.imagePosition = .imageOnly
        button.target = counter
        button.action = #selector(Counter.activate(_:))
        (button.cell as? NSButtonCell)?.highlightsBy = []
        for style in IconStyle.allCases {
            for width: CGFloat in [26,119,162,320] {
                style.display(on:button,collapsed:true,leadingSpace:0,reserving:false)
                precondition(!button.isTransparent && button.isEnabled)
                let compact = button.image!.size.width
                button.highlight(true)
                style.display(on:button,collapsed:false,leadingSpace:0,reserving:true)
                precondition(button.image!.size.width == compact, style.rawValue)
                precondition(button.isTransparent && !button.isHighlighted)
                // A second click before the layout request can cancel.
                style.display(on:button,collapsed:true,leadingSpace:0,reserving:false)
                precondition(!button.isTransparent && button.image!.isTemplate)
                style.display(on:button,collapsed:false,leadingSpace:0,reserving:true)
                button.frame.size.width = compact + width + 18
                style.display(on:button,collapsed:false,leadingSpace:width,reserving:true)
                precondition(button.image!.size.width == compact+width)
                precondition(button.isTransparent && !button.isHighlighted && button.isEnabled)
                let before = counter.count
                precondition(button.sendAction(button.action,to:button.target))
                precondition(counter.count == before+1)
                style.display(on:button,collapsed:false,leadingSpace:width,reserving:false)
                precondition(!button.isTransparent && button.image!.size.width == compact+width)
                precondition(button.image!.isTemplate && !button.isHighlighted)
                style.display(on:button,collapsed:true,leadingSpace:0,reserving:false)
                precondition(!button.isTransparent && button.image!.size.width == compact)
            }
        }
        precondition(counter.count==16)
        let sameWidth: [IconStyle] = [.dot, .line, .chevron]
        for style in sameWidth {
            style.display(on:button,collapsed:false,leadingSpace:172,reserving:false)
            precondition(button.image!.size.width == IconStyle.dot.handleWidth+172)
        }
    }

    private static func checkReservations() {
        func hasInk(_ image: NSImage) -> Bool {
            guard let cg = image.cgImage(forProposedRect:nil,context:nil,hints:nil) else {
                fatalError("Invalid status image")
            }
            let pixels = NSBitmapImageRep(cgImage:cg)
            for x in 0..<pixels.pixelsWide {
                for y in 0..<pixels.pixelsHigh {
                    if let colour = pixels.colorAt(x:x,y:y), colour.alphaComponent > 0 {return true}
                }
            }
            return false
        }
        // Sample only our generated template. One or two strokes must stay
        // centred in the handle at the trailing edge of the reserved slot.
        func strokes(_ image: NSImage) -> [CGFloat] {
            let pixels = NSBitmapImageRep(cgImage:image.cgImage(forProposedRect:nil,context:nil,hints:nil)!)
            let scale = CGFloat(pixels.pixelsWide)/image.size.width
            return (0..<pixels.pixelsWide).compactMap { x in
                guard let c = pixels.colorAt(x:x,y:pixels.pixelsHigh/2), c.alphaComponent >= 0.5 else {return nil}
                return (CGFloat(x)+0.5)/scale
            }
        }
        let header = CGRect(x:0,y:0,width:1710,height:38)
        let space = BarSpace(screen:CGRect(x:0,y:0,width:1710,height:1112),menuHeight:38,
                             notch:nil,live:[],running:false)
        func host(_ image: NSImage) -> CGRect {
            let w = image.size.width + 16
            return CGRect(x:1373-w,y:0,width:w,height:38)
        }
        for style in IconStyle.allCases {
            let closed = style.image(collapsed:true)
            let open = style.image(collapsed:false)
            precondition(closed.size == open.size, style.rawValue)
            precondition(hasInk(closed) && hasInk(open))
            let center = closed.size.width/2
            if style == .line {
                let ink = strokes(closed)
                precondition(!ink.isEmpty && ink.allSatisfy { abs($0-center) < 0.8 })
            }
            for width: CGFloat in [26,58,119,162,172,320] {
                let placeholder = style.image(collapsed:false,leadingSpace:width,reserving:true)
                let ready = style.image(collapsed:false,leadingSpace:width)
                precondition(placeholder.size == ready.size && ready.size.width == closed.size.width + width)
                precondition(placeholder.isTemplate && ready.isTemplate)
                precondition(placeholder.accessibilityDescription == ready.accessibilityDescription)
                precondition(!hasInk(placeholder) && hasInk(ready))
                if style == .line {
                    let offsets = strokes(ready).map { $0-width-center }
                    precondition(offsets.contains { $0 < 0 } && offsets.contains { $0 > 0 })
                    precondition(offsets.allSatisfy { abs(abs($0)-2) < 0.8 })
                }
                // Use the original collapsed AX width even if the host has
                // not processed a change of the button image yet.
                let before = host(closed), reserved = host(placeholder)
                let left = CGRect(x:reserved.minX-30,y:0,width:22,height:38)
                let right = CGRect(x:before.maxX,y:0,width:44,height:38)
                let band = MenuBand(frame:header,slots:[.init(frame:left),.init(frame:reserved,id:Plan.own),
                                                       .init(frame:right)])
                let compact = MenuBand(frame:header,slots:[.init(frame:before,id:Plan.own),.init(frame:right)])
                precondition(compact.handleFrame(reserved:0,space:space) == before)
                precondition(band.handleFrame(reserved:width,space:space) == before)
                let shifted = MenuBand(frame:header,slots:[.init(frame:before.offsetBy(dx:4,dy:0),id:Plan.own)])
                precondition(space.confirmedHandle(in:[],reserved:0) == nil)
                precondition(space.confirmedHandle(in:[compact,compact],reserved:0) == before)
                precondition(space.confirmedHandle(in:[band,band],reserved:width) == before)
                precondition(space.confirmedHandle(in:[compact,shifted],reserved:0) == nil)
                precondition(space.confirmedHandle(in:[compact,band],reserved:width) == nil)
                precondition(space.confirmedHandle(in:[compact,band],reserved:width,keeping:before,prior:0) == before)
                precondition(space.confirmedHandle(in:[shifted,band],reserved:width,keeping:before,prior:0) == nil)
                // During release one of the two host windows can still
                // report the wide slot. Never expand the click target.
                precondition(space.confirmedHandle(in:[compact,band],reserved:0,keeping:before,prior:width) == before)
                precondition(space.confirmedHandle(in:[compact,band],reserved:0,keeping:before) == nil)
                precondition(space.confirmedHandle(in:[compact,band],reserved:0,keeping:before,prior:width+4) == nil)
                precondition(space.confirmedHandle(in:[shifted,band],reserved:0,keeping:before,prior:width) == nil)
                precondition(space.confirmedHandle(in:[band],reserved:0,prior:width) == nil)
                precondition(band.handleFrame(reserved:width+before.width,space:space) == nil)
                precondition(band.handleFrame(reserved:.nan,space:space) == nil)
                precondition(band.handleFrame(reserved:-1,space:space) == nil)
                for other in [MenuBand.Slot(frame:right.offsetBy(dx:-1,dy:0)), MenuBand.Slot(frame:left,id:Plan.own)] {
                    let unsafe = MenuBand(frame:header,slots:band.slots+[other])
                    precondition(unsafe.handleFrame(reserved:width,space:space) == nil)
                    precondition(space.confirmedHandle(in:[band,unsafe],reserved:width,keeping:before,prior:0) == nil)
                }
                let notch = BarSpace(screen:space.screen,menuHeight:38,notch:before,live:[],running:true)
                precondition(band.handleFrame(reserved:width,space:notch) == nil)
                let moving = MenuBand(frame:header,slots:[.init(frame:before.offsetBy(dx:0.25,dy:0),id:Plan.own)])
                precondition(moving.handleFrame(reserved:0,space:space) == CGRect(x:before.minX+1,y:0,
                    width:before.width-1,height:38))
                let outside = MenuBand(frame:header,slots:[.init(frame:before.offsetBy(dx:0,dy:1),id:Plan.own)])
                precondition(outside.handleFrame(reserved:0,space:space) == nil)
                let frame = band.inlineFrame(before:before,width:width,space:space)
                precondition(frame?.minX == reserved.minX && frame?.maxX == before.minX)
            }
        }
    }

    private static func checkTemplates() {
        let original = NSImage(size:NSSize(width:64,height:64),flipped:false) { rect in
            NSColor.white.setFill()
            NSBezierPath(roundedRect:rect.insetBy(dx:5,dy:5),xRadius:12,yRadius:12).fill()
            NSColor.blue.setFill()
            NSBezierPath(ovalIn:rect.insetBy(dx:14,dy:18)).fill()
            NSColor.white.setFill()
            NSBezierPath(ovalIn:rect.insetBy(dx:25,dy:25)).fill()
            return true
        }
        guard let mark = MenuGlyph.mask(original,template:false) else {fatalError("missing monochrome mark")}
        precondition(!original.isTemplate && mark.isTemplate)
        precondition((34...38).contains(mark.size.width) && (26...30).contains(mark.size.height))
        let blank = NSImage(size:NSSize(width:64,height:64),flipped:false) { rect in
            NSColor.blue.setFill(); rect.fill(); return true
        }
        precondition(MenuGlyph.mask(blank,template:false) == nil)
        let padded = NSImage(size:NSSize(width:64,height:64),flipped:false) { rect in
            NSColor.black.setFill(); rect.insetBy(dx:13,dy:20).fill(); return true
        }
        let cropped = MenuGlyph.mask(padded,template:true)
        precondition(cropped?.size == NSSize(width:38,height:24) && cropped?.isTemplate == true)
        // A completely new app can supply its own status template.
        padded.isTemplate = true
        var requests = [String]()
        let supplied = MenuGlyph.template(id:"org.test.first-seen") { resource in
            requests.append(resource)
            return resource == "StatusItemTemplate" ? padded : original
        }
        precondition(requests.last == "StatusItemTemplate" && supplied?.size == cropped?.size)
        precondition(MenuGlyph.template(id:"org.test.unmarked",lookup:{ _ in original }) == nil)
        let huge = NSImage(size: NSSize(width:1024,height:1024))
        huge.isTemplate = true
        precondition(MenuGlyph.template(id:"org.test.huge",lookup:{ _ in huge }) == nil)
        let empty = NSImage(size:NSSize(width:18,height:18),flipped:false) { _ in true }
        empty.isTemplate = true
        precondition(MenuGlyph.template(id:"org.test.blank",lookup:{ _ in empty }) == nil)
        requests.removeAll()
        let native = MenuGlyph.template(id:"com.openai.sky.app") { name in
            requests.append(name)
            return padded
        }
        precondition(requests == ["DotOutline"] && native?.size == cropped?.size)
        requests.removeAll()
        let neutral = MenuGlyph.template(id:"org.test.status") { name in
            requests.append(name)
            return ["Tray_Icon_Protected","IconRecording","Tray_Icon_Warning"].contains(name) ? padded : nil
        }
        precondition(neutral == nil && requests.count < 24)
        for label in ["A", "見", "แอป", "💫", ""] {
            let image = MenuGlyph.image(id:"org.test.missing",owner:"org.test.missing",name:label,side:28)
            precondition(image.isTemplate && max(image.size.width,image.size.height) == 28)
        }
    }
}
