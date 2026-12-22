// Core.swift: djay Pro's MIDI configuration files (.djayMidiMapping) without djay: read, write, back up, name, transfer.
// The rules are those of the command line `djaymap`. Nothing of djay's is in this repository: its menus and names
// are read at run time from the djay Pro installed on this Mac. Nothing is ever written inside an app bundle.
import Foundation

typealias Dict = [String: Any]

struct Refused: LocalizedError {
    let text: String
    init(_ t: String) { text = t }
    var errorDescription: String? { text }
}

enum Place {
    private static let env = ProcessInfo.processInfo.environment
    private static func url(_ key: String, _ standard: String) -> URL {
        URL(fileURLWithPath: ((env[key] ?? standard) as NSString).expandingTildeInPath)
    }
    static var djay = url("DJAYMAP_DJAY", "/Applications/djay Pro.app")
    static var resources: URL { djay.appendingPathComponent("Contents/Resources") }
    static var builtins: URL { resources.appendingPathComponent("MIDI Mappings") }
    static var user = url("DJAYMAP_DIR", "~/Music/djay/MIDI Mappings")
    /// False when a test has pointed the app at copies: djay and the app's own memory are then left out of it.
    static var isReal: Bool { user.path == (("~/Music/djay/MIDI Mappings" as NSString).expandingTildeInPath) }
    static var backups = url("DJAYMAP_BACKUPS", "~/Library/Application Support/djay Pro Settings Editor (Mantra)/Backups")
    /// djay's settings: a domain name, or the path of a plist (tests).
    static var settings = env["DJAYMAP_SETTINGS"] ?? "com.algoriddim.djay-iphone-free"
    static let ext = "djayMidiMapping"
    /// djay stores paths through its own container, where Data/Music is a link to ~/Music.
    static func asDjayStores(_ u: URL) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let box = home + "/Library/Containers/com.algoriddim.djay-iphone-free/Data/Music"
        let p = u.path
        return p.hasPrefix(home + "/Music/") && FileManager.default.fileExists(atPath: box) ? box + p.dropFirst((home + "/Music").count) : p
    }
}

func equal(_ a: Any?, _ b: Any?) -> Bool {
    switch (a, b) {
    case (nil, nil): return true
    case let (x?, y?): return (x as AnyObject).isEqual(y as AnyObject)
    default: return false
    }
}

@discardableResult
func shell(_ exe: String, _ args: [String]) -> (code: Int32, out: String) {
    let p = Process(), o = Pipe()
    p.executableURL = URL(fileURLWithPath: exe); p.arguments = args
    p.standardOutput = o; p.standardError = FileHandle.nullDevice
    do { try p.run() } catch { return (-1, "") }
    let d = o.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return (p.terminationStatus, String(decoding: d, as: UTF8.self).trimmingCharacters(in: .newlines))
}

// MARK: - a configuration on disk

struct Config: Hashable {
    let url: URL
    let builtin: Bool
    var name: String { url.deletingPathExtension().lastPathComponent }
    var shown: String { name + (builtin ? " (\(Names.label("midiConfigurationsBuiltInText", "built-in")))" : "") }
    static func user(_ name: String) -> Config {
        Config(url: Place.user.appendingPathComponent(name).appendingPathExtension(Place.ext), builtin: false)
    }
}

enum Files {
    static let contentKeys = ["controls", "disregardedControls", "outputs"]
    static let hardwareKeys = ["padConfiguration", "userInfo"]

    static func load(_ u: URL) throws -> Dict {
        guard let d = try PropertyListSerialization.propertyList(from: Data(contentsOf: u), format: nil) as? Dict else {
            throw Refused("\(u.lastPathComponent) is not a djay configuration")
        }
        return d
    }

