import Foundation

/// Coordinates are in the menu host's global, top-left coordinate system.
/// Each slot is a whole direct child of the host window, not the (possibly
/// much smaller) accessibility button or its label.
struct MenuBand: Sendable {
    struct Slot: Sendable {
        let frame: CGRect
        var id: String?
        var overflow = false
        var expandedOverflow = false
    }
    let frame: CGRect
    var slots: [Slot]

    /// The system folds multiple items into the same seat on narrow bars.
    /// Only open a fold touching the revealed set or its immediate neighbour.
    func needsOverflow(_ showing: Set<String>) -> Bool {
        guard !showing.isEmpty, slots.contains(where: { $0.id == Plan.own }),
              let arrow = slots.first(where: { $0.overflow && !$0.frame.isEmpty }) else { return false }
        let members = slots.filter { showing.contains($0.id ?? "") && !$0.frame.isEmpty }
        guard let first = members.map(\.frame.minX).min() else { return false }
        return members.contains { $0.frame.intersects(arrow.frame) } ||
            slots.contains { slot in
                guard let id = slot.id, Plan.eligible(id), !showing.contains(id) else { return false }
                return slot.frame.intersects(arrow.frame) && abs(slot.frame.maxX - first) < 20
            }
    }

    struct Group: Equatable, Sendable {
        let frame: CGRect
        let besideTuck: Bool
        let overlaps: Bool
    }

    /// One capsule for the entire reveal. Never bridge an unrelated item,
    /// a system indicator, another display, or the notch.
    func group(revealed: Set<String>) -> Group? {
        guard !revealed.isEmpty, frame.height >= 18, frame.height <= 70,
              frame.width > 0, frame.width.isFinite, frame.origin.x.isFinite, frame.origin.y.isFinite else { return nil }
        let visible = slots.filter {
            $0.frame.width > 0 && $0.frame.height > 0 && $0.frame.intersects(frame)
        }.sorted { $0.frame.midX < $1.frame.midX }
        let members = visible.indices.filter { revealed.contains(visible[$0].id ?? "") }
        guard let first = members.first, let last = members.last,
              members.count == last - first + 1,
              Set(members.compactMap { visible[$0].id }) == revealed,
              let tuck = visible.firstIndex(where: { $0.id == Plan.own }) else { return nil }
        let boxes = members.map { visible[$0].frame }
        guard boxes.allSatisfy({ $0.width <= 320 && $0.width.isFinite && $0.height <= 70 && $0.midY >= frame.minY && $0.midY <= frame.maxY }) else { return nil }
        let bounds = boxes.reduce(CGRect.null) { $0.union($1) }
        let left = first == 0 ? frame.minX : visible[first - 1].frame.maxX
        let right = last + 1 < visible.count ? visible[last + 1].frame.minX : frame.maxX
        // The panel expands to enclosing whole points. Reserve those
        // fractions inside the group even on a scaled external display.
        let x = max(ceil(left), left + 0.5, bounds.minX + 0.5)
        let end = min(floor(right), right - 0.5, bounds.maxX - 0.5)
        let height = min(26, frame.height - 2)
        guard end > x + 12, end - x <= frame.width, x.isFinite, end.isFinite else { return nil }
        let rect = CGRect(x: x, y: frame.midY - height / 2, width: end - x, height: height)
        let overlaps = zip(boxes, boxes.dropFirst()).contains { $0.maxX - $1.minX > 3 }
        return Group(frame: rect, besideTuck: tuck == last + 1 && right - bounds.maxX <= 18,
                     overlaps: overlaps)
    }

    /// Convert AX pixels in points to AppKit points across non-zero origins.
    static func displayFrame(_ rect: CGRect, top: CGFloat, screen: CGRect,
                             notch: CGRect?) -> CGRect? {
        // NSPanel rounds to the enclosing whole-point frame. Normalize here
        // so a second measurement reuses the first panel at Retina half-points.
        let result = CGRect(x: rect.minX, y: top - rect.maxY, width: rect.width, height: rect.height).integral
        guard screen.contains(result), screen.maxY - result.maxY < 25,
              result.width >= 12, result.height >= 16,
              notch?.intersects(result) != true else { return nil }
        return result
    }
}

struct MenuReading: Sendable {
    let items: [String:String]
    var bands: [MenuBand] = []
}
