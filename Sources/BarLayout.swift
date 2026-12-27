import Foundation

/// Menu host coordinates, in global points with a top-left origin.
struct BarSpace: Equatable, Sendable {
    let screen: CGRect
    let exclusion: CGRect?
    let menuHeight: CGFloat

    init(screen: CGRect, menuHeight: CGFloat, notch: CGRect?, live: [CGRect], running: Bool) {
        self.screen = screen
        self.menuHeight = max(18, min(70, menuHeight))
        let header = CGRect(x:screen.minX, y:screen.minY, width:screen.width, height:self.menuHeight)
        let active = live.filter { $0.intersects(header) && $0.width > 0 && $0.width < screen.width &&
            abs($0.midX - screen.midX) < max(32,screen.width * 0.1) }
        var occupied = notch ?? .null
        for frame in active { occupied = occupied.union(frame) }
        if running && (notch != nil || !active.isEmpty) {
            // My Notch currently adds 78 pt of controls and can show both
            // a 68 pt focus badge and an 80 pt activity badge. Reserve the
            // maximum compact state so a new badge needs no idle polling.
            let envelope = (notch?.width ?? 86) + (notch == nil ? 0 : 78) + 68 + 80
            let center = notch?.midX ?? active.first?.midX ?? screen.midX
            occupied = occupied.union(CGRect(x:center-envelope/2, y:header.minY,
                                            width:envelope, height:header.height))
        }
        exclusion = occupied.isNull ? nil : occupied.insetBy(dx:-12,dy:-6)
    }

    func containsBar(_ frame: CGRect) -> Bool {
        abs(screen.minY-frame.minY) < 8 && screen.contains(CGPoint(x:frame.midX,y:frame.midY))
    }

    /// MenuBarAgent may expose two identical windows for a single display.
    /// Every copy of our slot on that screen must be safe and agree.
    func confirmedHandle(in bands: [MenuBand], reserved: CGFloat, keeping previous: CGRect? = nil,
                         prior: CGFloat? = nil) -> CGRect? {
        var result: CGRect?
        for band in bands where band.slots.contains(where:{
            $0.id == Plan.own && !$0.frame.isEmpty && containsBar($0.frame)
        }) {
            var rect = band.handleFrame(reserved:reserved,space:self)
            // Before a resize takes effect only keep the existing target.
            if rect == nil, let previous, let prior, band.handleFrame(reserved:prior,space:self) == previous {
                rect = previous
            }
            guard let rect, result == nil || result == rect else {return nil}
            result = rect
        }
        return result
    }

    func limits(near anchor: CGRect) -> ClosedRange<CGFloat>? {
        var left = screen.minX + 8
        var right = screen.maxX - 8
        if let exclusion {
            if anchor.midX >= exclusion.midX { left = max(left,exclusion.maxX) }
            else { right = min(right,exclusion.minX) }
        }
        guard left.isFinite, right.isFinite, left < right else { return nil }
        return ceil(left)...floor(right)
    }

    /// The trailing edge of a status item is fixed. Expanding it consumes
    /// the free space to the left of *all* neighbours, not just the dot.
    func available(in band: MenuBand) -> CGFloat {
        guard let anchor = band.anchor, containsBar(anchor), let limits = limits(near:anchor),
              anchor.minX >= limits.lowerBound, anchor.maxX <= limits.upperBound else { return 0 }
        var edge = anchor.minX
        for slot in band.slots where !slot.frame.isEmpty && slot.frame.intersects(band.frame) {
            guard slot.frame.midX < anchor.midX else { continue }
            if let exclusion, slot.frame.maxX <= exclusion.minX && anchor.minX >= exclusion.maxX { continue }
            if slot.overflow || slot.expandedOverflow { return 0 }
            edge = min(edge, slot.frame.minX)
        }
        return max(0, floor(edge - limits.lowerBound))
    }

    func under(_ anchor: CGRect, width: CGFloat, height: CGFloat) -> CGRect? {
        guard let limits = limits(near:anchor), width > 0, height > 0,
              width <= limits.upperBound - limits.lowerBound else { return nil }
        let x = floor(max(limits.lowerBound,min(anchor.maxX - width,limits.upperBound - width)))
        let frame = CGRect(x:x,y:ceil(screen.minY+menuHeight+5),width:width,height:height)
        guard screen.contains(frame), exclusion?.intersects(frame) != true else { return nil }
        return frame
    }
}

extension MenuBand {
    var anchor: CGRect? {
        let anchors = slots.filter { $0.id == Plan.own && !$0.frame.isEmpty && $0.frame.intersects(frame) }
        guard anchors.count == 1, let a = anchors.first?.frame,
              a.width.isFinite, a.minX.isFinite, a.minY.isFinite else {return nil}
        return a
    }

    /// Trim away the reserved strip. Accept only an unambiguous compact
    /// handle in the actual menu row, wholly clear of every other control.
    func handleFrame(reserved: CGFloat, space: BarSpace) -> CGRect? {
        guard reserved.isFinite, reserved >= 0, let box = anchor, space.containsBar(box),
              box.height.isFinite, (18...70).contains(box.height), (12...48).contains(box.width-reserved)
        else {return nil}
        let x = ceil(box.minX+reserved), y = ceil(box.minY)
        let target = CGRect(x:x,y:y,width:floor(box.maxX)-x,height:floor(box.maxY)-y)
        let header = CGRect(origin:space.screen.origin,size:.init(width:space.screen.width,height:space.menuHeight))
        guard target.width>=12, target.height>=18, header.contains(target), frame.contains(target),
              space.exclusion?.intersects(target) != true,
              !slots.contains(where: { $0.id != Plan.own && $0.frame.intersects(target) }) else {return nil}
        return target
    }

