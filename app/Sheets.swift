// Sheets.swift: Edit Configurations (new, duplicate, rename, delete) and Transfer.
import AppKit

@MainActor
class Sheet: NSWindowController {
    unowned let win: MainWindow
    init(_ w: MainWindow, size: NSSize) {
        win = w
        let s = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
        s.backgroundColor = T.sf; s.appearance = NSAppearance(named: .darkAqua)
        super.init(window: s)
    }
    required init?(coder: NSCoder) { fatalError() }
    func fill(_ v: NSView) {
        let c = window!.contentView!
        c.subviews.forEach { $0.removeFromSuperview() }
        c.addSubview(v)
        NSLayoutConstraint.activate([v.leadingAnchor.constraint(equalTo: c.leadingAnchor, constant: 22), v.trailingAnchor.constraint(equalTo: c.trailingAnchor, constant: -22),
                                     v.topAnchor.constraint(equalTo: c.topAnchor, constant: 20), v.bottomAnchor.constraint(equalTo: c.bottomAnchor, constant: -18)])
    }
    func open() { win.window!.beginSheet(window!) }
    func close(_ sheet: Bool = true) { win.window!.endSheet(window!); window!.orderOut(nil); win.sheet = nil }
}

@MainActor
final class ManageSheet: Sheet, NSTableViewDataSource, NSTableViewDelegate {
    private var list: [Config] = Files.userConfigs()
    private let table = NSTableView()

    init(_ w: MainWindow) {
        super.init(w, size: NSSize(width: 620, height: 420))
        table.addTableColumn(NSTableColumn(identifier: .init("name")))
        table.headerView = nil; table.rowHeight = 24; table.backgroundColor = T.bg; table.dataSource = self; table.delegate = self
        table.target = self; table.doubleAction = #selector(rename)
        let scroll = NSScrollView(); scroll.documentView = table; scroll.hasVerticalScroller = true; scroll.borderType = .lineBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false
        let L = Names.label
        let keys = row([Key("New", symbol: "plus") { [weak self] in self?.new() },
                        Key(L("Duplicate", "Duplicate")) { [weak self] in self?.duplicate() },
                        Key(L("Rename", "Rename")) { [weak self] in self?.rename() },
                        Key(L("Delete…", "Delete…")) { [weak self] in self?.delete() },
                        Key(L("Show in Finder", "Show in Finder")) { [weak self] in if let c = self?.chosen { NSWorkspace.shared.activateFileViewerSelecting([c.url]) } },
                        gap(), Key(L("Done", "Done"), main: true) { [weak self] in self?.close(); }])
        let all = column([text(L("midiConfigurationsEditMenuItem", "Edit Configurations…").replacingOccurrences(of: "…", with: ""), T.sans(17, .light)), scroll, keys], spacing: 12)
        fill(all)
        scroll.widthAnchor.constraint(equalTo: all.widthAnchor).isActive = true
        keys.widthAnchor.constraint(equalTo: all.widthAnchor).isActive = true
        select(w.editor?.config)
    }
    required init?(coder: NSCoder) { fatalError() }

    private var chosen: Config? { list.indices.contains(table.selectedRow) ? list[table.selectedRow] : nil }
    private func select(_ c: Config?) {
        list = Files.userConfigs(); table.reloadData()
        if let c, let i = list.firstIndex(of: c) { table.selectRowIndexes([i], byExtendingSelection: false); table.scrollRowToVisible(i) }
    }
    func numberOfRows(in t: NSTableView) -> Int { list.count }
    func tableView(_ t: NSTableView, viewFor c: NSTableColumn?, row i: Int) -> NSView? { text(list[i].name) }