    static func bytes(_ d: Dict) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: d, format: .xml, options: 0)
    }

    static func userConfigs() -> [Config] {
        let all = (try? FileManager.default.contentsOfDirectory(at: Place.user, includingPropertiesForKeys: nil)) ?? []
        return all.filter { $0.pathExtension == Place.ext && !$0.lastPathComponent.hasPrefix(".") }
            .map { Config(url: $0, builtin: false) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    struct Builtin { let config: Config; let ids: Set<Int>; let endpoints: Set<String> }

    /// Every built-in with its devices, from djay's own index (the 214 files themselves are not opened).
    static func builtins() -> [Builtin] {
        let index = Place.builtins.appendingPathComponent("index.plist")
        guard let d = try? Data(contentsOf: index),
              let list = try? PropertyListSerialization.propertyList(from: d, format: nil) as? [Dict] else { return [] }
        return list.compactMap { e in
            guard let n = e["name"] as? String else { return nil }
            let u = Place.builtins.appendingPathComponent(n).appendingPathExtension(Place.ext)
            guard FileManager.default.fileExists(atPath: u.path) else { return nil }
            return Builtin(config: Config(url: u, builtin: true), ids: Set(e["USBIDs"] as? [Int] ?? []),
                           endpoints: Set(e["endpointNames"] as? [String] ?? []))
        }
    }

    static func list(_ v: Any?) -> [Any] { v == nil ? [] : (v as? [Any] ?? [v!]) }
    static func ids(_ d: Dict) -> Set<Int> { Set(list(d["USBID"]).compactMap { $0 as? Int }) }
    static func endpoints(_ d: Dict) -> Set<String> { Set(list(d["endpointName"]).compactMap { $0 as? String }) }
    static func sameDevice(_ a: Dict, _ b: Dict) -> Bool {
        !ids(a).isDisjoint(with: ids(b)) || !endpoints(a).isDisjoint(with: endpoints(b))
    }

    /// Is this MIDI port the device the configuration is for?
    static func matches(port: String, _ d: Dict) -> Bool {
        if endpoints(d).contains(port) || d["displayName"] as? String == port { return true }
        if let r = d["endpointNameRegex"] as? String { return port.range(of: r, options: .regularExpression) != nil }
        return false
    }

    static func checkName(_ n: String) throws {
        if n.trimmingCharacters(in: .whitespaces).isEmpty || n.contains("/") || n.contains(":") || n.hasPrefix(".") {
            throw Refused(Names.label("midiConfigurationInvalidNameError", "Invalid name."))
        }
        if userConfigs().contains(where: { $0.name.caseInsensitiveCompare(n) == .orderedSame }) {
            throw Refused(Names.label("midiConfigurationNameExistsError", "This name is already in use. Please choose a different name."))
        }
    }

    static func freeName(_ wanted: String) -> String {
        let used = Set(userConfigs().map { $0.name.lowercased() })
        var n = wanted, i = 2
        while used.contains(n.lowercased()) { n = "\(wanted) \(i)"; i += 1 }
        return n
    }

    /// A dated copy, compared after copying. Returns nil when there is nothing to back up yet.
    @discardableResult
    static func backup(_ u: URL) throws -> URL? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: u.path) else { return nil }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let stamp = f.string(from: Date())
        var dir = Place.backups.appendingPathComponent(stamp), i = 2
        while fm.fileExists(atPath: dir.path) { dir = Place.backups.appendingPathComponent("\(stamp)_\(i)"); i += 1 }
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let copy = dir.appendingPathComponent(u.lastPathComponent)
        try fm.copyItem(at: u, to: copy)
        guard try Data(contentsOf: copy) == Data(contentsOf: u) else { throw Refused("The backup of \(u.lastPathComponent) failed. Nothing was changed.") }
        return copy
    }

    /// Backup, write the way djay writes (Apple's XML writer), swap in whole, read back and compare.
    @discardableResult
    static func write(_ d: Dict, to u: URL) throws -> URL? {
        let target = u.resolvingSymlinksInPath()
        if target.pathComponents.contains(where: { $0.hasSuffix(".app") }) {
            throw Refused("\(u.lastPathComponent) is inside an app. Built-in configurations are never written.")
        }
        let fm = FileManager.default
        let data = try bytes(d)
        let saved = try backup(target)
        let tmp = target.deletingLastPathComponent().appendingPathComponent(".djayedit-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: tmp) }
        try data.write(to: tmp)
        guard equal(try load(tmp), d) else { throw Refused("\(u.lastPathComponent) read back differs. Nothing was changed.") }
        let mode = (try? fm.attributesOfItem(atPath: target.path)[.posixPermissions]) ?? 0o644
        try fm.setAttributes([.posixPermissions: mode], ofItemAtPath: tmp.path)
        guard Darwin.rename(tmp.path, target.path) == 0 else { throw Refused("\(u.lastPathComponent) could not be written (\(String(cString: strerror(errno)))).") }
        guard try Data(contentsOf: target) == data else { throw Refused("\(u.lastPathComponent) is not what was written. The backup is in \(saved?.path ?? "-").") }
        return saved
    }

    static func delete(_ c: Config) throws {
        guard !c.builtin else { throw Refused("Built-in configurations cannot be deleted.") }
        try backup(c.url)
        try FileManager.default.removeItem(at: c.url)
    }

    static func rename(_ c: Config, to n: String) throws -> Config {
        guard !c.builtin else { throw Refused("Built-in configurations cannot be renamed.") }
        if n.caseInsensitiveCompare(c.name) != .orderedSame { try checkName(n) }
        try backup(c.url)
        let new = Config.user(n)
        guard Darwin.rename(c.url.path, new.url.path) == 0 else { throw Refused("“\(c.name)” could not be renamed.") }
        return new
    }

    static var djayRunning: Bool { shell("/usr/bin/pgrep", ["-x", "djay Pro"]).code == 0 }

    // MARK: transfer

    /// B with A's settings. B keeps its name, device, uuid and version; the pad layout comes along only for the same device.
    static func transfer(_ a: Dict, onto b: Dict) -> Dict {
        var new = b
        for k in contentKeys { new[k] = a[k] }
        if sameDevice(a, b) { for k in hardwareKeys where a[k] != nil { new[k] = a[k] } }
        return new
    }

    /// Only some rows of A: each replaces B's rows for the same control (same SHIFT and condition); the rest go to the end.
    static func transfer(rows: [Dict], onto b: Dict, heading: String) -> Dict {
        var out = (b["controls"] as? [Dict]) ?? []
        var order: [String] = [], groups: [String: [Dict]] = [:]
        for r in rows where !Row.isHeading(r) {
            let k = Row.identity(r)
            if groups[k] == nil { order.append(k) }
            groups[k, default: []].append(r)
        }
        var rest: [Dict] = []
        for k in order {
            if let at = out.firstIndex(where: { !Row.isHeading($0) && Row.identity($0) == k }) {
                out.removeAll { !Row.isHeading($0) && Row.identity($0) == k }
                out.insert(contentsOf: groups[k]!, at: at)
            } else { rest += groups[k]! }
        }
        if !rest.isEmpty { out.append(["headingTitle": heading]); out += rest }
        var new = b
        new["controls"] = out
        return new
    }
}