    /// Only the actual space reserved in Tuck's status item can take input.
    /// An ambiguous slot falls back below the menu, never over another app.
    func inlineFrame(before original: CGRect, width: CGFloat, space: BarSpace) -> CGRect? {
        guard let box = anchor, space.containsBar(box), abs(box.maxX - original.maxX) <= 1,
              abs(box.width - original.width - width) <= 1,
              box.width > width, width >= 24, let limits = space.limits(near:box),
              box.minX >= limits.lowerBound, box.maxX <= limits.upperBound else { return nil }
        let target = CGRect(x:ceil(box.minX), y:floor(box.midY - min(28,frame.height-2)/2),
                            width:width, height:min(28,frame.height-2))
        guard target.maxX <= original.minX + 1, space.screen.contains(target),
              space.exclusion?.intersects(target) != true else { return nil }
        for item in slots where item.id != Plan.own && item.frame.intersects(frame) {
            if item.overflow || item.expandedOverflow || item.frame.intersects(target) ||
                item.frame.intersects(box) { return nil }
            if item.frame.minX < box.minX && item.frame.maxX > (space.exclusion?.midX ?? space.screen.minX)
                && item.frame.minX < limits.lowerBound { return nil }
        }
        return target
    }

    func itemsAroundTuck(excluding hidden: Set<String>) -> (left:[String],right:[String]) {
        guard let box = anchor else { return ([],[]) }
        var seen = hidden
        var left = [String](), right = [String]()
        for slot in slots.sorted(by: { $0.frame.midX < $1.frame.midX }) {
            guard let id = slot.id, Plan.eligible(id), seen.insert(id).inserted else { continue }
            if slot.frame.midX < box.midX { left.append(id) } else { right.append(id) }
        }
        return (left,right)
    }
}

/// The menu host can report the destination while the old icons are
/// still moving. Check the empty space and both adjacent edges twice.
/// This value lives only for a single expansion.
struct StripPlacement: Equatable {
    let frame: CGRect
    let leftEdge: CGFloat?
    let rightEdge: CGFloat?

    init?(band: MenuBand, before original: CGRect, width: CGFloat, space: BarSpace) {
        guard let area = band.inlineFrame(before:original,width:width,space:space) else {return nil}
        frame = area
        let others = band.slots.filter { $0.id != Plan.own && $0.frame.intersects(band.frame) }
        leftEdge = others.lazy.map(\.frame.maxX).filter { $0 <= area.minX }.max()
        rightEdge = others.lazy.map(\.frame.minX).filter { $0 >= area.maxX }.min()
    }
}

struct StripConfirmation {
    private var previous: [StripPlacement]?
    mutating func accepts(_ latest: [StripPlacement]?) -> Bool {
        defer { previous = latest }
        guard let latest, !latest.isEmpty else { return false }
        return latest == previous
    }
}

/// One scroll viewport, in whole icon columns. The first page never
/// includes an outside item. Scrolling reveals those beyond either end.
struct StripLayout: Equatable, Sendable {
    let columns: Int
    let stride: CGFloat
    let total: Int
    let selected: Range<Int>
    var arrow: CGFloat { total > columns ? 16 : 0 }
    var width: CGFloat { stride * CGFloat(columns) + 2 * arrow }
    var maxOffset: CGFloat { CGFloat(total - columns) * stride }
    var start: CGFloat { CGFloat(selected.upperBound - columns) * stride }
    var selectionX: CGFloat { CGFloat(selected.lowerBound) * stride }
    var selectionWidth: CGFloat { CGFloat(selected.count) * stride }

    init?(room: CGFloat, before: Int, count: Int, after: Int) {
        guard room.isFinite, room >= 26, room <= 1_000_000,
              (0...512).contains(before), (0...512).contains(after), (1...512).contains(count) else { return nil }
        selected = before..<(before+count)
        total = before + count + after
        let scroll = total > count || CGFloat(total) * 26 > room
        let budget = floor(room) - (scroll ? 32 : 0)
        let n = min(count, Int(budget / 26))
        guard n >= 1 else { return nil }
        columns = n
        stride = min(32,floor(budget / CGFloat(n)))
    }
    func clamp(_ offset: CGFloat) -> CGFloat {
        guard offset.isFinite else {return start}
        return min(maxOffset,max(0,offset))
    }
    func next(_ offset: CGFloat, by steps: Int) -> CGFloat {
        clamp(((clamp(offset)/stride).rounded()+CGFloat(steps))*stride)
    }
    func wheel(_ offset: CGFloat, dx: CGFloat, dy: CGFloat, precise: Bool) -> CGFloat {
        let delta = abs(dx) >= abs(dy) ? dx : dy
        guard delta.isFinite, delta != 0 else {return clamp(offset)}
        if precise { return clamp(offset-delta) }
        return next(offset, by:delta < 0 ? 1 : -1)
    }
}