    /// Empty, for the same device as the configuration that is open.
    private func new() {
        guard let e = win.editor else { return }
        guard let n = askText("New configuration", "For the same device as “\(e.config.name)”, with no rows.", Files.freeName("New Configuration"), ok: "Create") else { return }
        attempt {
            try Files.checkName(n)
            guard win.mayWrite() else { return }
            var d = e.base; d["controls"] = [Dict](); d["outputs"] = nil; d["disregardedControls"] = nil; d["name"] = nil
            let c = Config.user(n); try Files.write(d, to: c.url)
            select(c); win.open(c)
        }
    }
    private func duplicate() {
        guard let c = chosen, let n = askText(Names.label("Duplicate", "Duplicate"), "“\(c.name)” stays as it is.", Files.freeName(c.name + " Copy"), ok: Names.label("Duplicate", "Duplicate")) else { return }
        attempt {
            try Files.checkName(n)
            guard win.mayWrite() else { return }
            var d = try Files.load(c.url); d["name"] = nil
            let new = Config.user(n); try Files.write(d, to: new.url)
            select(new); win.open(new)
        }
    }
    @objc private func rename() {
        guard let c = chosen, let n = askText(Names.label("midiConfigurationRename", "Rename MIDI Configuration"), "If a device in djay uses it, choose it there once more under its new name.", c.name, ok: Names.label("Rename", "Rename")), n != c.name else { return }
        if win.editor?.config == c, win.editor?.dirty == true { _ = ask("Save it first", "“\(c.name)” has changes that are not saved.", ["OK"]); return }
        guard win.mayWrite() else { return }
        attempt { let new = try Files.rename(c, to: n); select(new); if win.editor?.config == c { win.load(new) } else { win.fillPicker() } }
    }
    private func delete() {
        guard let c = chosen else { return }
        let q = Names.label("midiConfigurationDeleteTitle", "Do you really want to delete the MIDI configuration \"%@\"?").replacingOccurrences(of: "%@", with: c.name)
        guard ask(q, "A copy goes to the backups first.", [Names.label("Delete", "Delete"), Names.label("Cancel", "Cancel")]) == 0, win.mayWrite() else { return }
        attempt {
            try Files.delete(c); select(nil)
            if win.editor?.config == c { win.openFirst() } else { win.fillPicker() }
        }
    }
}

@MainActor
final class TransferSheet: Sheet {
    private var to: Choice!, what: Choice!
    private let note = text("", T.sans(12), T.mu)
    private let go = NSStackView()
    private let targets: [Config]
    private let strangers: Set<Config>

    init(_ w: MainWindow) {
        let from = w.editor!
        let others = Files.userConfigs().filter { $0 != from.config }
        let near = others.filter { c in (try? Files.load(c.url)).map { Files.sameDevice($0, from.base) } ?? false }
        let mine = near + others.filter { !near.contains($0) }          // the same controller first
        strangers = Set(mine).subtracting(near)
        let ids = Files.ids(from.base), ends = Files.endpoints(from.base)
        let built = Files.builtins().filter { $0.config != from.config && (!$0.ids.isDisjoint(with: ids) || !$0.endpoints.isDisjoint(with: ends)) }.map(\.config)
        targets = mine + built
        super.init(w, size: NSSize(width: 600, height: 300))
        let n = w.table.selectedRowIndexes.filter { !Row.isHeading(from.rows[$0]) }.count
        to = Choice(targets.enumerated().map { p -> (String, Any?) in (p.element.shown, p.offset) }, targets.isEmpty ? nil : 0) { [weak self] _ in self?.update() }
        what = Choice(n > 0 ? [("Everything", 0), ("The \(n) selected rows", 1)] : [("Everything", 0)], n > 1 ? 1 : 0) { [weak self] _ in self?.update() }
        note.maximumNumberOfLines = 5; note.lineBreakMode = .byWordWrapping; note.preferredMaxLayoutWidth = 550
        let g = NSGridView(views: [[text("From", T.sans(13), T.mu), text(from.config.shown)], [text("Onto", T.sans(13), T.mu), to], [text("What", T.sans(13), T.mu), what]])
        g.rowSpacing = 10; g.columnSpacing = 14; g.translatesAutoresizingMaskIntoConstraints = false
        go.orientation = .horizontal; go.translatesAutoresizingMaskIntoConstraints = false
        let v = NSView(); v.setContentHuggingPriority(.init(1), for: .vertical)
        let all = column([text("Transfer", T.sans(17, .light)), g, note, v, go], spacing: 14)
        fill(all)
        go.widthAnchor.constraint(equalTo: all.widthAnchor).isActive = true
        update()
    }
    required init?(coder: NSCoder) { fatalError() }