// MARK: - a row

enum Row {
    static let notes = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
    /// Our own mark while a target is chosen and no action yet; never written to the file.
    static let pending = "·target"

    static func isHeading(_ r: Dict) -> Bool { r["headingTitle"] != nil }
    static func noteName(_ n: Int) -> String { "\(notes[((n % 12) + 12) % 12])\(n / 12 - 1)" }

    /// "Note G-1", "CC 1", "... (SHIFT)": the Control column.
    static func control(_ r: Dict) -> String {
        let t = r["midiMessageType"] as? Int, d = r["midiData"] as? Int
        var s: String
        if let h = r["hidElementKey"] as? String { s = h }
        else if t == 6 { s = "Pitch" }
        else if let d {
            switch t {
            case 0, 1: s = "Note " + noteName(d)
            case 2: s = "Aftertouch " + noteName(d)
            case 3: s = "CC \(d)"
            default: s = "\(d)"
            }
        } else { s = Names.label("midiNotSet", "Not set") }
        if r["modifier"] as? Bool == true { s += " (SHIFT)" }
        return s
    }

    static func isFader(_ r: Dict) -> Bool {
        if let c = r["controlType"] as? String { return c != "button" }
        let t = r["midiMessageType"] as? Int
        return t == 3 || t == 6
    }
    static func isRotary(_ r: Dict) -> Bool { (r["controlType"] as? String)?.hasPrefix("rotary") == true }

    /// The physical control: note on and note off are one.
    static func physical(_ r: Dict) -> String {
        if let h = r["hidElementKey"] as? String { return "hid " + h }
        let t = r["midiMessageType"] as? Int ?? -1
        return "\(t == 0 ? 1 : t) \(r["midiChannel"] as? Int ?? 0) \(t == 6 ? 0 : r["midiData"] as? Int ?? -1)"
    }
    static func identity(_ r: Dict) -> String {
        physical(r) + " \(r["modifier"] as? Bool == true) \(r["condition"] as? String ?? "")"
    }

    static func target(_ r: Dict) -> String? {
        (r[pending] as? String) ?? (r["keyPath"] as? String).map { String($0.prefix { $0 != "." }) }
    }
    static func action(_ r: Dict) -> String? {
        guard let k = r["keyPath"] as? String, let dot = k.firstIndex(of: ".") else { return nil }
        return String(k[k.index(after: dot)...])
    }
    static func targetTitle(_ r: Dict) -> String {
        guard let t = target(r) else { return Names.label("midiNotSet", "Not set") }
        return Names.title(t) ?? t
    }
    static func actionTitle(_ r: Dict) -> String {
        guard let k = r["keyPath"] as? String else { return Names.label("midiNotSet", "Not set") }
        return Names.title(k) ?? k                       // a keyPath djay has no name for is shown raw
    }

    static func clean(_ r: Dict) -> Dict { var c = r; c[pending] = nil; return c }
}

