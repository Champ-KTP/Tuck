import Foundation

/// The system sorts larger trailing weights farther left. Insert only the
/// chosen items in the interval immediately left of the existing Tuck item.
/// No key is created for an unknown app or a system control.
enum MenuOrder {
    typealias Table = [String: NSNumber]
    typealias Edits = [String: [Double]]

    enum Failure: Error { case unavailable, format, incomplete, conflict, storage }
    static let key = "TrailingItemPreferredPositions"

    static func validate(_ table: Table) throws {
        guard !table.isEmpty, table.count <= 2048, table.values.allSatisfy({
            CFGetTypeID($0) == CFNumberGetTypeID() && $0.doubleValue.isFinite && abs($0.doubleValue) < 1e8
        }) else { throw Failure.format }
    }

    static func owner(_ key: String) -> String? {
        guard key.hasPrefix("status:"), let split = key.range(of: "::"),
              split.upperBound != key.endIndex, key.utf8.count <= 512,
              !key.contains("/"), !key.contains("\0") else { return nil }
        let token = String(key[..<split.lowerBound].dropFirst(7))
        guard !token.isEmpty, !token.contains(":") else { return nil }
        return token
    }

    static func changes(in table: Table, targets: [Set<String>]) throws -> Edits {
        try validate(table)
        guard !targets.isEmpty else { return [:] }
        let anchors = table.keys.filter {
            guard let owner = owner($0) else { return false }
            return (owner == Plan.own || owner == "Tuck") && $0.hasSuffix("::tuck.chevron")
        }
        guard anchors.count == 1, let anchorKey = anchors.first,
              let base = table[anchorKey]?.doubleValue else { throw Failure.incomplete }
        var matched = Set<String>()
        for names in targets {
            let keys = table.keys.filter { key in
                guard let name = owner(key), Plan.eligible(name), name != "Tuck" else { return false }
                return names.contains(name)
            }
            guard !keys.isEmpty, matched.isDisjoint(with: keys) else { throw Failure.incomplete }
            matched.formUnion(keys)
        }
        guard matched.count <= 64 else { throw Failure.incomplete }
        let others = table.filter { !matched.contains($0.key) && $0.key != anchorKey }
        let next = others.values.map(\.doubleValue).filter { $0 > base }.min()
            ?? (base + Double(matched.count + 1) * 32)
        let ordered = matched.sorted {
            let a = table[$0]!.doubleValue, b = table[$1]!.doubleValue
            return a == b ? $0 < $1 : a < b
        }
        let values = ordered.map { table[$0]!.doubleValue }
        if values.allSatisfy({ base < $0 && $0 < next }) && Set(values).count == values.count { return [:] }
        let step = (next - base) / Double(ordered.count + 1)
        guard step.isFinite, step > 0.001 else { throw Failure.incomplete }
        var result = Edits()
        for (index, name) in ordered.enumerated() {
            let position = base + step * Double(index + 1)
            guard base < position, position < next else { throw Failure.incomplete }
            if values[index] != position { result[name] = [values[index], position] }
        }
        return result
    }

    static func edit(_ original: Table, _ changes: Edits, restoring: Bool) throws -> Table {
        try validate(original)
        guard changes.count <= 64 else { throw Failure.format }
        var result = original
        for (key, pair) in changes {
            guard let token = owner(key), Plan.eligible(token), token != "Tuck",
                  pair.count == 2, pair.allSatisfy({ $0.isFinite && abs($0) < 1e8 }) else { throw Failure.format }
            let from = restoring ? 1 : 0
            guard original[key]?.doubleValue == pair[from] else {
                if restoring { continue }     // Preserve someone else's later edit.
                throw Failure.conflict
            }
            result[key] = NSNumber(value: pair[1 - from])
        }
        return result
    }
}

/// Opt-in, scoped to the order key of the single chosen file. A short
/// journal survives an interrupted move until the actual layout verifies.
@MainActor
final class MenuArrangement {
    typealias Table = MenuOrder.Table
    typealias Edits = MenuOrder.Edits
    private let read: () throws -> Table
    private let write: (Table) throws -> Void
    private let record: (Edits) throws -> Void
    private var pending: Edits
    var needsRecovery: Bool { !pending.isEmpty }

    init(pending: Edits, read: @escaping () throws -> Table, write: @escaping (Table) throws -> Void,
         record: @escaping (Edits) throws -> Void) {
        self.pending = pending
        self.read = read
        self.write = write
        self.record = record
    }

    static func live() -> MenuArrangement {
        let key = MenuOrder.key as CFString
        let domain = MenuAccess.layoutFile.deletingPathExtension().path as CFString
        let defaults = UserDefaults.standard
        let journal = "perApp.pendingLayout"
        func sync() throws {
            guard CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) else {
                throw MenuOrder.Failure.unavailable
            }
        }
        return MenuArrangement(pending: defaults.dictionary(forKey: journal) as? Edits ?? [:], read: {
            try sync()
            guard let value = CFPreferencesCopyValue(key, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
                else { throw MenuOrder.Failure.unavailable }
            guard let table = value as? Table else { throw MenuOrder.Failure.format }
            try MenuOrder.validate(table)
            return table
        }, write: { table in
            CFPreferencesSetValue(key, table as CFDictionary, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
            try sync()
        }, record: { edits in
            if edits.isEmpty { defaults.removeObject(forKey: journal) }
            else { defaults.set(edits, forKey: journal) }
            guard defaults.synchronize() else { throw MenuOrder.Failure.storage }
        })
    }

    func inspect() throws -> Table { try read() }

    func arrange(_ targets: [Set<String>]) throws {
        guard !needsRecovery else { throw MenuOrder.Failure.conflict }
        let original = try read()
        let changes = try MenuOrder.changes(in: original, targets: targets)
        guard !changes.isEmpty else { return }
        let updated = try MenuOrder.edit(original, changes, restoring: false)
        guard try read() == original else { throw MenuOrder.Failure.conflict }
        try record(changes)
        pending = changes
        guard try read() == original else { try finish(); throw MenuOrder.Failure.conflict }
        try write(updated)
        let actual = try read()
        guard changes.allSatisfy({ actual[$0.key] == updated[$0.key] }) else { throw MenuOrder.Failure.storage }
    }

    func finish() throws {
        guard needsRecovery else { return }
        try record([:])
        pending = [:]
    }

    func rollback() throws {
        guard needsRecovery else { return }
        let current = try read()
        let updated = try MenuOrder.edit(current, pending, restoring: true)
        if current != updated {
            guard try read() == current else { throw MenuOrder.Failure.conflict }
            try write(updated)
            let actual = try read()
            guard pending.keys.allSatisfy({ actual[$0] == updated[$0] }) else { throw MenuOrder.Failure.storage }
        }
        try finish()
    }
}
