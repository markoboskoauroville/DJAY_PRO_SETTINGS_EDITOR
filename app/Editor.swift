// Editor.swift: one open configuration and everything that can be done to it, without a window (the self-test drives
// exactly this code; the window only calls it). Every change goes through `change`, so every change can be undone.
import Foundation

final class Editor {
    private(set) var config: Config
    private(set) var base: Dict
    private(set) var rows: [Dict]
    private var savedRows: [Dict]
    private var savedBase: Dict
    private var onDisk: Data?
    private(set) var isNew = false                 // an edited built-in lives only here until it is saved
    let undo = UndoManager()
    var changed: (() -> Void)?

    init(_ c: Config) throws {
        config = c
        onDisk = try Data(contentsOf: c.url)
        base = try Files.load(c.url)
        rows = base["controls"] as? [Dict] ?? []
        savedRows = rows; savedBase = base
        undo.groupsByEvent = false
    }

    var dirty: Bool { isNew || !equal(rows, savedRows) || !equal(base, savedBase) }
    var document: Dict {
        var d = base
        d["controls"] = rows.map(Row.clean)
        return d
    }

    // MARK: changes

    func change(_ name: String, _ new: [Dict]) {
        guard !equal(new, rows) else { return }
        if config.builtin {                        // as djay does: a built-in is edited as its own copy, "<name> Edit"
            let pattern = Names.label("midiDeviceConfigurationCopyName", "%@ Edit")
            config = .user(Files.freeName(pattern.replacingOccurrences(of: "%@", with: config.name)))
            isNew = true; onDisk = nil
        }
        put(new, name)
    }
    private func put(_ new: [Dict], _ name: String) {
        let old = rows
        undo.beginUndoGrouping()
        undo.registerUndo(withTarget: self) { $0.put(old, name) }
        undo.setActionName(name)
        undo.endUndoGrouping()
        rows = new
        changed?()
    }

    func set(_ i: Int, _ key: String, _ value: Any?) {
        guard rows.indices.contains(i) else { return }
        var new = rows; new[i][key] = value
        change("Change", new)
    }
    func setOutput(_ i: Int, _ key: String, _ value: Any?) {
        guard rows.indices.contains(i) else { return }
        var o = rows[i]["output"] as? Dict ?? [:]
        o[key] = value
        set(i, "output", o)
    }
    func replace(_ i: Int, _ row: Dict) {
        guard rows.indices.contains(i) else { return }
        var new = rows; new[i] = row
        change("Change", new)
    }

    func setTarget(_ i: Int, _ target: String) {
        guard rows.indices.contains(i), !Row.isHeading(rows[i]), Row.target(rows[i]) != target else { return }
        var r = rows[i]
        let old = Row.target(r) ?? "", action = Row.action(r)
        let decks = old.hasPrefix("turntable") && target.hasPrefix("turntable")
        if let action, decks || Names.actions(target: target, fader: Row.isFader(r)).contains(action) {
            r["keyPath"] = target + "." + action; r[Row.pending] = nil
        } else if decks, r["keyPath"] != nil {     // the row that chooses the deck itself
            r["keyPath"] = target; r[Row.pending] = nil
        } else { r["keyPath"] = nil; r[Row.pending] = target }
        replace(i, r)
    }
    func setAction(_ i: Int, _ action: String) {
        guard rows.indices.contains(i), let t = Row.target(rows[i]) else { return }
        setKeyPath(i, t + "." + action)
    }
    func setKeyPath(_ i: Int, _ k: String?) {
        guard rows.indices.contains(i) else { return }
        var r = rows[i]
        r["keyPath"] = k?.isEmpty == true ? nil : k; r[Row.pending] = nil
        replace(i, r)
    }
    func setControl(_ i: Int, type: Int, channel: Int, data: Int) {
        guard rows.indices.contains(i) else { return }
        var r = rows[i]
        r["hidElementKey"] = nil
        r["midiMessageType"] = type; r["midiChannel"] = channel; r["midiData"] = type == 6 ? nil : data
        replace(i, r)
    }

    @discardableResult
    func insert(_ new: [Dict], after i: Int?) -> IndexSet {
        let at = min((i ?? rows.count - 1) + 1, rows.count)
        var all = rows; all.insert(contentsOf: new, at: at)
        change("Add", all)
        return IndexSet(integersIn: at..<(at + new.count))
    }
    func remove(_ s: IndexSet) {
        change("Delete", rows.enumerated().filter { !s.contains($0.offset) }.map(\.element))
    }
    /// Moves the rows so that they stand before the row now at `to` (as a table's drop does).
    @discardableResult
    func move(_ s: IndexSet, to: Int) -> IndexSet {
        let moved = s.map { rows[$0] }
        let before = s.filter { $0 < to }.count
        var all = rows.enumerated().filter { !s.contains($0.offset) }.map(\.element)
        let at = max(0, min(to - before, all.count))
        all.insert(contentsOf: moved, at: at)
        change("Move", all)
        return IndexSet(integersIn: at..<(at + moved.count))
    }

    // MARK: MIDI learn

    enum Learned: Equatable { case found(Int), added(Int), set(Int), unknown }

    /// A control was touched. `into`: it becomes that row's control. Otherwise its row is found, or a new one is added
    /// (not onto a built-in: touching a control must not start a copy).
    func learn(type: Int, channel: Int, data: Int, into: Int? = nil, near: Int? = nil) -> Learned {
        if let into, rows.indices.contains(into), !Row.isHeading(rows[into]) {
            setControl(into, type: type, channel: channel, data: data)
            return .set(into)
        }
        var r: Dict = ["midiMessageType": type, "midiChannel": channel]
        if type != 6 { r["midiData"] = data }
        let p = Row.physical(r)
        if let near, rows.indices.contains(near), !Row.isHeading(rows[near]), Row.physical(rows[near]) == p { return .found(near) }
        if let i = rows.firstIndex(where: { !Row.isHeading($0) && Row.physical($0) == p }) { return .found(i) }
        if config.builtin { return .unknown }
        return .added(insert([r], after: near).first!)
    }

    // MARK: file

    var changedOutside: Bool {
        if isNew { return FileManager.default.fileExists(atPath: config.url.path) }   // the name was free when the copy began
        return (try? Data(contentsOf: config.url)) != onDisk
    }
    @discardableResult
    func save() throws -> URL? {
        guard !config.builtin else { return nil }
        let d = document
        let b = try Files.write(d, to: config.url)
        onDisk = try Data(contentsOf: config.url)
        savedRows = rows; savedBase = base; isNew = false
        changed?()
        return b
    }

    /// Built-in with the same uuid and a higher version: djay may offer it instead of this file.
    var newerBuiltin: (mine: Int, theirs: Int)? {
        guard !config.builtin, let u = base["uuid"] as? String, let v = base["version"] as? Int else { return nil }
        for b in Files.builtins() where !b.ids.isDisjoint(with: Files.ids(base)) || !b.endpoints.isDisjoint(with: Files.endpoints(base)) {
            if let d = try? Files.load(b.config.url), d["uuid"] as? String == u, let t = d["version"] as? Int, t > v { return (v, t) }
        }
        return nil
    }
}
