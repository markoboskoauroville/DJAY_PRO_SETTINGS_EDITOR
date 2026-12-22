// MainWindow.swift: the window, laid out as djay's own MIDI Configuration: the configuration on top, the line about
// pressing controls, the table Control | Target | Action with its headings, the advanced options, Revert and Done.
import AppKit

@MainActor
final class RowTable: NSTableView {
    var onDelete: (() -> Void)?
    override func keyDown(with e: NSEvent) {
        if e.keyCode == 51 || e.keyCode == 117 { onDelete?() } else { super.keyDown(with: e) }
    }
}

@MainActor
final class RowBack: NSTableRowView {
    var heading = false, even = false
    override func drawBackground(in r: NSRect) { (heading ? T.rs : even ? T.sf : T.bg).setFill(); bounds.fill() }
    override func drawSelection(in r: NSRect) { T.hi.setFill(); bounds.fill(); T.ac.setFill(); NSRect(x: 0, y: 0, width: 3, height: bounds.height).fill() }
    override var isEmphasized: Bool { get { false } set {} }
}

@MainActor
final class HeaderCell: NSTableHeaderCell {
    override func draw(withFrame f: NSRect, in v: NSView) {
        T.rs.setFill(); f.fill()
        T.ln.setFill(); NSRect(x: f.maxX - 1, y: f.minY + 5, width: 1, height: f.height - 10).fill()
        NSAttributedString(string: stringValue, attributes: [.font: T.sans(12, .medium), .foregroundColor: T.ac2]).draw(at: NSPoint(x: f.minX + 6, y: f.minY + 6))
    }
}

@MainActor
final class MainWindow: NSWindowController, NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate, NSMenuItemValidation {
    private(set) var editor: Editor?
    let table = RowTable()
    var sheet: Sheet?
    var learnInto: Int?
    private let picker = NSPopUpButton()
    private var configs: [Config] = []
    private let status = text("", T.sans(11.5), T.mu)
    private let heard = text("", T.mono(11.5), T.ac2)
    private lazy var advanced = Advanced(self)
    private var advancedHeight: NSLayoutConstraint!
    private var disclosure: Key!, revertKey: Key!, doneKey: Key!
    private let drag = NSPasteboard.PasteboardType("community.auroville.djayprosettingseditor.rows")
    private static let anyDevice = "listenToAnyDevice", lastOpen = "lastConfiguration", showAdvanced = "showAdvanced"
    private static let help = """
    Choose a configuration, change its rows, press Done. djay reads it the next time it starts.

    Target and Action: click them. Control: press it on the device, or open the advanced options.
    Rows are moved by dragging. A double click renames a heading.
    A built-in is never changed: editing it makes your own copy.
    Every file is copied to the backups before it is written.
    """