// MARK: - djay's own names and menus, read from the installed djay

enum Names {
    private static func plist(_ path: String) -> Any? {
        guard let d = try? Data(contentsOf: Place.resources.appendingPathComponent(path)) else { return nil }
        return try? PropertyListSerialization.propertyList(from: d, format: nil)
    }
    private static let keyPaths = plist("MidiModelKeyPath.strings") as? [String: String] ?? [:]
    private static let labels = plist("en.lproj/MidiConfiguration.strings") as? [String: String] ?? [:]
    private static let menus = plist("MidiMappingMenu.plist") as? [String: [String: [String]]] ?? [:]
    static var available: Bool { !keyPaths.isEmpty && !menus.isEmpty }

    static func label(_ key: String, _ fallback: String) -> String { labels[key] ?? fallback }

    /// djay's rule: turntable<N> is looked up without its number; the target alone gets it back ("Deck 2").
    /// The selected deck has the actions of a deck.
    static func title(_ key: String) -> String? {
        let head = String(key.prefix { $0 != "." }), rest = String(key.dropFirst(head.count))
        if head.hasPrefix("turntable") {
            let n = head.dropFirst("turntable".count)
            if !n.isEmpty, n.allSatisfy(\.isNumber), let t = keyPaths["turntable" + rest] { return rest.isEmpty ? "\(t) \(n)" : t }
            if head == "turntableSelected", !rest.isEmpty { return keyPaths[key] ?? keyPaths["turntable" + rest] }
        }
        return keyPaths[key]
    }

    static func targets(fader: Bool) -> [String] {
        (menus[fader ? "control" : "button"]?["targetKeys"] ?? []).flatMap { $0 == "turntable" ? (1...4).map { "turntable\($0)" } : [$0] }
    }
    /// Entries of the Action menu in djay's order: "# title", "-", or an action.
    static func actions(target: String, fader: Bool) -> [String] {
        menus[fader ? "control" : "button"]?[target.hasPrefix("turntable") ? "turntable" : target] ?? []
    }
}

// MARK: - a user file standing in for a built-in (djay closed)

/// djay keeps, per device, the path of the configuration it uses: "<device>.midiConfiguration" (and ".wasBuiltIn").
enum StandIn {
    static func get(_ key: String) -> String? {
        let r = shell("/usr/bin/defaults", ["read", Place.settings, key])
        return r.code == 0 ? r.out : nil
    }
    private static func set(_ key: String, _ v: String?, bool: Bool = false) throws {
        if let v {
            shell("/usr/bin/defaults", ["write", Place.settings, key, bool ? "-bool" : "-string", bool ? (v == "1" ? "YES" : "NO") : v])
        } else if get(key) != nil { shell("/usr/bin/defaults", ["delete", Place.settings, key]) }
        guard get(key) == v else { throw Refused("djay's setting “\(key)” could not be written.") }
    }
    private static var file: URL { Place.backups.deletingLastPathComponent().appendingPathComponent("stand-in.plist") }
    static var saved: [String: [String: String]] {
        (try? Data(contentsOf: file)).flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) } as? [String: [String: String]] ?? [:]
    }
    private static func remember(_ d: [String: [String: String]]) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: d, format: .xml, options: 0).write(to: file, options: .atomic)
    }

    static func use(_ c: Config, for device: String) throws {
        if Files.djayRunning && !testing { throw Refused("djay Pro is running. Close it first: it writes its settings when it quits.") }
        let k = device + ".midiConfiguration", w = k + ".wasBuiltIn"
        var all = saved
        if all[device] == nil {                               // the first old value is the one to go back to
            var old: [String: String] = [:]
            old["path"] = get(k); old["wasBuiltIn"] = get(w)
            all[device] = old
            try remember(all)
        }
        try set(k, Place.asDjayStores(c.url)); try set(w, nil)
    }

    static func back(_ device: String) throws {
        if Files.djayRunning && !testing { throw Refused("djay Pro is running. Close it first: it writes its settings when it quits.") }
        var all = saved
        guard let old = all[device] else { throw Refused("No earlier setting is stored for \(device).") }
        let k = device + ".midiConfiguration"
        try set(k, old["path"]); try set(k + ".wasBuiltIn", old["wasBuiltIn"], bool: true)
        all[device] = nil
        try remember(all)
    }
    static var testing: Bool { Place.settings.hasPrefix("/") }
    /// Until a restart of djay has shown that it takes the setting, the button only says so (step D3).
    /// The trial itself: `defaults write community.auroville.djayprosettingseditor standInTrial -bool YES`.
    static var proven: Bool { UserDefaults.standard.bool(forKey: "standInTrial") }
}
