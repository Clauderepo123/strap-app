import Foundation
import Security

// How the app hands today's three numbers to the home screen widget. Used by both, so keep it free of
// anything else. The app is installed with sideloading tools that rename or drop the shared folder (App
// Group), so this looks up what the installed copy was really given, and keeps a second copy in the keychain.
struct WidgetNumbers: Codable, Equatable {
    var day: String          // the day they're for, yyyy-MM-dd
    var sleep: String        // "55", "–" when there's nothing yet
    var recovery: String
    var strain: String
    var at: Double           // when they were written

    func same(as o: WidgetNumbers?) -> Bool {
        guard let o = o else { return false }
        return day == o.day && sleep == o.sleep && recovery == o.recovery && strain == o.strain
    }

    static func dayKey(_ d: Date) -> String {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: d)
    }
}

enum WidgetShare {
    static let baseGroup = "group.com.personal.straphr"
    private static let fileName = "wake-widget.json"
    private static let service = "wake-widget"

    // What the installed copy was signed with.
    static func profile() -> [String: Any] {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let d = try? Data(contentsOf: url) else { return [:] }
        return entitlements(inProfile: d)
    }

    static func entitlements(inProfile d: Data) -> [String: Any] {
        guard let a = d.range(of: Data("<?xml".utf8)),
              let b = d.range(of: Data("</plist>".utf8), in: a.lowerBound..<d.endIndex),
              let p = try? PropertyListSerialization.propertyList(from: d.subdata(in: a.lowerBound..<b.upperBound), options: [], format: nil) as? [String: Any]
        else { return [:] }
        return p["Entitlements"] as? [String: Any] ?? [:]
    }

    // Names the shared folder may have: the one we asked for, and what sideloading tools turn it into.
    static func groups(_ ent: [String: Any], info: [String: Any]) -> [String] {
        var out = [baseGroup]
        let given = (ent["com.apple.security.application-groups"] as? [String] ?? []) + (info["ALTAppGroups"] as? [String] ?? [])
        out += given.filter { $0.hasPrefix(baseGroup) }.sorted()
        if let team = ent["com.apple.developer.team-identifier"] as? String { out += ["\(baseGroup).\(team)", "group.\(team).com.personal.straphr"] }
        out += given.filter { !$0.hasPrefix(baseGroup) }.sorted()
        var seen = Set<String>()
        return out.filter { seen.insert($0).inserted }
    }

    private static func folders() -> [URL] {
        groups(profile(), info: Bundle.main.infoDictionary ?? [:])
            .compactMap { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0) }
    }

    private static func keychainGroups() -> [String] {
        let ent = profile()
        var out = ent["keychain-access-groups"] as? [String] ?? []
        if let team = ent["com.apple.developer.team-identifier"] as? String { out += ["\(team).*", "\(team).com.personal.straphr"] }
        out += groups(ent, info: Bundle.main.infoDictionary ?? [:])
        var seen = Set<String>()
        return out.filter { seen.insert($0).inserted }
    }

    private static func query(_ group: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: "today", kSecAttrAccessGroup: group]
    }

    // Returns the ways that worked, for the app's log.
    @discardableResult
    static func write(_ n: WidgetNumbers) -> [String] {
        guard let d = try? JSONEncoder().encode(n) else { return [] }
        var ok: [String] = []
        for f in folders() {
            if (try? d.write(to: f.appendingPathComponent(fileName), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])) != nil { ok.append("shared folder") }
        }
        for g in keychainGroups() {
            let set: [CFString: Any] = [kSecValueData: d, kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
            var st = SecItemUpdate(query(g) as CFDictionary, set as CFDictionary)
            if st == errSecItemNotFound { st = SecItemAdd(query(g).merging(set) { $1 } as CFDictionary, nil) }
            if st == errSecSuccess { ok.append("keychain") }
        }
        return ok
    }

    static func read() -> WidgetNumbers? {
        var found: [Data] = folders().compactMap { try? Data(contentsOf: $0.appendingPathComponent(fileName)) }
        for g in keychainGroups() {
            var r: CFTypeRef?
            let q = query(g).merging([kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]) { $1 }
            if SecItemCopyMatching(q as CFDictionary, &r) == errSecSuccess, let d = r as? Data { found.append(d) }
        }
        return found.compactMap { try? JSONDecoder().decode(WidgetNumbers.self, from: $0) }.max { $0.at < $1.at }
    }
}
