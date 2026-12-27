import Foundation

private func location(_ id: String) -> [String: Any] { ["bundle": ["_0": id]] }

private func item(_ id: String, _ on: Bool, _ refs: [String] = []) -> [Any] {
    let key = location(id)
    return [key, ["isAllowed": on, "location": key,
                  "menuItemLocations": (refs.isEmpty ? [id] : refs).map(location),
                  "unknown": ["retain": 123]] as [String: Any]]
}

private func plist(_ rows: [Any]) throws -> Data {
    try PropertyListSerialization.data(fromPropertyList: rows, format: .binary, options: 0)
}

@MainActor
private final class MemoryStore {
    var data: Data
    var pending = Set<String>()
    var writes = 0
    var reads = 0
    var events = [String]()
    var changeOnRead: [Int: Data] = [:]
    var unavailable = false
    var blockJournal = false
    var blockWrite = false
    var failAfterWrite = false
    init(_ data: Data) { self.data = data }
    func make() -> MenuSwitches {
        MenuSwitches(previous: pending, read: {
            self.reads += 1
            if self.unavailable { throw SwitchError.unavailable }
            if let new = self.changeOnRead[self.reads] { self.data = new }
            return self.data
        }, write: {
            if self.blockWrite { throw SwitchError.save }
            self.events.append("write")
            self.data = $0
            self.writes += 1
            if self.failAfterWrite { throw SwitchError.save }
        }, record: {
            if self.blockJournal { throw SwitchError.recovery }
            self.events.append($0.isEmpty ? "clear" : "save")
            self.pending = $0
        })
    }
}

@main
@MainActor
struct Tests {
    static var count = 0
    private static func check(_ ok: @autoclosure () throws -> Bool, line: Int = #line) rethrows {
        let success = try ok()
        precondition(success, "Test failed on line \(line)")
        count += 1
    }
    private static func rejects(_ action: () throws -> Void, line: Int = #line) {
        do { try action(); preconditionFailure("Expected refusal on line \(line)") }
        catch { count += 1 }
    }

