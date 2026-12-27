import Cocoa
import ServiceManagement

import SwiftUI

@MainActor
final class TuckController: NSObject, ObservableObject {
    /// Where the "Support Tuck on Ko-fi" menu item goes.
    static let supportURL = URL(string: "https://ko-fi.com/champktp")!

    private var statusItem: NSStatusItem!
    private var autoHideTimer: Timer?
    private var pendingFold: UUID?
    private var chooser: ChooserWindowController?

    @Published private(set) var isCollapsed = true

    override init() {
        super.init()
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.autosaveName = "tuck.chevron"
        statusItem.behavior = []
        if let button = statusItem.button {
            button.title = ""
            button.imagePosition = .imageOnly
            // Retain standard keyboard, accessibility and secondary actions.
            (button.cell as? NSButtonCell)?.highlightsBy = []
            button.target = self
            button.action = #selector(clicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.toolTip = "Tuck • Option-click to show or hide all. Right-click for options."
        }
        updateImage()
        installSignalToggle()
    }

    /// `kill -USR1 $(pgrep -x Tuck)` toggles Tuck and `kill -USR2 …` opens the
    /// chooser, handy for scripting and Shortcuts.
    private var signalSources: [DispatchSourceSignal] = []
    private func installSignalToggle() {
        for sig in [SIGTERM, SIGUSR1, SIGUSR2] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            source.setEventHandler { [weak self] in
                MainActor.assumeIsolated {
                    switch sig {
                    case SIGTERM: NSApp.terminate(nil)
                    case SIGUSR1: self?.toggleCollapsed()
                    case SIGUSR2: self?.showChooser()
                    default: break
                    }
                }
            }
            source.resume()
            signalSources.append(source)
        }
    }

    private final class BarPanel: NSPanel {
        override var canBecomeKey: Bool { true }
    }
    private lazy var panel = BarPanel(contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: true)
    private var dismiss: Any?
    private var localDismiss: Any?
    private var pressTask: Task<Void,Never>?
    private let access = MenuAccess()
    private var accessRetry = AccessRetry()
    private var menuRetry = AccessRetry.menu
    private let switches = MenuSwitches.live()
    private let focus = FocusIcon.live()
    @Published private(set) var tuckFocus = Preferences.tuckFocus
    @Published private(set) var focusWarning: String?
    var canToggle: Bool { !activeNames.isEmpty || tuckFocus || focus.ownsSwitch }
    private var refreshTask: Task<Void, Never>?
    private var verifyTask: Task<Void, Never>?
    private var asleep = false
    private var known = [String: String]()
    private var entries = [String: Plan.Entry]()
    private var ownerByItem = [String: String]()
    private var pins = Preferences.pinned
    private var revealed: String?
    private var selectedIDs: Set<String> { Set(names.compactMap { entries[$0]?.owner }) }
    @Published var query = ""
    @Published private(set) var names = Preferences.tuckedApps
    @Published private(set) var connection: Connection = .working {
        didSet {
            guard connection != oldValue else {return}
            if connection != .ready {dropHandles()}
            if oldValue == .failed { stopWaitingForActivation() }
            if connection == .failed {
                // Only while the menu is missing. No application identity
                // or other notification payload is requested or retained.
                NSWorkspace.shared.notificationCenter.addObserver(self,selector:#selector(firstActivation),
                    name:NSWorkspace.didActivateApplicationNotification,object:nil)
            }
        }
    }
    @Published private(set) var barVisible = false
    @Published var floating = Preferences.floating {
        didSet {
            Preferences.floating = floating
            if !floating { closePanel() }
        }
    }
    @Published private(set) var rows = [String]()
    @Published private(set) var notice: String?
    var connected: Bool { connection == .ready }
    var activeNames: [String] { names.filter { entries[$0] != nil } }
    var message: String { notice ?? connection.title }

    // The optional order file is separate from the original visibility grant.
    // Declining it must not block Show / Hide or Floating Bar.
    @Published private(set) var layoutEnabled = false
    @Published private(set) var layoutHint: String?
    private let layoutAccess = MenuAccess(.layout)
    private let arrangement = MenuArrangement.live()
    let glass = GlassBand()
    private var groupItems = Set<String>()

    private var strip: IconStrip?
    private var stripTask: Task<Void,Never>?
    // During our own resize the local status window can move before the
    // menu host catches up. Retain only the already verified compact hit
    // area until the next geometry check. Normal moves still remove it.
    private var resizingFrom: CGFloat?
    private var leadingSpace: CGFloat = 0 {
        didSet {
            guard oldValue != leadingSpace, !handles.isEmpty else {return}
            resizingFrom = oldValue
            requestHandles(delay:90)
        }
    }
    private weak var buttonWindow: NSWindow?
    private var previousButtonEdge: CGPoint?
    private var previousStripFrame: CGRect?
    private var stripCheckTask: Task<Void,Never>?
    private var itemWidths: [String:CGFloat] = [:]
    private var stripOpen: Bool { strip != nil || stripTask != nil }

    private func recordWidths(_ reading: MenuReading) {
        var fresh = [String:CGFloat]()
        for band in reading.bands {
            var widths = [String:CGFloat]()
            for slot in band.slots {
                guard let id = slot.id, Plan.eligible(id), (4...320).contains(slot.frame.width) else {continue}
                widths[id,default:0] += slot.frame.width
            }
            for (id,width) in widths { fresh[id] = max(width,fresh[id] ?? 0) }
        }
        itemWidths = itemWidths.filter { known[$0.key] != nil }
        itemWidths.merge(fresh) { _, value in value }
    }

    private var handles = [HandlePanel]()
    private var handlesSuspended = false
    private var canCoverHandle: Bool {
        !asleep && !handlesSuspended && connected && NSMenu.menuBarVisible() &&
            NSApp.currentSystemPresentationOptions.intersection([.hideMenuBar,.autoHideMenuBar]).isEmpty
    }

    @objc private func suspendHandles() {
        handlesSuspended = true
        dropHandles()
    }

    @objc private func resumeHandles() {
        handlesSuspended = false
        if handles.isEmpty { requestHandles(delay:180) }
        retryMenuIfNeeded()
    }

    private var handleTask: Task<Void,Never>?
    private weak var handleWindow: NSWindow?
    private var handleEdge: CGPoint?

    private func dropHandles() {
        resizingFrom = nil
        handleTask?.cancel()
        handleTask = nil
        for panel in handles { panel.dismiss() }
        handles.removeAll()
    }

    private func watchHandle() {
        guard let window = statusItem.button?.window, window !== handleWindow else {return}
        if let last = handleWindow {
            for name in [NSWindow.didMoveNotification,NSWindow.didResizeNotification] {
                NotificationCenter.default.removeObserver(self,name:name,object:last)
            }
        }
        handleWindow = window
        handleEdge = CGPoint(x:window.frame.maxX,y:window.frame.maxY)
        for name in [NSWindow.didMoveNotification,NSWindow.didResizeNotification] {
            NotificationCenter.default.addObserver(self,selector:#selector(handleMoved),name:name,object:window)
        }
    }

    @objc private func handleMoved() {
        guard let window = handleWindow else {return}
        let edge = CGPoint(x:window.frame.maxX,y:window.frame.maxY)
        guard edge != handleEdge else {return}
        let resizing = resizingFrom != nil && handleEdge?.y == edge.y
        handleEdge = edge
        placementChanged()
        if !resizing {dropHandles()}
        requestHandles(delay:90)
    }

    private func handleFrames(_ reading: MenuReading) -> [CGRect] {
        BarDisplays.spaces().compactMap { space in
            let previous = handles.first { BarDisplays.coordinates(space.screen).contains($0.frame) }
            let kept = previous.map {BarDisplays.coordinates($0.frame)}
            guard let frame = space.confirmedHandle(in:reading.bands,reserved:leadingSpace,
                                                    keeping:kept,prior:resizingFrom)
            else {return nil}
            return BarDisplays.coordinates(frame)
        }
    }

    /// Use the geometry already collected for layout and verification.
    /// Re-read on a changed menu position or entry, never on a timer.
    private func syncHandles(_ reading: MenuReading) {
        guard canCoverHandle, statusItem.button != nil else {dropHandles();return}
        watchHandle()
        let frames = handleFrames(reading)
        if handles.map(\.frame) == frames && handles.allSatisfy(\.isVisible) {return}
        dropHandles()
        for frame in frames {
            let panel = HandlePanel(frame:frame,activate:{ [weak self] action in
                self?.handlePress(action,frame:frame)
            },recheck:{ [weak self] in self?.requestHandles(delay:0) })
            panel.contentView?.toolTip = statusItem.button?.toolTip
            handles.append(panel)
            panel.orderFrontRegardless()
            log("Pointer surface \(frame) window=\(panel.windowNumber)")
        }
    }

    private func requestHandles(delay: Int) {
        handleTask?.cancel()
        guard canCoverHandle else {dropHandles();return}
        handleTask = Task { [weak self] in
            if delay>0 {try? await Task.sleep(for:.milliseconds(delay))}
            guard !Task.isCancelled else {return}
            let reading = await Self.readMenu(geometry:true)
            guard let self, !Task.isCancelled else {return}
            self.handleTask = nil
            if let reading {self.syncHandles(reading)} else {self.dropHandles()}
            self.resizingFrom = nil
        }
    }

    private func handlePress(_ action: HandlePanel.Action, frame: CGRect) {
        guard canCoverHandle, handles.contains(where:{$0.frame==frame && $0.isVisible}),
              MenuPermission.check() else {dropHandles();return}
        // Revalidate at release. A stale menu slot must never activate Tuck.
        Task { [weak self] in
            let reading = await Self.readMenu(geometry:true)
            guard let self, self.canCoverHandle,
                  self.handles.contains(where:{$0.frame==frame && $0.isVisible}) else {return}
            guard let reading, self.handleFrames(reading).contains(frame)
            else {self.dropHandles();self.requestHandles(delay:80);return}
            self.log("Local handle release, highlighted=\(self.statusItem.button?.isHighlighted == true)")
            switch action {
            case .toggle(let option): self.primaryClick(option:option)
            case .menu: self.showMenu(at:CGPoint(x:frame.minX,y:frame.minY))
            }
        }
    }

    private func trackPlacement(_ rect: CGRect) {
        previousStripFrame = rect
        guard let window = statusItem.button?.window else {return}
        buttonWindow = window
        previousButtonEdge = CGPoint(x:window.frame.maxX,y:window.frame.maxY)
        watchHandle()
    }

    @objc private func placementChanged() {
        guard let window = buttonWindow, let last = previousButtonEdge, strip != nil else { return }
        let edge = CGPoint(x:window.frame.maxX,y:window.frame.maxY)
        guard abs(edge.x - last.x) > 1 || abs(edge.y - last.y) > 1 else {return}
        previousButtonEdge = edge
        if pendingFold != nil { collapse(); return }
        // Never leave a stale hit target over a neighbour while rechecking.
        if leadingSpace > 0 { strip?.orderOut(nil) }
        checkPlacement(immediate:true)
    }

    private func checkPlacement(immediate: Bool = false, using snapshot: MenuReading? = nil) {
        guard strip != nil, let rect = previousStripFrame else {return}
        if !immediate && stripCheckTask != nil {return}
        stripCheckTask?.cancel()
        stripCheckTask = Task { [weak self] in
            if immediate { try? await Task.sleep(for:.milliseconds(65)) }
            guard !Task.isCancelled else {return}
            let reading: MenuReading?
            if let snapshot { reading = snapshot }
            else { reading = await Self.readMenu(geometry:true) }
            guard let self, !Task.isCancelled, let current = self.strip, self.previousStripFrame == rect else {return}
            self.stripCheckTask = nil
            let spaces = BarDisplays.spaces()
            guard let area = spaces.first(where: { $0.screen.contains(rect) }),
                  area.exclusion?.intersects(rect) != true,
                  let reading, let band = reading.bands.first(where:{ $0.anchor.map(area.containsBar) == true }),
                  let anchor = band.anchor else { self.retryAsStrip(); return }
            if self.leadingSpace > 0 {
                let dot = CGRect(x:rect.maxX,y:anchor.minY,width:anchor.maxX-rect.maxX,height:anchor.height)
                guard dot.width >= 4,
                      band.inlineFrame(before:dot,width:self.leadingSpace,space:area) == rect else {
                    self.retryAsStrip()
                    return
                }
            } else {
                guard let next = area.under(anchor,width:rect.width,height:rect.height) else {
                    self.retryAsStrip()
                    return
                }
                if next != rect {
                    self.previousStripFrame = next
                    current.setFrame(BarDisplays.coordinates(next),display:true,animate:false)
                }
            }
            self.syncHandles(reading)
            let targets = self.switches.owned.intersection(self.selectedIDs)
            let inside = self.stripSelection(targets)
            let row = self.stripContents(inside,selected:targets,band:band,reading:reading)
            if !current.update(items:row.items) { self.retryAsStrip(); return }
            if !current.isVisible { current.orderFrontRegardless() }
        }
    }

    private func endStrip() {
        stripCheckTask?.cancel()
        stripCheckTask = nil
        previousButtonEdge = nil
        previousStripFrame = nil
        buttonWindow = nil
        stripTask?.cancel()
        stripTask = nil
        strip?.orderOut(nil)
        strip?.contentView = nil
        strip = nil
        if leadingSpace != 0 || statusItem.button?.isTransparent == true {
            leadingSpace = 0
            updateImage()
            if handles.isEmpty {requestHandles(delay:150)}
        }
    }

    private func stripSelection(_ selected: Set<String>) -> [StripItem] {
        var seen = Set<String>()
        return activeNames.compactMap { name in
            guard let entry = entries[name], selected.contains(entry.owner), seen.insert(entry.owner).inserted
            else { return nil }
            return StripItem(id:entry.item,owner:entry.owner,name:name,tucked:true)
        }
    }

    private func stripContents(_ inside: [StripItem], selected: Set<String>, band: MenuBand,
                               reading: MenuReading) -> (items:[StripItem],before:Int,after:Int) {
        let hidden = Set(ownerByItem.compactMap { selected.contains($0.value) ? $0.key : nil }).union(selected)
        let sides = band.itemsAroundTuck(excluding:hidden)
        func outside(_ ids: [String]) -> [StripItem] {
            ids.compactMap { id in
                guard let name = reading.items[id], Plan.eligible(id) else {return nil}
                return StripItem(id:id,owner:ownerByItem[id] ?? id,name:name,tucked:false)
            }
        }
        let left = outside(sides.left), right = outside(sides.right)
        return (left + inside + right,left.count,right.count)
    }

    private func makeStrip(_ frame: CGRect, inline: Bool, model: StripLayout, items: [StripItem],
                           cursor: IconStrip.Cursor?) -> IconStrip {
        let window = IconStrip(frame:BarDisplays.coordinates(frame),inline:inline,layout:model,
                               items:items,glass:glass,cursor:cursor,select:{ [weak self] item in
            guard let self, self.strip != nil else { return }
            self.openMenu(item)
        }, moved:{ [weak self] in
            guard let self, self.strip != nil else { return }
            self.autoHideTimer?.fireDate = Date(timeIntervalSinceNow:Preferences.autoHideSeconds)
            self.checkPlacement()
            self.log("Scrolled icon strip")
        })
        if inline { window.appearance = statusItem.button?.effectiveAppearance }
        return window
    }

    private func presentStrip(_ window: IconStrip, frame: CGRect, inline: Bool, model: StripLayout) {
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if inline {
            // The system button only ever holds the handle, never the row.
            log("Before reveal: transparent=\(statusItem.button?.isTransparent == true)")
            updateImage()
            window.appearance = statusItem.button?.effectiveAppearance
        }
        window.setExpanded(true,animated:!reduceMotion)
        strip = window
        window.orderFrontRegardless()
        trackPlacement(frame)
        stripTask = nil
        notice = model.arrow > 0 ? "Scroll to see all icons" : "Showing icons"
        log("Fixed panel, unfold=\(inline && !reduceMotion), anchor=\(buttonWindow != nil)")
        log("Strip inline=\(inline) frame=\(frame) columns=\(model.columns) tucked=\(model.selected.count) outside=\(model.total-model.selected.count)")
        scheduleAutoHideIfNeeded()
    }

    /// Read the actual collapsed row on each click. While planning, a second
    /// click can cancel immediately without a write or a visibility change.
    private func planReveal(_ selected: Set<String>, forceStrip: Bool = false, delay: Int = 0,
                            cursor: IconStrip.Cursor? = nil) {
        let inside = stripSelection(selected)
        guard !inside.isEmpty else { apply(show:true,planned:true); return }
        isCollapsed = false
        // Measure the untouched button. Only the reserved row may change its width.
        stripTask = Task { [weak self] in
            if delay > 0 { try? await Task.sleep(for:.milliseconds(delay)) }
            guard !Task.isCancelled else {return}
            let reading = await Self.readMenu(geometry:true)
            guard let self, !Task.isCancelled, !self.asleep else {return}
            let spaces = BarDisplays.spaces()
            let rows = (reading?.bands ?? []).compactMap { band -> (MenuBand,BarSpace)? in
                guard let anchor = band.anchor, let space = spaces.first(where: { $0.containsBar(anchor) }) else {return nil}
                return (band,space)
            }
            let pointer = NSEvent.mouseLocation
            guard let reading, let (band,screen) = rows.first(where:{
                BarDisplays.coordinates($0.1.screen).contains(pointer)
            }) ?? rows.first, let anchor = band.anchor else {
                self.stripTask = nil
                if forceStrip { self.collapse(); self.showPanel() }
                else { self.apply(show:true,planned:true) }
                return
            }
            let measured = self.ownerByItem.compactMap { item, owner -> CGFloat? in
                selected.contains(owner) ? (self.itemWidths[item] ?? 44) : nil
            }.reduce(0,+)
            let needed = max(measured,CGFloat(inside.count)*25)
            let room = max(0, (rows.map { $0.1.available(in:$0.0) }.min() ?? 0) - (self.focus.ownsSwitch ? 52 : 0))
            self.log("Room=\(room) needed=\(needed) anchor=\(anchor) reserved=\(String(describing:screen.exclusion))")
            if !forceStrip && needed <= room {
                self.stripTask = nil
                self.apply(show:true,planned:true)
                return
            }
            // In a narrow row leave all the native switches as they are.
            // Only the clicked app is restored when the user chooses an icon.
            self.applyFocus(hidden:false)
            let originalSelection = self.selectedIDs
            let row = self.stripContents(inside,selected:selected,band:band,reading:reading)
            let items = row.items
            if let model = StripLayout(room:room,before:row.before,count:inside.count,after:row.after) {
                // Clear the previous frame at its compact width first.
                // Let the press finish at the compact size before requesting
                // new bounds. Cancellation here also restores the old handle.
                self.updateImage(reserving:true)
                self.statusItem.button?.displayIfNeeded()
                try? await Task.sleep(for:.milliseconds(100))
                guard !Task.isCancelled, !self.asleep else {return}
                self.leadingSpace = model.width
                // Reserve an empty slot. Its AX coordinates can lead the
                // visible menu animation. Prepare the panel offscreen, then
                // validate the same slot and its neighbours again before use.
                let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                self.updateImage(reserving:true)
                self.log("Empty reservation width=\(model.width)")
                var confirmation = StripConfirmation()
                var prepared: IconStrip?
                for pause in (reduced ? [22,20,60,90] : [55,115,90,110]) {
                    try? await Task.sleep(for:.milliseconds(pause))
                    guard !Task.isCancelled else {return}
                    let live = await Self.readMenu(geometry:true)
                    guard !Task.isCancelled, !self.asleep else {return}
                    let fresh = BarDisplays.spaces()
                    var placements = [StripPlacement]()
                    var target: (CGRect,MenuBand)?
                    for (old,display) in rows {
                        guard let origin = old.anchor,
                              let current = fresh.first(where:{ $0.screen == display.screen }),
                              let new = live?.bands.first(where:{ $0.anchor.map(current.containsBar) == true }),
                              let placement = StripPlacement(band:new,before:origin,width:model.width,space:current)
                        else {break}
                        placements.append(placement)
                        if display.screen == screen.screen {target = (placement.frame,new)}
                    }
                    let stable = confirmation.accepts(placements.count == rows.count ? placements : nil)
                    guard let (rect,current) = target, placements.count == rows.count, let live else {continue}
                    if stable, let window = prepared, window.frame == BarDisplays.coordinates(rect) {
                        guard self.selectedIDs == originalSelection, selected.isSubset(of:self.switches.owned) else {
                            self.retryAsStrip()
                            return
                        }
                        let currentRow = self.stripContents(self.stripSelection(selected),selected:selected,
                                                            band:current,reading:live)
                        guard window.update(items:currentRow.items) else {self.retryAsStrip();return}
                        self.syncHandles(live)
                        self.presentStrip(window,frame:rect,inline:true,model:model)
                        return
                    }
                    if prepared?.frame != BarDisplays.coordinates(rect) {
                        prepared = self.makeStrip(rect,inline:true,model:model,items:items,cursor:cursor)
                    }
                }
                guard !Task.isCancelled else {return}
                self.leadingSpace = 0
                if self.handles.isEmpty {self.requestHandles(delay:150)}
            }
            self.updateImage()
            // There isn't even enough space for a clickable column or the
            // OS declined the width. Stay anchored and below the status row.
            let updated = BarDisplays.spaces().first { $0.screen == screen.screen } ?? screen
            if let bounds = updated.limits(near:anchor),
               let model = StripLayout(room:min(320,bounds.upperBound-bounds.lowerBound),
                                       before:row.before,count:inside.count,after:row.after),
               let rect = updated.under(anchor,width:model.width,height:34) {
                let window = self.makeStrip(rect,inline:false,model:model,items:items,cursor:cursor)
                self.presentStrip(window,frame:rect,inline:false,model:model)
            } else {
                self.stripTask = nil
                self.collapse()
                self.showPanel()
            }
        }
    }

    private func retryAsStrip() {
        guard !asleep else {return}
        guard connected, access.granted, MenuPermission.check() else {
            apply(show:false,automatic:true)
            return
        }
        let cursor = strip?.cursor
        cancelReveal()
        do { if switches.owned != selectedIDs { try switches.apply(selectedIDs) } }
        catch { fail(error); return }
        let targets = switches.owned.intersection(selectedIDs)
        guard !targets.isEmpty else { collapse(); return }
        planReveal(targets,forceStrip:true,delay:250,cursor:cursor)
    }

    private func activateLayout() {
        layoutAccess.resume()
        guard layoutAccess.granted else {
            layoutHint = "Choose the icon order file to reconnect."
            layoutEnabled = false
            return
        }
        do {
            if arrangement.needsRecovery { try arrangement.rollback() }
            let table = try arrangement.inspect()
            layoutAccess.confirmRead()
            layoutEnabled = true
            layoutHint = layoutAccess.persistent ? nil : "Icon order access lasts for this session."
            log("Order access active, persistent=\(layoutAccess.persistent) entries=\(table.count)")
        } catch {
            layoutHint = "Icon order is unavailable. Normal hiding still works."
            layoutEnabled = false
            log("Order access unavailable: \(error)")
            layoutAccess.close()
        }
    }

    func setLayoutEnabled(_ enabled: Bool) {
        if enabled {
            if layoutAccess.remembered && !layoutEnabled {
                activateLayout()
                if layoutEnabled { return }
            }
            layoutAccess.choose { [weak self] granted in
                guard let self else { return }
                guard granted else {
                    self.log("Order file selection cancelled or unavailable.")
                    return
                }
                self.activateLayout()
            }
        } else {
            rollbackLayout()
            guard !arrangement.needsRecovery else { return }
            layoutAccess.forget()
            layoutEnabled = false
            layoutHint = nil
        }
    }

    private func rollbackLayout() {
        guard arrangement.needsRecovery, layoutAccess.granted else { return }
        do { try arrangement.rollback(); log("Restored unconfirmed icon order.") }
        catch { layoutHint = "Recheck the icon order file to restore the previous layout." }
    }

    private func prepareGroup(_ owners: Set<String>) {
        guard !owners.isEmpty else { return }
        // A locked login may have preceded the scoped bookmarks service.
        // Reconnect on demand without opening a picker or polling at idle.
        if !layoutEnabled && layoutAccess.remembered { activateLayout() }
        guard layoutEnabled, layoutAccess.granted else { return }
        let targets = owners.sorted().map { owner -> Set<String> in
            var identities: Set<String> = [owner]
            for (item, group) in ownerByItem where group == owner {
                identities.insert(item)
                if let label = known[item], !label.isEmpty, !label.contains("."),
                   known.filter({ $0.value == label }).count == 1 { identities.insert(label) }
            }
            return identities
        }
        do {
            try arrangement.arrange(targets)
            log("Applied order changes=\(arrangement.needsRecovery)")
        } catch {
            rollbackLayout()
            if case MenuOrder.Failure.unavailable = error {
                layoutAccess.close()
                layoutEnabled = false
            }
            if !arrangement.needsRecovery {
                layoutHint = "Couldn’t group all items. Their previous positions were kept."
            }
            log("Kept system order: \(error)")
        }
    }

    private func displayGroup(_ reading: MenuReading, items: Set<String>) -> Bool {
        let groups = reading.bands.compactMap { $0.group(revealed: items) }
        let areas = BarDisplays.spaces()
        let seats = groups.filter { group in
            guard !group.overlaps, let area = areas.first(where:{ $0.containsBar(group.frame) }) else {return false}
            return area.exclusion?.intersects(group.frame.integral) != true
        }
        guard !seats.isEmpty else {
            glass.close()
            log("No single unobstructed group. Bands=\(reading.bands.count), groups=\(groups.count)")
            return false
        }
        let beside = seats.allSatisfy(\.besideTuck)
        let count = glass.show(seats)
        if count > 0 && beside && arrangement.needsRecovery {
            do { try arrangement.finish() }
            catch { glass.close(); rollbackLayout(); return false }
        }
        if beside && layoutEnabled && layoutAccess.persistent && layoutHint != nil { layoutHint = nil }
        log("Glass panels=\(count) items=\(items.count) beside=\(beside) frames=\(seats.map(\.frame))")
        return count > 0 && (beside || !layoutEnabled)
    }

    @objc private func updateGlassForDisplay() {
        dropHandles()
        requestHandles(delay:180)
        if pendingFold != nil { collapse(); return }
        if stripOpen && !asleep { retryAsStrip(); return }
        glass.close()
        guard !asleep, !isCollapsed, connected, !groupItems.isEmpty else { return }
        verifyTask?.cancel()
        verify(hidden: [], group: groupItems)
    }

    func start() {
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            center.addObserver(self, selector: #selector(changed(_:)), name: name, object: nil)
        }
        center.addObserver(self, selector: #selector(sleepNow), name: NSWorkspace.willSleepNotification, object: nil)
        center.addObserver(self, selector: #selector(wakeNow), name: NSWorkspace.didWakeNotification, object: nil)
        for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            center.addObserver(self, selector: #selector(suspendHandles), name: name, object: nil)
        }
        for name in [NSWorkspace.screensDidWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            center.addObserver(self, selector: #selector(resumeHandles), name: name, object: nil)
        }
        // A launch on the lock screen may see an empty AX tree even when the
        // system never sleeps. Revalidate before covering the handle.
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(suspendHandles), name: Notification.Name("com.apple.screenIsLocked"),
            object: nil, suspensionBehavior: .deliverImmediately)
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(resumeHandles), name: Notification.Name("com.apple.screenIsUnlocked"),
            object: nil, suspensionBehavior: .deliverImmediately)
        NotificationCenter.default.addObserver(self, selector: #selector(retryMenuIfNeeded),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(updateGlassForDisplay),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        center.addObserver(self, selector: #selector(updateGlassForDisplay),
                           name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        if layoutAccess.remembered { activateLayout() }
        applyFocus(hidden: false)
        log("Login status = \(SMAppService.mainApp.status.rawValue), accessibility = \(MenuPermission.check()), saved file = \(access.remembered)")
        if (names.isEmpty && !tuckFocus) || !MenuPermission.check() || !access.remembered { showChooser() }
        else { scan(retry: true) }
    }

    @objc private func changed(_ event: Notification) {
        guard !asleep, let app = event.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              let id = app.bundleIdentifier else { return }
        let launched = event.name == NSWorkspace.didLaunchApplicationNotification
        if id == BarDisplays.notchID { updateGlassForDisplay(); return }
        if id == "com.apple.MenuBarAgent" {dropHandles()}
        if id != "com.apple.MenuBarAgent" {
            guard Plan.eligible(id) else { return }
            let relevant = entries.values.contains { $0.item == id || $0.owner == id } ||
                pins.values.contains(id) || app.localizedName.map(names.contains) == true
            // Also pick up a new outside neighbour while the user is
            // browsing. No polling or automatic selection of new apps.
            guard relevant || stripOpen || (launched && chooser?.window?.isVisible == true) || known[id] != nil else { return }
        }
        scan(delay: launched ? 1200 : 300, retry: launched)
    }

    @objc private func sleepNow() {
        asleep = true
        dropHandles()
        refreshTask?.cancel()
        cancelReveal()
        closePanel()
        restore()
    }

    @objc private func wakeNow() {
        asleep = false
        accessRetry = AccessRetry()
        menuRetry = .menu
        // The pre-sleep connection says nothing about the new menu host.
        // Accept an unlock that arrives before the first scan completes.
        if connected || connection == .failed { connection = .working }
        isCollapsed = true
        scan(delay: 850, retry: true)
    }

    private func stopWaitingForActivation() {
        NSWorkspace.shared.notificationCenter.removeObserver(self,
            name:NSWorkspace.didActivateApplicationNotification,object:nil)
    }

    @objc private func firstActivation() {
        guard connection == .failed, !asleep else {return}
        stopWaitingForActivation()
        scan(delay:250,retry:true)
    }

    @objc private func retryMenuIfNeeded() {
        guard !asleep, connection.retryOnWake(remembered: access.remembered) else { return }
        if connection == .access { accessRetry = AccessRetry() }
        log("Display session resumed. Checking the menu bar.")
        scan(delay: 500, retry: true)
    }

    func shutdown() {
        NotificationCenter.default.removeObserver(self)
        DistributedNotificationCenter.default().removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        glass.editing(false)
        sleepNow()
        access.close()
        layoutAccess.close()
    }

    private func restore() {
        applyFocus(hidden: false)
        guard !switches.owned.isEmpty else { return }
        access.resume()
        guard access.granted else { connection = .access; return }
        do { try switches.apply([]) }
        catch SwitchError.unavailable { access.close(); connection = .access }
        catch SwitchError.incompatible { connection = .incompatible }
        catch { connection = .retry }
    }

    private func fileUnavailable() {
        cancelReveal()
        closePanel()
        applyFocus(hidden: false)
        // Discard only the live lease. Keep the bookmark and the recovery
        // journal intact. Do not write against an unavailable preferences domain.
        access.close()
        notice = nil
        updateImage()
        if let delay = accessRetry.delay(remembered: access.remembered) {
            connection = .working
            log("Menu file unavailable. Retrying in \(delay) ms.")
            scan(delay: delay, retry: true)
        } else {
            connection = .access
            log("Menu file unavailable. Waiting for unlock or user action.")
        }
    }

    private func fail(_ error: Error) {
        if case SwitchError.unavailable = error { fileUnavailable(); return }
        cancelReveal()
        closePanel()
        connection = switch error {
        case SwitchError.incompatible: .incompatible
        default: .retry
        }
        restore()
        isCollapsed = !switches.owned.isEmpty
        notice = nil
        updateImage()
    }

    private func refreshEntries(_ items: [String: String], table: MenuTable) {
        let previous = barVisible ? activeNames : []
        // Hidden items vanish from the AX hierarchy but their processes remain.
        known = known.filter { id, _ in
            guard let owner = table.owner(of: id), switches.owned.contains(owner) else { return false }
            return !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty
        }
        known.merge(items.filter { Plan.eligible($0.key) }) { _, new in new }
        let catalog = Plan.Catalog(names: names, pins: pins, known: known, table: table, owned: switches.owned)
        entries = catalog.entries
        ownerByItem = Dictionary(uniqueKeysWithValues: known.keys.compactMap { id in table.owner(of: id).map { (id, $0) } })
        let next = entries.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        if next != rows { rows = next }
        if names != catalog.saved { names = catalog.saved; Preferences.tuckedApps = names }
        if pins != catalog.pins { pins = catalog.pins; Preferences.pinned = pins }
        if barVisible && previous != activeNames { resizePanel() }
    }

    private static func readMenu(geometry: Bool = false) async -> MenuReading? {
        let work = Task.detached(priority: .userInitiated) { BarReader.read(geometry:geometry) }
        return await withTaskCancellationHandler(operation: { await work.value }, onCancel: { work.cancel() })
    }

    private func scan(delay: Int = 0, retry: Bool = false) {
        guard !asleep else { return }
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            if delay > 0 { try? await Task.sleep(for: .milliseconds(delay)) }
            guard let self, !Task.isCancelled else { return }
            self.access.resume()
            guard self.access.granted else { self.fileUnavailable(); return }
            // Reconcile a previous termination or interrupted write before
            // discovering icons. This path also runs after a delayed reconnect.
            if !self.connected && !self.switches.owned.isEmpty {
                do { try self.switches.apply([]) } catch { self.fail(error); return }
                self.scan(delay: 900, retry: true)
                return
            }
            guard MenuPermission.check() else {
                self.cancelReveal()
                self.closePanel()
                self.restore()
                self.connection = .permission
                self.notice = nil
                return
            }
            let reading = await Self.readMenu(geometry:true)
            let items = reading?.items
            guard !Task.isCancelled, !self.asleep else { return }
            let decision = Plan.decide(items, retry: retry)
            guard decision == .use, let items else {
                if decision == .retry { self.scan(delay: 1450); return }
                if self.connection != .failed {
                    self.cancelReveal()
                    self.closePanel()
                    self.restore()
                    self.isCollapsed = true
                    self.notice = nil
                    self.updateImage()
                    // Preserve any permission or recovery error from restore.
                    guard self.switches.owned.isEmpty else {return}
                    self.connection = .failed
                }
                if let delay = self.menuRetry.delay(remembered:self.access.remembered) {
                    self.log("Menu unavailable. Checking again in \(delay) ms.")
                    self.scan(delay:delay)
                } else {
                    self.log("Menu unavailable. Waiting for unlock or user action.")
                }
                return
            }
            do {
                let table = try self.switches.table()
                self.access.confirmRead()
                let reconnecting = !self.connected
                let manual = self.switches.owned.filter { table.allowed[$0] == true }
                self.refreshEntries(items, table: table)
                if let reading { self.recordWidths(reading) }
                self.connection = .ready
                if let reading {self.syncHandles(reading)}
                // MenuBarAgent may still be animating a restore on a quick
                // relaunch. Recheck once, only for a missing, running pin.
                let settling = retry && self.pins.values.contains { id in
                    guard self.known[id] == nil, let owner = table.owner(of: id), table.allowed[owner] == true else { return false }
                    return !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty
                }
                if !manual.isEmpty {
                    // Respect a user who turned a switch back on outside Tuck.
                    self.apply(show: true, automatic: true)
                    self.autoHideTimer?.invalidate()
                    self.autoHideTimer = nil
                } else if self.isCollapsed {
                    self.apply(show: false, automatic: true)
                } else if self.stripOpen {
                    if self.strip != nil {
                        if self.selectedIDs != self.switches.owned { self.retryAsStrip() }
                        else { self.checkPlacement(immediate:true,using:reading) }
                    }
                } else if self.revealed == nil {
                    self.notice = "Showing icons"
                    if let reading, !self.groupItems.isEmpty, !self.arrangement.needsRecovery {
                        self.groupItems.formIntersection(items.keys)
                        _ = self.displayGroup(reading, items: self.groupItems)
                    }
                    if reconnecting { self.scheduleAutoHideIfNeeded() }
                }
                guard self.connected else { return }
                self.accessRetry = AccessRetry()
                self.menuRetry = .menu
                if settling && !Task.isCancelled { self.scan(delay: 1750) }
                self.log("Read \(items.count) menu owners, \(self.selectedIDs.count) selected, Tuck present = \(items[Plan.own] != nil), persistent file = \(self.access.persistent)")
            } catch { self.fail(error) }
        }
    }

    func connect() {
        if !access.granted || connection == .access {
            access.choose { [weak self] granted in
                guard granted, let self else { return }
                self.connection = .working
                self.isCollapsed = true
                self.accessRetry = AccessRetry()
                self.scan(retry: true)
            }
        } else if !MenuPermission.check() { grantAccessibility() }
        else { connection = .working; isCollapsed = true; scan(retry: true) }
    }

    func select(_ name: String, _ hide: Bool) {
        guard connected else { return }
        if hide {
            guard let item = entries[name]?.item, !names.contains(name) else { return }
            names.append(name)
            pins[name] = item
        } else {
            names.removeAll { $0 == name }
            pins.removeValue(forKey: name)
        }
        Preferences.tuckedApps = names
        Preferences.pinned = pins
        if stripOpen { retryAsStrip() }
        else { apply(show: !isCollapsed) }
    }

    func selectFocus(_ value: Bool) {
        guard connected else { return }
        tuckFocus = value
        Preferences.tuckFocus = value
        applyFocus(hidden: isCollapsed || revealed != nil)
        if barVisible { resizePanel() }
        if isCollapsed { describeCollapsed() }
    }

    private func applyFocus(hidden: Bool) {
        let want = hidden && tuckFocus
        do {
            try focus.apply(hidden: want)
            focusWarning = want && !focus.ownsSwitch ? "Focus is already hidden by macOS." : nil
            if want { log("Focus indicator tucked = \(focus.ownsSwitch)") }
        } catch {
            if want {
                tuckFocus = false
                Preferences.tuckFocus = false
                try? focus.apply(hidden: false)
            }
            if focus.ownsSwitch {
                focusWarning = "Couldn’t restore the Focus icon. Try Show All again."
            } else if case FocusIcon.Failure.changed = error {
                focusWarning = "Focus visibility was changed outside Tuck. Your setting was kept."
            } else {
                focusWarning = "Focus icon control is unavailable. Other icons still work."
            }
        }
    }

    private func describeCollapsed() {
        let count = switches.owned.count
        if count == 0 { notice = focus.ownsSwitch ? "Tucked • Focus" : "No active selections" }
        else { notice = "Tucked • \(count) \(count == 1 ? "app" : "apps")" + (focus.ownsSwitch ? " + Focus" : "") }
    }

    func showFocusIcon() {
        closePanel()
        guard connected, tuckFocus else { return }
        refreshTask?.cancel()
        cancelReveal()
        do { try switches.apply(selectedIDs) } catch { fail(error); return }
        applyFocus(hidden: false)
        revealed = "Focus"
        isCollapsed = false
        notice = "Using macOS Focus visibility"
        updateImage()
        scheduleAutoHideIfNeeded()
    }

    func reorder(from: IndexSet, to: Int) {
        names.move(fromOffsets: from, toOffset: to)
        Preferences.tuckedApps = names
    }

    func shortcut(_ name: String) -> NSImage {
        guard let entry = entries[name] else {return icon(name)}
        return MenuGlyph.image(id:entry.item,owner:entry.owner,name:name,side:28)
    }

    func icon(_ name: String) -> NSImage {
        if let id = entries[name]?.owner ?? pins[name],
           let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
            return NSWorkspace.shared.icon(forFile: url.path)
        }
        return NSImage(systemSymbolName: "app.dashed", accessibilityDescription: name) ?? NSImage()
    }

    private func cancelReveal() {
        pendingFold = nil
        verifyTask?.cancel()
        endStrip()
        glass.close()
        groupItems.removeAll()
        rollbackLayout()
        pressTask?.cancel()
        autoHideTimer?.invalidate()
        autoHideTimer = nil
        revealed = nil
    }

    func collapse() { apply(show: false) }
    func expand() { apply(show: true) }
    private func toggleCollapsed() {
        if pendingFold != nil {
            // Cancel the completion before replacing either animation.
            pendingFold = nil
            let animated = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            strip?.setExpanded(true,animated:animated)
            glass.setExpanded(true,animated:animated)
            scheduleAutoHideIfNeeded()
            log("Reversed fold in current slot")
        } else if isCollapsed { expand() }
        else { fold() }
    }

    /// Only a user toggle or the auto-hide timer waits for the glass.
    /// Sleep, a changed slot, menu actions and cancellation close immediately.
    private func fold() {
        guard pendingFold == nil else {return}
        guard !asleep, connected, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              strip?.isVisible == true || glass.hasVisibleGroup else { collapse(); return }
        autoHideTimer?.invalidate()
        autoHideTimer = nil
        stripCheckTask?.cancel()
        stripCheckTask = nil
        verifyTask?.cancel()
        let ticket = UUID()
        pendingFold = ticket
        // Hold the reserved width until the last frame has disappeared.
        // A completion from an old row can never close a later one.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak self] in
            Task { @MainActor in
                guard let self, self.pendingFold == ticket else { return }
                self.log("Fold complete, releasing slot")
                self.pendingFold = nil
                self.collapse()
            }
        }
        strip?.setExpanded(false,animated:true)
        glass.setExpanded(false,animated:true)
        CATransaction.commit()
        log("Folding in reserved slot")
    }

    private func apply(show: Bool, automatic: Bool = false, planned: Bool = false) {
        guard !asleep else { return }
        guard connected, access.granted, MenuPermission.check() else {
            cancelReveal()
            closePanel()
            restore()
            if !automatic { showChooser() }
            return
        }
        if !automatic { closePanel(); refreshTask?.cancel() }
        let previousGroup = groupItems
        cancelReveal()
        do {
            let previous = switches.owned
            if show && !automatic && !planned && !previous.isEmpty {
                planReveal(previous.intersection(selectedIDs))
                return
            }
            if show && !automatic {
                let chosen = previous.intersection(selectedIDs)
                groupItems = previous.isEmpty ? previousGroup.filter { selectedIDs.contains(ownerByItem[$0] ?? "") }
                    : Set(ownerByItem.compactMap { chosen.contains($0.value) ? $0.key : nil })
                prepareGroup(chosen)
            }
            let requested: Set<String> = show ? [] : selectedIDs
            if previous != requested { try switches.apply(requested) }
            let hadFocus = focus.ownsSwitch
            applyFocus(hidden: !show)
            isCollapsed = !show
            updateImage()
            if show { notice = "Showing icons" } else { describeCollapsed() }
            if previous != switches.owned || hadFocus != focus.ownsSwitch || !groupItems.isEmpty {
                verify(hidden: switches.owned, group: groupItems, allowStrip: show && !automatic && !previous.isEmpty)
            }
            if show { scheduleAutoHideIfNeeded() }
        } catch SwitchError.unavailable {
            // Preserve the pending Show / Hide intent, including auto-hide.
            isCollapsed = !show
            fileUnavailable()
        } catch { fail(error) }
    }

    /// A late status change can invalidate a good preflight. Recover to
    /// the scrollable row rather than opening or covering a system arrow.
    private func verify(hidden: Set<String>, group: Set<String> = [], allowStrip: Bool = false) {
        let expectedHidden = Set(ownerByItem.compactMap { hidden.contains($0.value) ? $0.key : nil })
        let expectedShown = Set(known.keys).subtracting(expectedHidden)
        verifyTask = Task { [weak self] in
            let delays = group.isEmpty ? [hidden.isEmpty ? 600 : 1200, 1050] : [65, 110, 270, 620]
            var visible = false
            for delay in delays {
                try? await Task.sleep(for: .milliseconds(delay))
                guard let self, !Task.isCancelled else { return }
                let reading = await Self.readMenu(geometry:true)
                guard !Task.isCancelled else { return }
                guard let reading else { continue }
                let menu = reading.items
                let left = expectedHidden.intersection(menu.keys)
                let missing = expectedShown.subtracting(menu.keys)
                visible = left.isEmpty && missing.isEmpty && menu[Plan.own] != nil
                self.log("Verify hidden=\(hidden.count) remaining=\(left.count) missing=\(missing.count) Tuck=\(menu[Plan.own] != nil)")
                if allowStrip && reading.bands.contains(where: { band in
                    band.needsOverflow(group) || (band.slots.contains { $0.expandedOverflow } &&
                        band.slots.contains { group.contains($0.id ?? "") })
                }) {
                    self.retryAsStrip()
                    return
                }
                guard visible else { continue }
                self.syncHandles(reading)
                if group.isEmpty || self.displayGroup(reading, items: group) { return }
            }
            guard let self, !Task.isCancelled else { return }
            if allowStrip && !group.isEmpty && MenuPermission.check() {
                self.retryAsStrip()
                return
            }
            if !visible { self.glass.close() }
            self.rollbackLayout()
            if visible && !group.isEmpty {
                self.layoutHint = "Couldn’t fit the group beside Tuck. The icons still work."
            } else { self.notice = "Check menu bar visibility" }
            if !MenuPermission.check() {
                self.glass.close()
                self.restore()
                self.connection = .permission
            }
        }
    }

    func closePanel() {
        guard barVisible || dismiss != nil || localDismiss != nil else { return }
        if let dismiss { NSEvent.removeMonitor(dismiss) }
        if let localDismiss { NSEvent.removeMonitor(localDismiss) }
        dismiss = nil
        localDismiss = nil
        if panel.isVisible { panel.orderOut(nil) }
        panel.contentView = nil
        if barVisible { barVisible = false }
    }
    func closePanelAndChoose() { closePanel(); showChooser() }

    private func resizePanel() {
        guard canToggle, let screen = panel.screen else {closePanel(); return}
        placePanel(on:screen,center:panel.frame.midX)
    }

    private func placePanel(on screen: NSScreen, center: CGFloat) {
        let frame = screen.visibleFrame
        let bar = NSHostingView(rootView: Shelf(controller: self))
        let size = bar.fittingSize
        let x = min(frame.maxX - size.width - 8, max(frame.minX + 8, center - size.width / 2))
        let y = min(frame.maxY, screen.frame.maxY - NSStatusBar.system.thickness) - size.height - 5
        panel.contentView = glass.floatingContent(bar, size: size)
        panel.setFrame(NSRect(origin: .init(x: x.rounded(), y: y.rounded()), size: size), display: true)
    }

    func showPanel() {
        if panel.isVisible { closePanel(); return }
        if stripOpen { collapse() }
        guard connected, canToggle else { showChooser(); return }
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main else { return }
        panel.title = "Tuck Bar"
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        placePanel(on:screen,center:mouse.x)
        panel.makeKeyAndOrderFront(nil)
        barVisible = panel.isVisible && panel.frame.width > 0 && panel.frame.height > 0
        log("Floating Bar visible=\(barVisible), buttons=\(activeNames.count), size=\(panel.frame.size)")
        dismiss = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            self?.closePanel()
        }
        localDismiss = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] e in
            if e.type == .keyDown {
                if e.keyCode == 53 { self?.closePanel(); return nil }
            } else if e.window != self?.panel && e.window != self?.statusItem.button?.window &&
                      e.window != self?.chooser?.window && !(e.window is HandlePanel) { self?.closePanel() }
            return e
        }
    }

    func openItem(_ name: String) {
        closePanel()
        guard connected, MenuPermission.check(), access.granted, let entry = entries[name] else { showChooser(); return }
        openMenu(StripItem(id:entry.item,owner:entry.owner,name:name,tucked:true))
    }

    private func openMenu(_ item: StripItem) {
        guard connected, MenuPermission.check(), access.granted,
              Plan.eligible(item.id), Plan.eligible(item.owner) else { collapse(); return }
        let id = item.id
        refreshTask?.cancel()
        cancelReveal()
        do { try switches.apply(item.tucked ? selectedIDs.subtracting([item.owner]) : selectedIDs) }
        catch { fail(error); return }
        verify(hidden: switches.owned)
        applyFocus(hidden: true)
        revealed = item.owner
        isCollapsed = false
        notice = "Showing " + item.name
        updateImage()
        pressTask = Task {
            for delay in [180, 340, 640, 900] {
                try? await Task.sleep(for: .milliseconds(delay))
                guard !Task.isCancelled else { return }
                let work = Task.detached { BarReader.scan(press: id)?[id] }
                let found = await withTaskCancellationHandler(operation: { await work.value }, onCancel: { work.cancel() })
                guard !Task.isCancelled else { return }
                if let result = found {
                    log("Menu action accepted=\(result == "0")")
                    if result == "0" || result == String(AXError.cannotComplete.rawValue) {
                        scheduleAutoHideIfNeeded()
                        return
                    }
                    if result.hasPrefix("unsupported") { continue }
                    break
                }
            }
            // Some apps provide no accessibility action. Keep just the chosen icon usable.
            notice = "Click the revealed icon"
            scheduleAutoHideIfNeeded()
        }
    }

    private func scheduleAutoHideIfNeeded() {
        autoHideTimer?.invalidate()
        autoHideTimer = nil
        guard Preferences.autoHideEnabled, !isCollapsed else { return }
        let timer = Timer(timeInterval: Preferences.autoHideSeconds, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.fold() }
        }
        timer.tolerance = min(0.25, Preferences.autoHideSeconds * 0.02)
        RunLoop.main.add(timer, forMode: .common)
        autoHideTimer = timer
    }

    private func updateImage(reserving: Bool = false) {
        guard let button = statusItem.button else {return}
        IconStyle.current.display(on:button,collapsed:isCollapsed,leadingSpace:leadingSpace,reserving:reserving)
        if reserving || leadingSpace > 0 {
            log("Status width=\(leadingSpace) transparent=\(button.isTransparent) pressed=\(button.isHighlighted)")
        }
    }

    func showChooser() {
        if !asleep { scan(retry: !connected) }
        if chooser == nil {
            let controller = ChooserWindowController(controller: self)
            chooser = controller
            if let window = controller.window {
                let center = NotificationCenter.default
                center.addObserver(self,selector:#selector(windowWillClose),name:NSWindow.willCloseNotification,object:window)
                center.addObserver(self,selector:#selector(windowDidBecomeKey),name:NSWindow.didBecomeKeyNotification,object:window)
            }
        }
        chooser?.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        chooser?.window?.makeKeyAndOrderFront(nil)
    }

    @objc private func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === chooser?.window else { return }
        NotificationCenter.default.removeObserver(self,name:nil,object:window)
        glass.editing(false)
        closePanel()
        chooser = nil
        query = ""
    }

    @objc private func windowDidBecomeKey(_ notification: Notification) {
        if !connected && connection != .working { scan() }
    }

    // MARK: - Actions & menu

    @objc private func clicked(_ sender: Any?) {
        if NSApp.currentEvent?.type == .rightMouseUp {
            showMenu()
        } else if NSApp.currentEvent?.modifierFlags.contains(.command) == true {
            // A command-drag is a menu-bar reorder, not an icon action.
            if strip != nil { checkPlacement(immediate:true) }
        } else if NSApp.currentEvent?.type == .leftMouseUp,
                  strip?.handleStatusClick(at:NSEvent.mouseLocation) == true {
            return
        } else {
            primaryClick(option: (NSApp.currentEvent?.modifierFlags ?? NSEvent.modifierFlags).contains(.option))
        }
    }

    func primaryClick(option: Bool = false) {
        log("Click: floating=\(floating), option=\(option)")
        // After a missed unlock all switches have been restored. The
        // first click can tuck them again without opening a settings window.
        if (connection == .failed || connection == .working), access.remembered,
           (!names.isEmpty || tuckFocus), MenuPermission.check() {
            scan(retry:true)
            return
        }
        guard connected, canToggle else { showChooser(); return }
        switch ClickAction.resolve(floating: floating, option: option) {
        case .bar: showPanel()
        case .toggle: toggleCollapsed()
        }
    }

    private func showMenu(at point: CGPoint? = nil) {
        closePanel()
        let menu = NSMenu()
        let toggleItem = NSMenuItem(title: isCollapsed ? "Show Tucked Icons" : "Hide Tucked Icons",
                                    action: #selector(menuToggle), keyEquivalent: "")
        toggleItem.target = self
        toggleItem.isEnabled = canToggle
        if connected && canToggle { menu.addItem(toggleItem) }

        let choose = NSMenuItem(title: connected ? "Manage Icons…" : "Open Tuck…", action: #selector(menuChoose), keyEquivalent: ",")
        choose.target = self
        menu.addItem(choose)
        menu.addItem(.separator())

        let autoHide = NSMenuItem(title: "Hide Again After", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        let never = NSMenuItem(title: "Never", action: #selector(setAutoHideNever), keyEquivalent: "")
        never.target = self
        never.state = Preferences.autoHideEnabled ? .off : .on
        sub.addItem(never)
        sub.addItem(.separator())
        for (title, secs) in [("5 seconds", 5.0), ("10 seconds", 10.0), ("30 seconds", 30.0), ("1 minute", 60.0), ("5 minutes", 300.0)] {
            let mi = NSMenuItem(title: title, action: #selector(setAutoHideSeconds(_:)), keyEquivalent: "")
            mi.target = self
            mi.representedObject = secs
            mi.state = (Preferences.autoHideEnabled && Preferences.autoHideSeconds == secs) ? .on : .off
            sub.addItem(mi)
        }
        autoHide.submenu = sub
        menu.addItem(autoHide)

        let styleItem = NSMenuItem(title: "Icon Style", action: nil, keyEquivalent: "")
        let styleMenu = NSMenu()
        for style in IconStyle.allCases {
            let mi = NSMenuItem(title: style.title, action: #selector(setIconStyle(_:)), keyEquivalent: "")
            mi.target = self
            mi.representedObject = style.rawValue
            mi.image = style.image(collapsed: true)
            mi.state = style == IconStyle.current ? .on : .off
            styleMenu.addItem(mi)
        }
        styleItem.submenu = styleMenu
        menu.addItem(styleItem)

        let login = NSMenuItem(title: "Launch at Login", action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
        login.target = self
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)

        let behavior = NSMenuItem(title: "On Click", action: nil, keyEquivalent: "")
        let options = NSMenu()
        for choice in ClickAction.allCases {
            let item = NSMenuItem(title: choice.rawValue, action: #selector(changeMode(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = choice.rawValue
            item.state = choice == ClickAction.resolve(floating: floating, option: false) ? .on : .off
            options.addItem(item)
        }
        behavior.submenu = options
        menu.insertItem(behavior, at: 1)
        let status = NSMenuItem(title: message, action: nil, keyEquivalent: "")
        status.isEnabled = false
        menu.insertItem(status, at: 0)

        if !layoutEnabled && layoutAccess.remembered {
            let reset = NSMenuItem(title: "Forget Icon Order File", action: #selector(forgetLayoutFile), keyEquivalent: "")
            reset.target = self
            menu.addItem(reset)
        }
        if access.granted || access.remembered {
            let forget = NSMenuItem(title: "Forget Menu Bar File…", action: #selector(forgetMenuFile), keyEquivalent: "")
            forget.target = self
            menu.addItem(forget)
        }
        if !MenuPermission.check() {
            let ax = NSMenuItem(title: "Grant Accessibility Access…", action: #selector(grantAccessibility), keyEquivalent: "")
            ax.target = self
            menu.addItem(ax)
        }

        menu.addItem(.separator())
        let support = NSMenuItem(title: "Support Tuck on Ko-fi ♥", action: #selector(openSupport), keyEquivalent: "")
        support.target = self
        menu.addItem(support)
        menu.addItem(NSMenuItem(title: "Quit Tuck", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))

        if let point { menu.popUp(positioning:nil,at:point,in:nil); return }
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func menuToggle() { toggleCollapsed() }
    @objc private func menuChoose() { showChooser() }

    @objc private func setAutoHideNever() {
        Preferences.autoHideEnabled = false
        autoHideTimer?.invalidate()
        autoHideTimer = nil
    }

    @objc private func setAutoHideSeconds(_ sender: NSMenuItem) {
        guard let secs = sender.representedObject as? Double else { return }
        Preferences.autoHideEnabled = true
        Preferences.autoHideSeconds = secs
        if !isCollapsed { scheduleAutoHideIfNeeded() }
    }

    @objc private func toggleLaunchAtLogin() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled { try service.unregister() } else { try service.register() }
        } catch {
            let alert = NSAlert()
            alert.messageText = "Couldn't change Launch at Login"
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
    }

    @objc private func setIconStyle(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let style = IconStyle(rawValue: raw) else { return }
        let previous = IconStyle.current
        guard previous != style else { return }
        IconStyle.current = style
        if previous.handleWidth != style.handleWidth {dropHandles(); requestHandles(delay:160)}
        // Keep the row and scroll position for equally sized marks. A
        // reservation in progress will draw the new mark once the gap is safe.
        if stripOpen && previous.handleWidth != style.handleWidth { retryAsStrip() }
        if statusItem.button?.isTransparent != true { updateImage() }
    }

    @objc private func changeMode(_ sender: NSMenuItem) {
        guard let value = sender.representedObject as? String, let action = ClickAction(rawValue: value) else { return }
        floating = action == .bar
    }

    @objc private func forgetLayoutFile() { setLayoutEnabled(false) }

    @objc private func forgetMenuFile() {
        let alert = NSAlert()
        alert.messageText = "Forget the menu bar file?"
        alert.informativeText = "Tuck will restore its icons and remove its saved file access. Your app choices will be kept."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Restore & Forget")
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        refreshTask?.cancel()
        cancelReveal()
        closePanel()
        restore()
        guard switches.owned.isEmpty, !focus.ownsSwitch else { showChooser(); return }
        access.forget()
        isCollapsed = false
        updateImage()
        connection = .access
        notice = nil
    }

    @objc private func openSupport() {
        NSWorkspace.shared.open(Self.supportURL)
    }

    @objc private func grantAccessibility() {
        _ = MenuPermission.check(prompt: true)
    }

    private func log(_ message: @autoclosure () -> String) {
        if CommandLine.arguments.contains("-debugLog") {
            print(message())
            fflush(nil)
        }
    }
}
