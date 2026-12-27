import Foundation

enum SwitchError: Error {
    case unavailable, incompatible, conflict, save, recovery
}

/// Only the trackedApplications value is decoded. Keep unknown fields and rows
/// intact. A switch belongs to the owner app, which may have a helper in AX.
struct MenuTable {
    private typealias Object = [String: Any]
    private var raw: [Any]
    private var indexes = [String: Int]()
    private(set) var allowed = [String: Bool]()
    private var owners = [String: Set<String>]()
    private var members = [String: Set<String>]()
    private var protected = Set<String>()

    private static func bundleID(_ value: Any) -> String? {
        guard let loc = value as? Object, loc.count == 1,
              let bundle = loc["bundle"] as? Object, bundle.count == 1,
              let id = bundle["_0"] as? String, !id.isEmpty else { return nil }
        return id
    }

    init(_ data: Data) throws {
        guard data.count <= 4_194_304,
              let array = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [Any],
              array.count.isMultiple(of: 2) else { throw SwitchError.incompatible }
        raw = array
        for i in stride(from: 0, to: array.count, by: 2) {
            guard let key = array[i] as? NSDictionary, let value = array[i+1] as? Object,
                  let location = value["location"] as? NSDictionary, location.isEqual(key),
                  let refs = value["menuItemLocations"] as? [Any],
                  let state = value["isAllowed"] as? NSNumber,
                  CFGetTypeID(state) == CFBooleanGetTypeID() else { throw SwitchError.incompatible }
            guard let id = Self.bundleID(key) else { continue }
            guard indexes[id] == nil else { throw SwitchError.incompatible }
            indexes[id] = i+1
            allowed[id] = state.boolValue
            let bundled = refs.compactMap(Self.bundleID)
            let ids = Set(bundled).union([id])
            members[id] = ids
            for ref in ids { owners[ref, default: []].insert(id) }
            if refs.count != bundled.count || !ids.allSatisfy(Plan.eligible) { protected.insert(id) }
        }
    }

    func owner(of id: String) -> String? {
        guard let candidates = owners[id], candidates.count == 1,
              let owner = candidates.first, !protected.contains(owner),
              members[owner]?.allSatisfy({ owners[$0]?.count == 1 }) == true else { return nil }
        return owner
    }

    func edit(hiding: Set<String>, restoring: Set<String>) throws -> Data? {
        guard hiding.isDisjoint(with: restoring) else { throw SwitchError.conflict }
        var copy = raw
        var changed = false
        for id in hiding.union(restoring) {
            guard owner(of: id) == id, let index = indexes[id],
                  var value = copy[index] as? Object else { throw SwitchError.incompatible }
            let visible = restoring.contains(id)
            if allowed[id] == visible { continue }
            value["isAllowed"] = visible
            copy[index] = value
            changed = true
        }
        return changed ? try PropertyListSerialization.data(fromPropertyList: copy, format: .binary, options: 0) : nil
    }
}

@MainActor
final class MenuSwitches {
    private let read: () throws -> Data
    private let write: (Data) throws -> Void
    private let record: (Set<String>) throws -> Void
    private(set) var owned: Set<String>

    init(previous: Set<String>, read: @escaping () throws -> Data,
         write: @escaping (Data) throws -> Void, record: @escaping (Set<String>) throws -> Void) {
        owned = previous.filter(Plan.eligible)
        self.read = read
        self.write = write
        self.record = record
    }

    static func live() -> MenuSwitches {
        let key = "trackedApplications" as CFString
        let domain = MenuAccess.domain as CFString
        let recovery = "perApp.restore"
        let defaults = UserDefaults.standard
        func sync() throws {
            guard CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
                else { throw SwitchError.unavailable }
        }
        return MenuSwitches(previous: Set(defaults.stringArray(forKey: recovery) ?? []), read: {
            try sync()
            guard let data = CFPreferencesCopyValue(key, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? Data
                else { throw SwitchError.unavailable }
            return data
        }, write: { data in
            CFPreferencesSetValue(key, data as CFData, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
            try sync()
        }, record: { ids in
            if ids.isEmpty { defaults.removeObject(forKey: recovery) }
            else { defaults.set(ids.sorted(), forKey: recovery) }
            guard defaults.synchronize() else { throw SwitchError.recovery }
        })
    }

    func table() throws -> MenuTable { try MenuTable(read()) }

    private func remember(_ ids: Set<String>) throws {
        if ids == owned { return }
        try record(ids)
        owned = ids
    }

    /// Save the names of switches we actually own before changing anything.
    /// A disabled switch outside our recovery set belongs to the user.
    @discardableResult
    func apply(_ requested: Set<String>) throws -> MenuTable {
        for _ in 0..<3 {
            let original = try read()
            let table = try MenuTable(original)
            let keep = owned.filter { table.allowed[$0] == false }
            let desired = requested.filter { table.owner(of: $0) == $0 }
            let hide = desired.filter { table.allowed[$0] == true }
            let restore = keep.subtracting(desired)
            guard let next = try table.edit(hiding: hide, restoring: restore) else {
                try remember(keep)
                return table
            }
            guard try read() == original else { continue }
            try remember(keep.union(hide))
            guard try read() == original else {
                try remember(keep)
                continue
            }
            try write(next)
            let result = try self.table()
            guard hide.allSatisfy({ result.allowed[$0] == false }),
                  restore.allSatisfy({ result.allowed[$0] == true }) else { throw SwitchError.save }
            try remember(keep.subtracting(restore).union(hide))
            return result
        }
        throw SwitchError.conflict
    }
}