    private var target: Config? { (to.value as? Int).flatMap { targets.indices.contains($0) ? targets[$0] : nil } }

    func show(builtin: Bool) {
        if let i = targets.firstIndex(where: { $0.builtin == builtin }) { to.selectItem(at: i); update() }
    }
    private func update() {
        go.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let cancel = Key(Names.label("Cancel", "Cancel")) { [weak self] in self?.close() }
        guard let t = target else { note.stringValue = "There is no other configuration."; [gap(), cancel].forEach(go.addArrangedSubview); return }
        if t.builtin {
            note.stringValue = "djay's built-in cannot be changed. Instead, a file of yours is made for this controller and djay is told to use it: "
                + "djay will show this file's name instead of “(built-in)”. Back to Built-in undoes it. djay has to be closed."
            let device = deviceName(t)
            let use = Key("Use Instead of Built-in", main: true) { [weak self] in self?.standIn(t, device) }
            let back = Key("Back to Built-in") { [weak self] in attempt { try StandIn.back(device); self?.close(); self?.win.say("\(device): back to the earlier setting") } }
            back.isEnabled = StandIn.saved[device] != nil
            [back, gap(), cancel, use].forEach(go.addArrangedSubview)
        } else {
            let whole = what.value as? Int != 1
            note.stringValue = whole ? "“\(t.name)” gets the same rows. It keeps its name and its device, and is backed up first."
                : "Each selected row takes the place of the row for the same control in “\(t.name)”; the others are added at its end. It is backed up first."
            if strangers.contains(t) { note.stringValue += "\nIt is for a different controller." }
            [gap(), cancel, Key("Transfer", main: true) { [weak self] in self?.transfer(t, whole) }].forEach(go.addArrangedSubview)
        }
    }
    private func deviceName(_ t: Config) -> String {
        let names = ((try? Files.load(t.url)).map { Files.list($0["endpointName"]) } ?? []).compactMap { $0 as? String }
        return names.first { StandIn.get($0 + ".midiConfiguration") != nil } ?? names.first ?? t.name
    }

    private func transfer(_ t: Config, _ whole: Bool) {
        guard let e = win.editor, win.mayWrite() else { return }
        attempt {
            let b = try Files.load(t.url)
            let rows = win.table.selectedRowIndexes.map { Row.clean(e.rows[$0]) }
            let new = whole ? Files.transfer(e.document, onto: b) : Files.transfer(rows: rows, onto: b, heading: "From \(e.config.name)")
            try Files.write(new, to: t.url)
            close(); win.say("Transferred onto “\(t.name)”")
        }
    }
    private func standIn(_ t: Config, _ device: String) {
        guard let e = win.editor else { return }
        attempt {
            try StandIn.refuseWhileDjayRuns()                 // before the new file is made
            let whole = what.value as? Int != 1, b = try Files.load(t.url)
            let rows = win.table.selectedRowIndexes.map { Row.clean(e.rows[$0]) }
            let c = Config.user(Files.freeName("\(t.name) from \(e.config.name)"))
            try Files.write(whole ? Files.transfer(e.document, onto: b) : Files.transfer(rows: rows, onto: b, heading: "From \(e.config.name)"), to: c.url)
            try StandIn.use(c, for: device)
            close(); win.fillPicker(); win.say("\(device) now uses “\(c.name)”")
        }
    }
}