    // Exercise both generations of bookmark using a private disposable file.
    // No system preferences or system files are touched by these tests.
    private static func checkFileAccess() throws {
        let fm = FileManager.default
        // NSURL can spell /private/var as /var. Use the physical path so
        // the test exercises the same no-symlinks rule as the real file.
        guard let raw = realpath(fm.temporaryDirectory.path, nil) else { throw CocoaError(.fileNoSuchFile) }
        defer { free(raw) }
        let folder = URL(fileURLWithPath: String(cString: raw), isDirectory: true)
            .appendingPathComponent("TuckScope-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: folder) }
        let file = folder.appendingPathComponent("file", isDirectory: false)
        let other = folder.appendingPathComponent("other", isDirectory: false)
        let link = folder.appendingPathComponent("link", isDirectory: false)
        try Data([1]).write(to: file)
        try Data([2]).write(to: other)
        try fm.createSymbolicLink(at: link, withDestinationURL: file)
        check(!MenuFileLease.matches(URL(string: "file://remote.invalid" + file.path)!, file: file))
        check(MenuFileLease(file, file: other, selected: true, needsSave: true) == nil)
        check(MenuFileLease(link, file: link, selected: true, needsSave: true) == nil)
        check(MenuFileLease(folder, file: folder, selected: true, needsSave: true) == nil)
        check(MenuFileLease.resolve(Data([1]), scoped: true, file: file) == nil)
        let legacy = try file.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        check(MenuFileLease.resolve(legacy, scoped: false, file: other) == nil)
        var held = MenuFileLease.resolve(legacy, scoped: false, file: file)
        check(held?.needsSave == true)
        guard let durable = held?.renew() else { preconditionFailure("Cannot migrate an approved file") }
        check(held?.needsSave == false && held?.renew() == nil)
        held = nil
        check(MenuFileLease.resolve(durable, scoped: true, file: other) == nil)
        held = MenuFileLease.resolve(durable, scoped: true, file: file)
        check(held?.needsSave == false)
        held = nil
        // Preferences may atomically replace the file between launches.
        try Data([3]).write(to: file, options: .atomic)
        held = MenuFileLease.resolve(durable, scoped: true, file: file)
        check(held != nil)
        if held?.needsSave == true { check(held?.renew() != nil) }
        held = nil
        try fm.removeItem(at: file)
        check(MenuFileLease.resolve(durable, scoped: true, file: file) == nil)
    }

    private static func checkLayout() throws {
        let a = "org.test.a", b = "org.test.b", dot = "com.openai.sky.app"
        let anchor = "status:Tuck::tuck.chevron", target = "status:\(a)::Item-0"
        let helper = "status:\(b).tray::Item-0", neighbour = "status:\(dot)::Item-0"
        let system = "module:com.apple.controlcenter", inactive = "status:org.absent::other"
        let table: MenuOrder.Table = [target: 514, helper: 479, neighbour: 380, anchor: 351, system: 213, inactive: 570]
        let ids: [Set<String>] = [[a], [b, b+".tray"]]
        let changes = try MenuOrder.changes(in: table, targets: ids)
        check(Set(changes.keys) == [target,helper])
        let updated = try MenuOrder.edit(table,changes,restoring:false)
        check(updated[helper]!.doubleValue > 351 && updated[target]!.doubleValue < 380)
        check(updated[helper]!.doubleValue < updated[target]!.doubleValue)
        check([system, neighbour, inactive, anchor].allSatisfy { updated[$0] == table[$0] })
        try check(MenuOrder.changes(in: updated, targets: ids).isEmpty)
        try check(MenuOrder.edit(updated,changes,restoring:true) == table)
        var manual = updated
        manual[target] = 712
        let rollback = try MenuOrder.edit(manual,changes,restoring:true)
        check(rollback[target] == 712 && rollback[helper] == table[helper])
        rejects { _ = try MenuOrder.changes(in: table, targets: [[Plan.own]]) }
        rejects { _ = try MenuOrder.changes(in: table, targets: [[a], [a]]) }
        rejects { _ = try MenuOrder.changes(in: table, targets: [["missing"]]) }
        rejects { _ = try MenuOrder.changes(in: table.filter { $0.key != anchor }, targets: ids) }
        rejects { _ = try MenuOrder.edit(table,[system:[213,500]],restoring:false) }
        rejects { _ = try MenuOrder.edit(table,[target:[111,500]],restoring:false) }
        rejects { _ = try MenuOrder.edit(table,[target:[111]],restoring:true) }
        rejects { _ = try MenuOrder.validate([target: NSNumber(value: Double.nan)]) }
        rejects { _ = try MenuOrder.validate([target: NSNumber(value: true)]) }
        check(MenuOrder.owner("status:com.test.app::/private/file") == nil)
        check(MenuOrder.owner("module:Status") == nil && MenuOrder.owner("status:::") == nil)
        var current = table
        var journal = MenuOrder.Edits()
        var writes = 0
        var block = true
        func instance() -> MenuArrangement {
            MenuArrangement(pending: journal, read: { current }, write: { next in
                guard !journal.isEmpty else { throw MenuOrder.Failure.storage }
                current = next
                writes += 1
            }, record: {
                if block { throw MenuOrder.Failure.storage }
                journal = $0
            })
        }
        rejects { try instance().arrange(ids) }
        check(writes == 0 && journal.isEmpty)
        block = false
        try instance().arrange(ids)
        check(writes == 1 && current == updated && journal == changes)
        try instance().rollback()
        check(writes == 2 && current == table && journal.isEmpty)
        let successful = instance()
        try successful.arrange(ids)
        try successful.finish()
        try successful.arrange(ids)
        check(current == updated && journal.isEmpty && writes == 3)
        var reads = 0
        let raced = MenuArrangement(pending: [:], read: {
            reads += 1
            return reads <= 2 ? table : manual
        }, write: { _ in writes += 1 }, record: { journal = $0 })
        rejects { try raced.arrange(ids) }
        check(!raced.needsRecovery && journal.isEmpty && writes == 3)
        let barFrame = CGRect(x: 0, y: 0, width: 1710, height: 38)
        func cell(_ id: String?, _ x: CGFloat, _ width: CGFloat, _ arrow: Bool = false) -> MenuBand.Slot {
            .init(frame:CGRect(x:x,y:0,width:width,height:38),id:id,overflow:arrow)
        }
        let cells = [cell(dot,1230,44), cell(a,1274,36), cell(b,1310,38), cell(Plan.own,1348,25)]
        let expanded = MenuBand(frame:barFrame,slots:cells.reversed())
        let rect = expanded.group(revealed:[a,b])
        check(rect?.besideTuck == true && rect?.overlaps == false)
        check(rect!.frame.contains(CGPoint(x: cells[1].frame.midX, y: 19)) && rect!.frame.contains(CGPoint(x: cells[2].frame.midX, y: 19)))
        check(!rect!.frame.intersects(cells[0].frame) && !rect!.frame.intersects(cells[3].frame))
        check(expanded.group(revealed: []) == nil && expanded.group(revealed: [a,"unknown"]) == nil)
        for k in 1..<16 {
            let fraction = CGFloat(k) / 16
            let scaled = cells.map { cell($0.id,$0.frame.minX+fraction,$0.frame.width) }
            let band = MenuBand(frame:barFrame,slots:scaled)
            let frame = band.group(revealed:[a,b])!.frame.integral
            check(!frame.intersects(scaled[0].frame) && !frame.intersects(scaled[3].frame))
            check(frame.contains(CGPoint(x:scaled[1].frame.midX,y:19)) &&
                  frame.contains(CGPoint(x:scaled[2].frame.midX,y:19)))
        }
        let split = MenuBand(frame:barFrame,slots:[cell(a,1200,30),cells[0],cells[2],cells[3]])
        check(split.group(revealed:[a,b]) == nil)
        let blocked = MenuBand(frame:barFrame,slots:cells+[cell(nil,1290,18,true)])
        check(blocked.needsOverflow([a,b]) && !blocked.needsOverflow([]))
        check(!expanded.needsOverflow([a,b]))
        check(MenuBand(frame:barFrame, slots:[cell(a,1274,40),cell(b,1275,39),cells[3]]).group(revealed:[a,b])?.overlaps == true)
        // A narrow display folds the neighbour first, then makes room
        // on explicit reveal. The fixed anchor must stay outside the glass.
        let owners = (0..<7).map { "org.example.icon\($0)" }
        let keys = owners.map { "status:\($0)::Item-0" }
        let other = "status:org.example.other::Item-0"
        var seven: MenuOrder.Table = [anchor:261, neighbour:286, system:210, other:264]
        for (i,key) in keys.enumerated() { seven[key] = NSNumber(value: 490 - 23 * i) }
        let targets = owners.map { Set([$0]) }
        let moves = try MenuOrder.changes(in: seven, targets: targets)
        check(Set(keys) == Set(moves.keys))
        let ordered = try MenuOrder.edit(seven, moves, restoring: false)
        check([anchor,neighbour,system,other].allSatisfy { seven[$0] == ordered[$0] })
        let positions = keys.compactMap { ordered[$0]?.doubleValue }
        check(positions == positions.sorted(by: >) && positions.allSatisfy { 261 < $0 && $0 < 264 })
        try check(MenuOrder.changes(in: ordered, targets: targets).isEmpty)
        try check(MenuOrder.edit(ordered,moves,restoring:true) == seven)
        let xs: [CGFloat] = [1069,1107,1139,1185,1217,1258,1296,1348]
        let slots = owners.indices.map { cell(owners[$0], xs[$0], xs[$0+1] - xs[$0]) }
        let folded = MenuBand(frame:barFrame,slots:slots + [cell(dot,1017,44),cell(nil,1044,18,true),cells[3]])
        check(folded.needsOverflow(Set(owners)))
        let moved = MenuBand(frame:barFrame,slots:slots + [cell(dot,993,44),cells[3]])
        check(!moved.needsOverflow(Set(owners)))
        let together = moved.group(revealed:Set(owners))
        check(together?.besideTuck == true && together?.overlaps == false)
        check(together?.frame == CGRect(x:1069.5,y:6,width:278,height:26))
        check(slots.allSatisfy{ together!.frame.contains(CGPoint(x:$0.frame.midX,y:19)) })
        check(!together!.frame.intersects(cell(dot,993,44).frame) && !together!.frame.intersects(cells[3].frame))
        check(moved.group(revealed:Set(owners).subtracting([owners[3]])) == nil)
        let screen = CGRect(x:0,y:0,width:1710,height:1112)
        let notch = CGRect(x:750,y:1074,width:209,height:38)
        let normalized = MenuBand.displayFrame(together!.frame,top:1112,screen:screen,notch:notch)
        check(normalized == CGRect(x:1069,y:1080,width:279,height:26))
        check(normalized == MenuBand.displayFrame(together!.frame.integral,top:1112,screen:screen,notch:notch))
        check(MenuBand.displayFrame(together!.frame,top:1112,screen:screen,
                                    notch:CGRect(x:1068,y:1074,width:1.25,height:38)) == nil)
        let local = MenuBand.displayFrame(rect!.frame,top:1112,screen:screen,notch:notch)
        check(local?.minY == 1080 && local?.midY == 1093)
        check(MenuBand.displayFrame(rect!.frame.offsetBy(dx:-400,dy:0),top:1112,screen:screen,notch:notch) == nil)
        let second = CGRect(x:-1710,y:250,width:1710,height:1112)
        let dual = MenuBand.displayFrame(rect!.frame.offsetBy(dx:-1710,dy:-250),top:1112,screen:second,notch:nil)
        check(dual?.minY == 1330 && dual!.minX < 0)
        check(MenuBand.displayFrame(rect!.frame,top:1112,screen:second,notch:nil) == nil)
        check(MenuBand.displayFrame(rect!.frame.offsetBy(dx:0,dy:100),top:1112,screen:screen,notch:nil) == nil)
        check(MenuAccess.layoutFile.path != MenuAccess.file.path)
        check(!MenuFileLease.matches(MenuAccess.file,file:MenuAccess.layoutFile))
        check(!MenuFileLease.matches(MenuAccess.layoutFile,file:MenuAccess.file))
    }

    private static func checkAutoLayout() {
        let screen = CGRect(x:0,y:0,width:1710,height:1112)
        let header = CGRect(x:0,y:0,width:1710,height:38)
        let notch = CGRect(x:751,y:0,width:208,height:38)
        let dot = "org.test.Chat"
        let active = CGRect(x:712,y:0,width:286,height:38)
        let live = BarSpace(screen:screen,menuHeight:38,notch:notch,live:[active],running:true)
        let idle = BarSpace(screen:screen,menuHeight:38,notch:notch,live:[],running:false)
        let bigger = BarSpace(screen:screen,menuHeight:38,notch:notch,
                             live:[active.insetBy(dx:-74,dy:0)],running:true)
        let popover = BarSpace(screen:screen,menuHeight:38,notch:notch,
                              live:[CGRect(x:470,y:0,width:770,height:670)],running:true)
        func seat(_ id:String?, _ x:CGFloat, _ w:CGFloat) -> MenuBand.Slot {
            .init(frame:CGRect(x:x,y:0,width:w,height:38),id:id)
        }
        let base = seat(Plan.own,1304,25)
        let outside = seat(dot,1329,44)
        let status = seat(nil,1247,49)
        let collapsed = MenuBand(frame:header,slots:[status,base,outside])
        check(live.exclusion!.maxX == 1084 && live.exclusion == bigger.exclusion)
        check(live.available(in:collapsed) == 163 && idle.available(in:collapsed) == 276)
        check(popover.available(in:collapsed) == 0)
        let placedLeft = MenuBand(frame:header,slots:[seat(Plan.own,1348,25),seat(dot,1304,44),status])
        check(live.available(in:placedLeft) == 163)
        check(placedLeft.itemsAroundTuck(excluding:[]).left == [dot])
        check(collapsed.itemsAroundTuck(excluding:[]).right == [dot])
        check(collapsed.itemsAroundTuck(excluding:[dot]).right.isEmpty)
        let layout = StripLayout(room:163,before:0,count:7,after:1)!
        check(layout.columns == 5 && layout.width == 162 && layout.stride == 26)
        check(layout.start == 52 && layout.maxOffset == 78)
        check(layout.next(layout.start,by:1)==layout.maxOffset)
        check(layout.wheel(layout.start,dx:0,dy:2,precise:false) == 26)
        check(layout.wheel(layout.start,dx:-12,dy:1,precise:true) == 64)
        check(layout.wheel(layout.start,dx:14,dy:-2,precise:true) == 38)
        check(layout.wheel(layout.start,dx:0,dy:-500,precise:true)==layout.maxOffset)
        check(layout.clamp(.nan) == layout.start && layout.clamp(-200) == 0)
        let enlarged = MenuBand(frame:header,slots:[seat(nil,1085,49),seat(Plan.own,1142,187),outside])
        let frame = enlarged.inlineFrame(before:base.frame,width:layout.width,space:live)
        check(frame == CGRect(x:1142,y:5,width:162,height:28))
        check(frame!.maxX == base.frame.minX && !frame!.intersects(active))
        check(enlarged.inlineFrame(before:base.frame,width:layout.width,space:popover) == nil)
        let unsafe = MenuBand(frame:header,slots:enlarged.slots+[seat(nil,1200,38)])
        check(unsafe.inlineFrame(before:base.frame,width:layout.width,space:live) == nil)
        check(collapsed.inlineFrame(before:base.frame,width:layout.width,space:live) == nil)
        // While expanding, AppKit can report the widened button at the
        // previous origin for one or more frames. Its marker stays invisible.
        let original = placedLeft.anchor!
        for x: CGFloat in [1348,1294,1216,1188] {
            let moving = MenuBand(frame:header,slots:[seat(Plan.own,x,187)])
            check(moving.inlineFrame(before:original,width:layout.width,space:live) == nil)
        }
        let ready = MenuBand(frame:header,slots:[seat(nil,1085,49),seat(dot,1142,44),seat(Plan.own,1186,187)])
        check(ready.inlineFrame(before:original,width:layout.width,space:live) == CGRect(x:1186,y:5,width:162,height:28))
        // Position reports arrive before the old neighbours finish moving.
        func sample(_ band: MenuBand) -> StripPlacement? {
            StripPlacement(band:band,before:original,width:layout.width,space:live)
        }
        let clear = sample(ready)!
        check(clear.leftEdge == 1186 && clear.rightEdge == nil)
        var gate = StripConfirmation()
        check(!gate.accepts([clear]))
        check(!gate.accepts(nil))
        check(!gate.accepts([clear]))
        let neighbour = MenuBand(frame:header,slots:[seat(dot,1132,44),seat(Plan.own,1186,187)])
        check(!gate.accepts([sample(neighbour)!]))
        check(!gate.accepts([clear]))
        check(gate.accepts([clear]))
        check(!gate.accepts([]))
        check(!gate.accepts([]))
        check(!gate.accepts([clear,clear]))
        check(!gate.accepts([clear,sample(neighbour)!]))
        check(gate.accepts([clear,sample(neighbour)!]))
        // Reject an old icon anywhere under the row or the tail handle.
        for x in 1185...1372 {
            let occupied = MenuBand(frame:header,slots:[seat(Plan.own,1186,187),seat(dot,CGFloat(x),25)])
            check(sample(occupied) == nil)
        }
        let r = MenuBand(frame:header,slots:[seat(Plan.own,1186,187),seat(nil,1373,40)])
        check(sample(r)?.rightEdge == 1373)
        check(!gate.accepts([sample(r)!]))
        check(!gate.accepts([clear]))
        check(gate.accepts([clear]))
        check(live.under(base.frame,width:260,height:34)!.minX >= 1084)
        check(live.under(base.frame,width:900,height:34) == nil)
        check(StripLayout(room:50,before:0,count:7,after:0) == nil)
        check(StripLayout(room:160,before:1,count:0,after:1) == nil)
        check(StripLayout(room:.infinity,before:1,count:3,after:1) == nil)
        let wide = BarSpace(screen:CGRect(x:-2540,y:228,width:2540,height:1440),menuHeight:24,
                            notch:nil,live:[active],running:true)
        let wideBand = MenuBand(frame:CGRect(x:-2540,y:228,width:2540,height:24),
            slots:[.init(frame:CGRect(x:-420,y:228,width:24,height:24),id:Plan.own)])
        check(wide.available(in:wideBand) > 1800 && wide.exclusion == nil)
        check(wide.available(in:collapsed)==0)
        // Moving the handle across arbitrary outside icons must not alter
        // their order or the space available for the leading expansion.
        for before in 0...12 {
            let right = 12-before
            let all = (0..<12).map {"org.test.\($0)"}
            var cells = all.indices.map { i in seat(all[i],1100+CGFloat(i)*32+(i<before ? 0:25),32) }
            cells.append(seat(Plan.own,1100+CGFloat(before)*32,25))
            let b = MenuBand(frame:header,slots:cells.reversed())
            let sides = b.itemsAroundTuck(excluding:[])
            check(sides.left+sides.right == all && sides.left.count == before && sides.right.count == right)
            check(live.available(in:b) == 16)
            for room: CGFloat in [58,83,98,160,162,215,285,420] {
                for count in [1,3,7,13,29] {
                    let view = StripLayout(room:room,before:before,count:count,after:right)!
                    check(view.width <= room && view.columns > 0 && view.columns <= count)
                    check(view.start >= view.selectionX && view.start + CGFloat(view.columns)*view.stride <= view.selectionX + view.selectionWidth)
                    check(view.next(view.start,by:-128) == 0 && view.next(view.start,by:128) == view.maxOffset)
                    var visited = Set<Int>()
                    for i in 0...(view.total-view.columns) {visited.formUnion(i..<(i+view.columns))}
                    check(visited == Set(0..<view.total))
                }
            }
        }
    }

    private static func checkGlass() {
        check(GlassFrost.standard.percent == 35)
        check(GlassFrost(-110).percent == 0 && GlassFrost(108).percent == 100)
        check(GlassFrost(.nan) == .standard && GlassFrost(.infinity) == .standard)
        check(GlassFrost(34.5) == .standard && GlassFrost(34.4).percent == 34)
        check(GlassFrost(0).bandTint < 0.05 && GlassFrost(100).bandTint <= 0.20)
        check(GlassFrost(0).shelfTint < 0.10 && GlassFrost(100).shelfTint >= 0.75)
        for percent in 1...100 {
            let previous = GlassFrost(Double(percent - 1))
            let next = GlassFrost(Double(percent))
            check(next.percent == percent && next.materialOpacity > previous.materialOpacity && next.materialOpacity <= 1)
            check(next.shelfTint > previous.shelfTint && next.bandTint > previous.bandTint)
        }
    }

    @MainActor static func main() throws {
        checkGlass()
        checkAutoLayout()
        try checkLayout()
        try checkFileAccess()
        let a = "org.test.One", helper = "org.test.One.helper", b = "org.test.Two", off = "org.test.Off"
        let system = "com.apple.controlcenter", focus = "com.apple.menuextra.focusmode"
        let extra: [String: Any] = ["adhocBinary": ["_0": ["relative": "file:///unknown"]]]
        let row: [String: Any] = ["location": extra, "isAllowed": true, "menuItemLocations": [extra]]
        let base = item(a, true, [helper]) + item(b, true) + item(off, false)
        let rows = base + item(system, true) + item(focus, true) + item(Plan.own, true) + [extra, row]
        let data = try plist(rows)
        let table = try MenuTable(data)
        check(table.owner(of: helper) == a && table.owner(of: a) == a)
        check(table.owner(of: system) == nil && table.owner(of: Plan.own) == nil)
        check(table.owner(of: focus) == nil && table.owner(of: "unknown") == nil)
        check(!Plan.eligible("COM.APPLE.test") && !Plan.eligible("") && !Plan.eligible("/tmp/file"))
        rejects { _ = try table.edit(hiding: [system], restoring: []) }
        rejects { _ = try table.edit(hiding: [a], restoring: [a]) }
        rejects { _ = try MenuTable(plist(rows + [location(a)])) }
        rejects { _ = try MenuTable(plist(rows + item(a, false))) }
        rejects { _ = try MenuTable(Data("hello".utf8)) }
        rejects { _ = try MenuTable(plist([location(a), ["location": location(b), "menuItemLocations": [], "isAllowed": true] as [String: Any]])) }
        rejects { _ = try MenuTable(plist([location(a), ["location": location(a), "menuItemLocations": [], "isAllowed": 1] as [String: Any]])) }
        let mixed = try MenuTable(plist(item(a, true, [system])))
        check(mixed.owner(of: a) == nil)
        let ambiguous = try MenuTable(plist(item(a, true, [helper]) + item(b, true, [helper])))
        check(ambiguous.owner(of: helper) == nil && ambiguous.owner(of: a) == nil)
        let saved = Plan.Catalog(names: ["One", "One Helper", "Old", "Off"], pins: ["One Helper":helper, "Old":"old.app"],
                                 known: [helper:"One Helper",b:"Two",off:"Off",system:"Apple"], table: table, owned: [])
        check(saved.saved == ["One","Old","Off"] && saved.entries.keys.sorted() == ["One","Two"])
        check(saved.pins == ["One": helper, "Old": "old.app"] && saved.entries["One"]?.owner == a)
        let same = Plan.Catalog(names: ["One"], pins: [:], known: [helper:"One", b:"One"], table: table, owned: [])
        check(same.entries["One"] == nil && same.pins.isEmpty)
        let pinned = Plan.Catalog(names: ["One"], pins: ["One": helper], known: [b:"One"], table: table, owned: [])
        check(pinned.pins["One"] == helper && pinned.entries["One"] == nil)

        let store = MemoryStore(data)
        let engine = store.make()
        let first = try engine.apply([a, off, Plan.own, focus, system, "unknown"])
        check(engine.owned == [a] && store.pending == [a] && store.events == ["save","write"])
        check(first.allowed[a] == false && first.allowed[b] == true && first.allowed[off] == false)
        check(first.allowed[focus] == true && first.allowed[system] == true && first.allowed[Plan.own] == true)
        let raw = try PropertyListSerialization.propertyList(from: store.data, format: nil) as! [Any]
        check(((raw[1] as? [String: Any])?["unknown"] as? [String: Int])?["retain"] == 123)
        check((Array(raw.dropFirst(2)) as NSArray).isEqual(to: Array(rows.dropFirst(2))))
        try engine.apply([a, off])
        check(store.writes == 1)
        let two = try engine.apply([a, b])
        check(two.allowed[b] == false && engine.owned == [a,b])
        let one = try engine.apply([b])
        check(one.allowed[a] == true && one.allowed[b] == false && engine.owned == [b])
        let restart = store.make()
        let restored = try restart.apply([])
        check(restored.allowed == table.allowed && store.pending.isEmpty && store.events.last == "clear")
        check(store.writes == 4)
        try restart.apply([])
        check(store.writes == 4)

        let race = MemoryStore(data)
        race.changeOnRead[3] = try plist(item(a,true,[helper]) + item(b,false))
        let later = try race.make().apply([a,b])
        check(later.allowed[b] == false && race.pending == [a])
        let interrupted = MemoryStore(data)
        interrupted.blockJournal = true
        rejects { try interrupted.make().apply([a]) }
        check(interrupted.writes == 0 && interrupted.pending.isEmpty)
        interrupted.blockJournal = false
        interrupted.blockWrite = true
        rejects { try interrupted.make().apply([a]) }
        check(interrupted.pending == [a] && interrupted.writes == 0)
        interrupted.blockWrite = false
        try interrupted.make().apply([])
        check(interrupted.pending.isEmpty && interrupted.writes == 0)
        interrupted.failAfterWrite = true
        rejects { try interrupted.make().apply([a]) }
        check(interrupted.pending == [a] && interrupted.writes == 1)
        interrupted.failAfterWrite = false
        let recovered = try interrupted.make().apply([])
        check(recovered.allowed == table.allowed && interrupted.pending.isEmpty)
        // A failed read must never erase the journal or cause blind writes.
        let login = MemoryStore(data)
        try login.make().apply([a,b])
        login.unavailable = true
        let restarted = login.make()
        var backoff = AccessRetry()
        check(backoff.delay(remembered: false) == nil)
        for delay in [1200,3500,8000,16000] {
            rejects { try restarted.apply([]) }
            check(backoff.delay(remembered: true) == delay)
            check(login.pending == [a,b] && login.writes == 1)
        }
        check(backoff.delay(remembered: true) == nil && backoff.delay(remembered: true) == nil)
        check(Connection.access.retryOnWake(remembered: true))
        check(!Connection.access.retryOnWake(remembered: false))
        check(!Connection.ready.retryOnWake(remembered: true))
        check(!Connection.permission.retryOnWake(remembered: true))
        check(!Connection.incompatible.retryOnWake(remembered: true))
        login.unavailable = false
        let recoveredAfterLogin = try restarted.apply([])
        check(login.pending.isEmpty && recoveredAfterLogin.allowed == table.allowed)
        let again = try restarted.apply([a,b])
        check(login.pending == [a,b] && again.allowed[off] == false && again.allowed[system] == true)
        let broken = MemoryStore(Data())
        rejects { try broken.make().apply([a]) }
        check(broken.writes == 0 && broken.pending.isEmpty)

        check(ClickAction.resolve(floating: true, option: false) == .bar)
        check(ClickAction.resolve(floating: true, option: true) == .toggle)
        check(ClickAction.resolve(floating: false, option: false) == .toggle)
        check(ClickAction.resolve(floating: false, option: true) == .toggle)
        check(Connection.ready.action == nil && Connection.access.action != nil)
        // Keep the quick recheck separate from the finite menu budget.
        var lateUnlock = AccessRetry.menu
        check(lateUnlock.delay(remembered:false) == nil)
        for delay in [3500,8000,16000,32000] {check(lateUnlock.delay(remembered:true) == delay)}
        check(lateUnlock.delay(remembered:true) == nil && lateUnlock.delay(remembered:true) == nil)
        check(Connection.failed.retryOnWake(remembered:true))
        check(Connection.working.retryOnWake(remembered:true))
        check(!Connection.retry.retryOnWake(remembered:true))
        lateUnlock = .menu
        check(lateUnlock.delay(remembered:true) == 3500)
        check(backoff.delay(remembered:true) == nil)
        check(Plan.decide(nil, retry: true) == .retry)
        check(Plan.decide([:], retry: false) == .waitForEvent)
        check(Plan.decide([system:"Control Center"], retry: false) == .waitForEvent)
        check(Plan.decide([Plan.own:"Tuck"], retry: false) == .use)
        check(!Plan.eligible("COM.APPLE") && !Plan.eligible("com.champ.tuck.helper"))
        let unknownMember = ["location":location(a),"isAllowed":true,"menuItemLocations":[extra]] as [String:Any]
        let unknownTable = try MenuTable(plist([location(a),unknownMember]))
        check(unknownTable.owner(of:a) == nil)
        let conflict = MemoryStore(data)
        let other = try plist(item(a,true,[helper]) + item(b,false))
        conflict.changeOnRead = [2:other, 4:data, 6:other]
        rejects { try conflict.make().apply([a]) }
        check(conflict.pending.isEmpty && conflict.writes == 0)
        let external = MemoryStore(data)
        let app = external.make()
        try app.apply([a])
        external.data = data
        try app.apply([])
        check(external.writes == 1 && external.pending.isEmpty)
        let missing = MemoryStore(data)
        let user = missing.make()
        try user.apply([a])
        missing.data = try plist(item(b, false))
        try user.apply([])
        check(missing.writes == 1 && missing.pending.isEmpty)
        // Exercise every subset of eight apps, including restart while hidden.
        let ids = (0..<8).map { "example.app\($0)" }
        let fixture = try plist(ids.flatMap { item($0,true) } + item(off,false) + item(system,true) + item(Plan.own,true))
        let stress = MemoryStore(fixture)
        var instance = stress.make()
        for mask in 0..<256 {
            let chosen = Set(ids.enumerated().compactMap { (mask & (1 << $0.offset)) == 0 ? nil : $0.element })
            let applied = try instance.apply(chosen.union([off,system,Plan.own]))
            check(instance.owned == chosen && stress.pending == chosen)
            check(applied.allowed[off] == false && applied.allowed[system] == true && applied.allowed[Plan.own] == true)
            check(ids.allSatisfy { applied.allowed[$0] == !chosen.contains($0) })
            if mask % 13 == 0 { instance = stress.make() }
        }
        let final = try instance.apply([])
        check(ids.allSatisfy { final.allowed[$0] == true } && final.allowed[off] == false && stress.pending.isEmpty)
        var focusValue: Int?
        var pendingFocus: FocusIcon.Original?
        var writes = 0
        var reads = 0
        var blockFocusSave = false
        func makeFocus() -> FocusIcon {
            FocusIcon(original: pendingFocus, read: { reads += 1; return focusValue },
                      write: { writes += 1; focusValue = $0 }, record: {
                if blockFocusSave { throw FocusIcon.Failure.storage }
                pendingFocus = $0
            })
        }
        let untouched = makeFocus()
        try untouched.apply(hidden: false)
        check(reads == 0 && writes == 0)
        for original: Int? in [nil, 2, 18] {
            focusValue = original
            let icon = makeFocus()
            let start = writes
            try icon.apply(hidden: true)
            check(icon.ownsSwitch && pendingFocus != nil && focusValue == 8)
            try icon.apply(hidden: true)
            check(writes == start + 1)
            try makeFocus().apply(hidden: false)
            check(pendingFocus == nil && focusValue == original && writes == start + 2)
        }
        for existing in [8,24] {
            focusValue = existing
            let icon = makeFocus()
            let start = writes
            try icon.apply(hidden: true)
            try icon.apply(hidden: false)
            check(!icon.ownsSwitch && writes == start && focusValue == existing)
        }
        focusValue = 987
        rejects { try makeFocus().apply(hidden: true) }
        check(pendingFocus == nil && focusValue == 987)
        focusValue = 18
        try makeFocus().apply(hidden: true)
        focusValue = 2
        try makeFocus().apply(hidden: false)
        check(focusValue == 2 && pendingFocus == nil)
        blockFocusSave = true
        rejects { try makeFocus().apply(hidden: true) }
        check(focusValue == 2 && pendingFocus == nil)
        print("Passed \(count) checks with a simulated menu bar and temporary file.")
    }
}