    init() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1180, height: 760), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        w.title = APP_NAME; w.minSize = NSSize(width: 980, height: 480); w.backgroundColor = T.bg
        w.appearance = NSAppearance(named: .darkAqua); w.titlebarAppearsTransparent = true
        super.init(window: w)
        w.delegate = self
        build()
        w.initialFirstResponder = table
        w.center(); w.setFrameAutosaveName("main")
        openFirst()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func build() {
        let L = Names.label, c = window!.contentView!
        picker.target = self; picker.action = #selector(picked); picker.menu?.autoenablesItems = false; picker.font = T.sans(13)
        picker.translatesAutoresizingMaskIntoConstraints = false
        picker.widthAnchor.constraint(greaterThanOrEqualToConstant: 280).isActive = true
        let transfer = Key("Transfer…", symbol: "arrow.right.doc.on.clipboard", tip: "Copy these settings onto another configuration") { [weak self] in self?.showTransfer() }
        let help = Key("", symbol: "questionmark", tip: "Help") { _ = ask(APP_NAME, MainWindow.help, ["OK"]) }
        let middle = row([text(L("MIDI Configuration", "MIDI Configuration"), T.sans(13, .medium)), picker], spacing: 12)
        let right = row([transfer, help])
        let line = NSBox(); line.boxType = .custom; line.borderWidth = 0; line.fillColor = T.ln; line.translatesAutoresizingMaskIntoConstraints = false
        let hint = text(L("midiLearnExplanation", "Press/move controls on your MIDI controller to add or edit a mapping in the table below."), T.sans(12), T.mu)
        hint.translatesAutoresizingMaskIntoConstraints = false

        for (id, title, w, low) in [("icon", "", 40.0, 40.0), ("control", L("Control", "Control"), 190, 120), ("target", L("Target", "Target"), 190, 120), ("action", L("Action", "Action"), 640, 200)] {
            let col = NSTableColumn(identifier: .init(id)); col.headerCell = HeaderCell(textCell: title); col.width = w; col.minWidth = low
            if id == "icon" { col.maxWidth = 40 }
            table.addTableColumn(col)
        }
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.rowHeight = 22; table.intercellSpacing = .zero; table.style = .plain; table.backgroundColor = T.bg; table.allowsMultipleSelection = true
        table.dataSource = self; table.delegate = self; table.target = self; table.action = #selector(clicked); table.doubleAction = #selector(doubleClicked)
        table.registerForDraggedTypes([drag]); table.onDelete = { [weak self] in self?.removeRows() }
        table.headerView?.frame.size.height = 28
        let scroll = NSScrollView(); scroll.documentView = table; scroll.hasVerticalScroller = true; scroll.borderType = .noBorder; scroll.backgroundColor = T.bg
        scroll.wantsLayer = true; scroll.layer?.borderColor = T.ln.cgColor; scroll.layer?.borderWidth = 1; scroll.layer?.cornerRadius = 6
        scroll.translatesAutoresizingMaskIntoConstraints = false

        disclosure = Key("", symbol: "chevron.right") { [weak self] in self?.toggleAdvanced() }
        let any = Switch("Listen to any device", UserDefaults.standard.bool(forKey: MainWindow.anyDevice)) { UserDefaults.standard.set($0, forKey: MainWindow.anyDevice) }
        any.toolTip = "Off: only the device this configuration is for"
        let keys = row([disclosure, gap(), heard, any,
                        Key("", symbol: "plus", tip: "Add a row") { [weak self] in self?.addRow() },
                        Key("Heading", symbol: "plus", tip: "Add a heading") { [weak self] in self?.addHeading() },
                        Key("", symbol: "plus.square.on.square", tip: L("Duplicate", "Duplicate")) { [weak self] in self?.duplicateRows() },
                        Key("", symbol: "arrow.up", tip: "Move up") { [weak self] in self?.nudge(-1) },
                        Key("", symbol: "arrow.down", tip: "Move down") { [weak self] in self?.nudge(1) },
                        Key("", symbol: "trash", tip: L("Delete", "Delete")) { [weak self] in self?.removeRows() }])
        revertKey = Key(L("Revert", "Revert")) { [weak self] in self?.revert() }
        doneKey = Key(L("Done", "Done"), main: true) { [weak self] in self?.done() }
        let bottom = row([status, gap(), revertKey, doneKey])
        advanced.clipsToBounds = true
        advancedHeight = advanced.heightAnchor.constraint(equalToConstant: 0)

        [middle, right, line, hint, scroll, keys, advanced, bottom].forEach { c.addSubview($0) }
        NSLayoutConstraint.activate([
            middle.centerXAnchor.constraint(equalTo: c.centerXAnchor), middle.topAnchor.constraint(equalTo: c.topAnchor, constant: 18),
            right.trailingAnchor.constraint(equalTo: c.trailingAnchor, constant: -24), right.centerYAnchor.constraint(equalTo: middle.centerYAnchor),
            line.leadingAnchor.constraint(equalTo: c.leadingAnchor), line.trailingAnchor.constraint(equalTo: c.trailingAnchor),
            line.heightAnchor.constraint(equalToConstant: 1), line.topAnchor.constraint(equalTo: middle.bottomAnchor, constant: 18),
            hint.centerXAnchor.constraint(equalTo: c.centerXAnchor), hint.topAnchor.constraint(equalTo: line.bottomAnchor, constant: 14),
            scroll.topAnchor.constraint(equalTo: hint.bottomAnchor, constant: 14),
            scroll.bottomAnchor.constraint(equalTo: keys.topAnchor, constant: -10),
            keys.bottomAnchor.constraint(equalTo: advanced.topAnchor, constant: -6),
            advanced.bottomAnchor.constraint(equalTo: bottom.topAnchor, constant: -10), advancedHeight,
            bottom.bottomAnchor.constraint(equalTo: c.bottomAnchor, constant: -20),
        ])
        for v in [scroll, keys, advanced, bottom] {
            v.leadingAnchor.constraint(equalTo: c.leadingAnchor, constant: 24).isActive = true
            v.trailingAnchor.constraint(equalTo: c.trailingAnchor, constant: -24).isActive = true
        }
        showAdvanced(UserDefaults.standard.bool(forKey: MainWindow.showAdvanced))
    }

    var selected: Int? { table.selectedRowIndexes.count == 1 ? table.selectedRow : nil }
    func say(_ s: String) { status.stringValue = s }

    // MARK: configurations

    func fillPicker() {
        let mine = Files.userConfigs(), all = Files.builtins()
        let docs = mine.compactMap { c in (try? Files.load(c.url)).map { (c, Files.ids($0), Files.endpoints($0)) } }
        let near = all.filter { b in docs.contains { !$0.1.isDisjoint(with: b.ids) || !$0.2.isDisjoint(with: b.endpoints) } }.map(\.config)
        let menu = NSMenu(); menu.autoenablesItems = false
        configs = near + mine
        let open = editor?.config
        if let open, !configs.contains(open) { configs.append(open) }
        for (i, c) in configs.enumerated() {
            if i == near.count, i > 0 { menu.addItem(.separator()) }
            menu.addItem(item(c, i))
        }
        let others = all.map(\.config).filter { !configs.contains($0) }
        if !others.isEmpty {
            menu.addItem(.separator())
            let sub = NSMenu(); sub.autoenablesItems = false
            for c in others { configs.append(c); sub.addItem(item(c, configs.count - 1)) }
            let o = NSMenuItem(title: "Other Controllers", action: nil, keyEquivalent: ""); o.submenu = sub; menu.addItem(o)
        }
        menu.addItem(.separator())
        let edit = NSMenuItem(title: Names.label("midiConfigurationsEditMenuItem", "Edit Configurations…"), action: #selector(showManage), keyEquivalent: "")
        edit.target = self; menu.addItem(edit)
        picker.menu = menu
        if let open, let i = menu.items.firstIndex(where: { $0.representedObject as? Config == open }) { picker.selectItem(at: i) }
    }
    private func item(_ c: Config, _ i: Int) -> NSMenuItem {
        let m = NSMenuItem(title: c.shown, action: #selector(pickedItem(_:)), keyEquivalent: "")
        m.target = self; m.representedObject = c
        return m
    }
    @objc private func picked() {}
    @objc private func pickedItem(_ m: NSMenuItem) { if let c = m.representedObject as? Config { open(c) } }

    func openFirst() {
        let mine = Files.userConfigs(), last = UserDefaults.standard.string(forKey: MainWindow.lastOpen)
        if let c = mine.first(where: { $0.name == last }) ?? mine.first { load(c) } else { editor = nil; fillPicker(); refresh() }
        if !Names.available { say("djay Pro is not in Applications: its names and menus are missing.") }
    }

    /// Opens after asking about unsaved changes.
    func open(_ c: Config) {
        guard c != editor?.config else { return }
        guard settle() else { fillPicker(); return }
        load(c)
    }
    func load(_ c: Config) {
        do {
            let e = try Editor(c)
            editor = e; learnInto = nil
            e.changed = { [weak self] in self?.refresh() }
            if !c.builtin, Place.isReal { UserDefaults.standard.set(c.name, forKey: MainWindow.lastOpen) }
            fillPicker(); refresh(); table.deselectAll(nil); if table.numberOfRows > 0 { table.scrollRowToVisible(0) }
            if let v = e.newerBuiltin { say("The built-in is newer (version \(v.theirs), this one is \(v.mine)): djay may offer to replace it.") }
            else { say(c.builtin ? "Editing a built-in makes your own copy." : "") }
        } catch { fillPicker(); _ = ask("“\(c.name)” could not be opened", error.localizedDescription, ["OK"]) }
    }

    private var shownConfig: Config?
    private func refresh() {
        let s = table.selectedRowIndexes
        table.reloadData()
        table.selectRowIndexes(s.filteredIndexSet { $0 < table.numberOfRows }, byExtendingSelection: false)
        advanced.fill()
        let dirty = editor?.dirty ?? false
        revertKey.isEnabled = dirty; revertKey.needsDisplay = true
        window?.isDocumentEdited = dirty
        if editor?.config != shownConfig { shownConfig = editor?.config; fillPicker(); if editor?.isNew == true { say("This is now your own copy, “\(editor!.config.name)”.") } }
    }

    // MARK: save, revert, done

    /// djay may write its own version of the file when it quits, so it is his choice.
    func mayWrite() -> Bool {
        !Place.isReal || !Files.djayRunning() || ask("djay Pro is running", "It reads the change only after its next start, and it may write over it when it quits.", ["Write Anyway", Names.label("Cancel", "Cancel")]) == 0
    }
    @discardableResult
    func save() -> Bool {
        guard let e = editor, e.dirty else { return true }
        guard mayWrite() else { return false }
        if e.changedOutside, ask("“\(e.config.name)” was changed by another program", "It is not the file that was opened here. Its present state goes to the backups first.", ["Write Over It", Names.label("Cancel", "Cancel")]) != 0 { return false }
        do { try e.save(); fillPicker(); say("Saved"); return true }
        catch { _ = ask("Not saved", error.localizedDescription, ["OK"]); return false }
    }
    /// True when it is all right to leave this configuration.
    private func settle() -> Bool {
        guard let e = editor, e.dirty else { return true }
        let q = Names.label("midiConfigurationSaveChangesTitle", "Do you want to save the changes you made to the MIDI configuration \"%@\"?").replacingOccurrences(of: "%@", with: e.config.name)
        switch ask(q, Names.label("midiConfigurationSaveChangesText", "Your changes will be lost if you don’t save them."), [Names.label("Save", "Save"), Names.label("Cancel", "Cancel"), Names.label("Don't Save", "Don’t Save")]) {
        case 0: return save()
        case 2: return true
        default: return false
        }
    }
    @objc func saveDocument(_ s: Any?) { save() }
    private func revert() {
        guard let e = editor, e.dirty, ask(Names.label("midiConfigurationRevertChangesTitle", "Do you really want to revert the changes you made to the MIDI configuration?"),
            Names.label("midiConfigurationRevertChangesText", "Your changes will be lost if you revert them."), [Names.label("Revert", "Revert"), Names.label("Cancel", "Cancel")]) == 0 else { return }
        if e.isNew { editor = nil; openFirst() } else { load(e.config) }
    }
    private func done() { if save() { window?.close() } }
    func windowShouldClose(_ w: NSWindow) -> Bool { settle() }
    func canQuit() -> Bool { window?.isVisible != true || settle() }

    // MARK: sheets

    @objc func showManage() { fillPicker(); sheet = ManageSheet(self); sheet?.open() }
    @objc func showTransfer() { guard editor != nil else { return }; sheet = TransferSheet(self); sheet?.open() }

    private func toggleAdvanced() { showAdvanced(advancedHeight.constant == 0); UserDefaults.standard.set(advancedHeight.constant > 0, forKey: MainWindow.showAdvanced) }
    func showAdvanced(_ on: Bool) {
        advancedHeight.constant = on ? 176 : 0
        disclosure.title = Names.label(on ? "midiLearnAdvancedOptionsHide" : "midiLearnAdvancedOptionsShow", on ? "Hide Advanced Control Options" : "Show Advanced Control Options")
        disclosure.image = NSImage(systemSymbolName: on ? "chevron.down" : "chevron.right", accessibilityDescription: nil)
        advanced.fill()
    }

    // MARK: rows

    func addRow() {
        guard let e = editor else { return }
        let near = table.selectedRow >= 0 ? table.selectedRow : nil
        choose(e.insert([["midiMessageType": 1, "midiChannel": near.flatMap { e.rows[$0]["midiChannel"] as? Int } ?? 0, "midiData": 0]], after: near))
        showAdvanced(true)
    }
    func addHeading() {
        guard let e = editor, let t = askText("New heading", "", "", ok: "Add"), !t.isEmpty else { return }
        choose(e.insert([["headingTitle": t]], after: table.selectedRow >= 0 ? table.selectedRow : nil))
    }
    @objc func duplicateRows() {
        guard let e = editor, let last = table.selectedRowIndexes.last else { return }
        choose(e.insert(table.selectedRowIndexes.map { e.rows[$0] }, after: last))
    }
    @objc func removeRows() {
        guard let e = editor, let first = table.selectedRowIndexes.first else { return NSSound.beep() }
        e.remove(table.selectedRowIndexes)
        if !e.rows.isEmpty { choose([min(first, e.rows.count - 1)]) }
    }
    func nudge(_ d: Int) {
        guard let e = editor, let a = table.selectedRowIndexes.first, let b = table.selectedRowIndexes.last, d < 0 ? a > 0 : b < e.rows.count - 1 else { return }
        choose(e.move(table.selectedRowIndexes, to: d < 0 ? a - 1 : b + 2))
    }
    private func choose(_ s: IndexSet) {
        table.selectRowIndexes(s, byExtendingSelection: false)
        if let i = s.first { table.scrollRowToVisible(i) }
    }

    @objc private func clicked() {
        let i = table.clickedRow, c = table.clickedColumn
        guard let e = editor, i >= 0, c >= 0, !Row.isHeading(e.rows[i]), NSEvent.modifierFlags.intersection([.command, .shift]).isEmpty else { return }
        let r = e.rows[i]
        switch table.tableColumns[c].identifier.rawValue {
        case "target": pop(targetMenu(r), i, c)
        case "action": pop(actionMenu(r), i, c)
        default: break
        }
    }
    @objc private func doubleClicked() {
        let i = table.clickedRow
        guard let e = editor, i >= 0 else { return }
        if Row.isHeading(e.rows[i]) {
            if let t = askText("Heading", "", e.rows[i]["headingTitle"] as? String ?? "", ok: "Change"), !t.isEmpty { e.set(i, "headingTitle", t) }
        } else if table.clickedColumn >= 0, table.tableColumns[table.clickedColumn].identifier.rawValue == "control" { showAdvanced(true) }
    }
    private func pop(_ m: NSMenu, _ i: Int, _ c: Int) {
        let f = table.frameOfCell(atColumn: c, row: i)
        m.popUp(positioning: m.items.first { $0.state == .on }, at: NSPoint(x: f.minX, y: f.minY), in: table)
    }
    private func entry(_ title: String, _ value: String, on: Bool, _ sel: Selector) -> NSMenuItem {
        let m = NSMenuItem(title: title, action: sel, keyEquivalent: ""); m.target = self; m.representedObject = value; m.state = on ? .on : .off
        return m
    }
    func targetMenu(_ r: Dict) -> NSMenu {
        let m = NSMenu(), now = Row.target(r)
        for t in Names.targets(fader: Row.isFader(r)) { m.addItem(t == "-" ? .separator() : entry(Names.title(t) ?? t, t, on: t == now, #selector(choseTarget(_:)))) }
        if let now, !m.items.contains(where: { $0.representedObject as? String == now }) { m.insertItem(entry(Names.title(now) ?? now, now, on: true, #selector(choseTarget(_:))), at: 0) }
        return m
    }
    func actionMenu(_ r: Dict) -> NSMenu {
        let m = NSMenu(), now = Row.action(r)
        if let t = Row.target(r) {
            for a in Names.actions(target: t, fader: Row.isFader(r)) {
                if a == "-" { m.addItem(.separator()) }
                else if a.hasPrefix("# ") { m.addItem(.sectionHeader(title: String(a.dropFirst(2)))) }
                else { m.addItem(entry(Names.title(t + "." + a) ?? a, a, on: a == now, #selector(choseAction(_:)))) }
            }
            if let now, !m.items.contains(where: { $0.representedObject as? String == now }) { m.insertItem(entry(Row.actionTitle(r), now, on: true, #selector(choseAction(_:))), at: 0) }
            m.addItem(.separator())
        }
        m.addItem(entry("By Key Path…", "", on: false, #selector(typeKeyPath)))
        return m
    }
    @objc private func choseTarget(_ m: NSMenuItem) { if let i = selected, let t = m.representedObject as? String { editor?.setTarget(i, t) } }
    @objc private func choseAction(_ m: NSMenuItem) { if let i = selected, let a = m.representedObject as? String { editor?.setAction(i, a) } }
    @objc private func typeKeyPath() {
        guard let e = editor, let i = selected, let k = askText("Key path", "djay's own name of target and action, such as turntable2.playPause.", e.rows[i]["keyPath"] as? String ?? "", ok: "Change") else { return }
        e.setKeyPath(i, k.trimmingCharacters(in: .whitespaces))
    }

    // MARK: MIDI

    func received(_ m: MidiMsg, from port: String) {
        guard let e = editor, sheet == nil, NSApp.modalWindow == nil else { return }
        guard UserDefaults.standard.bool(forKey: MainWindow.anyDevice) || Files.matches(port: port, e.base) else { return }
        let what = Row.control(["midiMessageType": m.type, "midiData": m.data]) + "  Ch \(m.channel + 1)"
        let into = learnInto; learnInto = nil
        switch e.learn(type: m.type, channel: m.channel, data: m.data, into: into, near: table.selectedRow >= 0 ? table.selectedRow : nil) {
        case .found(let i): if selected != i { choose([i]) }; heard.stringValue = what
        case .added(let i): choose([i]); heard.stringValue = what + "  new"
        case .set(let i): choose([i]); heard.stringValue = what + "  set"
        case .unknown: heard.stringValue = what + "  not in this built-in"
        }
    }

    // MARK: table

    func numberOfRows(in t: NSTableView) -> Int { editor?.rows.count ?? 0 }
    func tableViewSelectionDidChange(_ n: Notification) {
        if let l = learnInto, l != selected { learnInto = nil }
        advanced.fill()
    }
    func tableView(_ t: NSTableView, rowViewForRow i: Int) -> NSTableRowView? {
        let v = RowBack(); v.even = i % 2 == 0; v.heading = editor.map { Row.isHeading($0.rows[i]) } ?? false
        return v
    }
    func tableView(_ t: NSTableView, viewFor c: NSTableColumn?, row i: Int) -> NSView? {
        guard let r = editor?.rows[i], let id = c?.identifier.rawValue else { return nil }
        let v = NSTableCellView()
        func put(_ s: String, _ font: NSFont = T.sans(13), _ color: NSColor = T.ink, chevron: Bool = false) {
            let l = text(s, font, color); l.translatesAutoresizingMaskIntoConstraints = false; v.addSubview(l); v.textField = l
            NSLayoutConstraint.activate([l.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 6), l.centerYAnchor.constraint(equalTo: v.centerYAnchor),
                                         l.trailingAnchor.constraint(lessThanOrEqualTo: v.trailingAnchor, constant: chevron ? -24 : -4)])
            if chevron { icon("chevron.up.chevron.down", T.mu, trailing: true) }
        }
        func icon(_ n: String, _ color: NSColor, trailing: Bool = false) {
            guard let img = NSImage(systemSymbolName: n, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: trailing ? 9 : 11, weight: .medium)) else { return }
            let x = NSImageView(image: img); x.contentTintColor = color; x.translatesAutoresizingMaskIntoConstraints = false; v.addSubview(x)
            x.centerYAnchor.constraint(equalTo: v.centerYAnchor).isActive = true
            (trailing ? x.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -8) : x.centerXAnchor.constraint(equalTo: v.centerXAnchor)).isActive = true
        }
        if Row.isHeading(r) {
            if id == "control" {                         // a heading runs over the whole line, as in djay
                put(r["headingTitle"] as? String ?? "", T.sans(13, .bold), T.ac2)
                v.textField?.lineBreakMode = .byClipping; v.clipsToBounds = false
                v.textField?.setContentCompressionResistancePriority(.required, for: .horizontal)
                v.constraints.filter { $0.firstAttribute == .trailing }.forEach { $0.isActive = false }
            }
            return v
        }
        switch id {
        case "icon": icon(Row.isRotary(r) ? "dial.medium" : Row.isFader(r) ? "slider.vertical.3" : "rectangle.fill", T.fa)
        case "control":
            put(Row.control(r))
            if let ch = r["midiChannel"] as? Int { v.toolTip = "Channel \(ch + 1)" }
        case "target": put(Row.targetTitle(r), T.sans(13), Row.target(r) == nil ? T.fa : T.ink, chevron: true)
        default:
            let k = r["keyPath"] as? String
            put(Row.actionTitle(r), T.sans(13), k == nil ? T.fa : T.ink, chevron: true)
            v.toolTip = [k, (r["condition"] as? String).map { "Condition: " + $0 }].compactMap { $0 }.joined(separator: "\n")
        }
        return v
    }

    func tableView(_ t: NSTableView, pasteboardWriterForRow i: Int) -> NSPasteboardWriting? {
        let p = NSPasteboardItem(); p.setString("\(i)", forType: drag); return p
    }
    func tableView(_ t: NSTableView, validateDrop info: NSDraggingInfo, proposedRow i: Int, proposedDropOperation op: NSTableView.DropOperation) -> NSDragOperation {
        if op == .on { t.setDropRow(i, dropOperation: .above) }
        return info.draggingSource as? NSTableView === t ? .move : []
    }
    func tableView(_ t: NSTableView, acceptDrop info: NSDraggingInfo, row i: Int, dropOperation op: NSTableView.DropOperation) -> Bool {
        let s = IndexSet((info.draggingPasteboard.pasteboardItems ?? []).compactMap { $0.string(forType: drag).flatMap(Int.init) })
        guard let e = editor, !s.isEmpty else { return false }
        choose(e.move(s, to: i)); return true
    }

    // MARK: menu bar

    @objc func undoChange(_ s: Any?) { editor?.undo.undo() }
    @objc func redoChange(_ s: Any?) { editor?.undo.redo() }
    @objc func revealBackups(_ s: Any?) {
        try? FileManager.default.createDirectory(at: Place.backups, withIntermediateDirectories: true)
        NSWorkspace.shared.open(Place.backups)
    }
    func validateMenuItem(_ m: NSMenuItem) -> Bool {
        switch m.action {
        case #selector(undoChange(_:)): return editor?.undo.canUndo ?? false
        case #selector(redoChange(_:)): return editor?.undo.canRedo ?? false
        case #selector(saveDocument(_:)): return editor?.dirty ?? false
        case #selector(removeRows), #selector(duplicateRows): return !table.selectedRowIndexes.isEmpty
        default: return true
        }
    }
}
