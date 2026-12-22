// Advanced.swift: "Show Advanced Control Options": everything a row can hold besides its target and action.
import AppKit

@MainActor
final class Advanced: NSView {
    unowned let win: MainWindow
    init(_ w: MainWindow) { win = w; super.init(frame: .zero); translatesAutoresizingMaskIntoConstraints = false }
    required init?(coder: NSCoder) { fatalError() }

    private func L(_ k: String, _ f: String) -> String { Names.label(k, f) }
    private func name(_ s: String) -> NSTextField { text(s, T.sans(12), T.mu) }

    private func options(_ prefix: String, _ keys: [String], _ standard: String) -> [(String, Any?)] {
        var o: [(String, Any?)] = [(standard, nil)]
        for k in keys { o.append((L(prefix + k, k), k)) }
        return o
    }

    static func number(_ s: String) -> Any? {
        let t = s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        if let i = Int(t) { return i }
        return Double(t)
    }
    static func show(_ v: Any?) -> String { v.map { "\($0)" } ?? "" }

    func fill() {
        subviews.forEach { $0.removeFromSuperview() }
        let e = win.editor, i = win.selected
        guard let e, let i, e.rows.indices.contains(i) else { return put(text("Select a row to see its options.", T.sans(12), T.fa)) }
        let r = e.rows[i]
        if Row.isHeading(r) {
            return put(row([name("Heading"), Field(r["headingTitle"] as? String ?? "", width: 320) { e.set(i, "headingTitle", $0) }]))
        }
        let numeric = { (key: String, hint: String) -> Field in
            Field(Advanced.show(r[key]), hint: hint) { [weak self] s in
                let v = Advanced.number(s)
                if v == nil, !s.trimmingCharacters(in: .whitespaces).isEmpty { NSSound.beep(); self?.fill(); return }
                e.set(i, key, v)
            }
        }
        let parameter = { (key: String) -> Field in
            Field(Advanced.show(r[key]), width: 120) { s in e.set(i, key, Advanced.number(s) ?? (s.isEmpty ? nil : s)) }
        }
        let type = r["midiMessageType"] as? Int ?? 1
        let types: [(String, Any?)] = [(L("midiMessageTypeNoteOnOff", "Note on/off"), 1), (L("midiMessageTypeCC", "Control Change (CC)"), 3), ("Aftertouch", 2), ("Pitch bend", 6)]
        let channels: [(String, Any?)] = (0..<16).map { (n: Int) -> (String, Any?) in (L("midiChannel", "Channel") + " \(n + 1)", n) }
        let data = r["midiData"] as? Int
        let message = row([
            Choice(type == 0 ? types + [("Note off", 0)] : types, type) { v in e.setControl(i, type: v as? Int ?? 1, channel: r["midiChannel"] as? Int ?? 0, data: data ?? 0) },
            Choice(channels, r["midiChannel"] as? Int ?? 0) { v in e.setControl(i, type: type, channel: v as? Int ?? 0, data: data ?? 0) },
            Field(Advanced.show(data), width: 48, hint: "0-127") { [weak self] s in
                guard let n = Int(s), (0...127).contains(n) else { NSSound.beep(); self?.fill(); return }
                e.setControl(i, type: type, channel: r["midiChannel"] as? Int ?? 0, data: n)
            }], spacing: 6)
        let learn = Key(win.learnInto == i ? "Press it now…" : "Learn", main: win.learnInto == i, tip: "The next control you press on the device becomes this row's control") { [weak self] in
            guard let w = self?.win else { return }
            w.learnInto = w.learnInto == i ? nil : i; self?.fill()
        }
        let controlTypes: [(String, Any?)] = options("midiControlType-", ["button", "control", "rotary", "rotary-64", "rotary-absolute"], "Default")
        let modes: [(String, Any?)] = options("midiButtonMode-", ["toggle", "hold", "on", "off"], L("midiButtonMode-default", "Default"))
        let left = grid([
            [name(L("midiLearnMessageLabel", "Message")), row([message, learn])],
            [name(L("midiLearnControlTypeLabel", "Control Type")), Choice(controlTypes, r["controlType"]) { e.set(i, "controlType", $0) }],
            [name(L("midiButtonMode", "Button Mode")), Choice(modes, r["buttonMode"]) { e.set(i, "buttonMode", $0) }],
            [name(L("midiLearnConditionLabel", "Condition")), Field(r["condition"] as? String ?? "", width: 250, hint: "modifier1 == 5") { e.set(i, "condition", $0.isEmpty ? nil : $0) }],
            [name(L("midiLearnActionParameter", "Action Parameter")), row([parameter("actionParameter"), parameter("actionParameter2"), parameter("actionParameter3")], spacing: 6)],
        ])
        let pickup: [(String, Any?)] = [("Default", nil), ("On", true), ("Off", false)]
        let middle = grid([
            [name("SHIFT"), Switch("", r["modifier"] as? Bool == true) { e.set(i, "modifier", $0 ? true : nil) }],
            [name(L("Invert", "Invert")), Switch("", r["flipped"] as? Bool == true) { e.set(i, "flipped", $0 ? true : nil) }],
            [name(L("Suppress Auto-Select", "Suppress Auto-Select")), Switch("", r["suppressAutoSelect"] as? Bool == true) { e.set(i, "suppressAutoSelect", $0 ? true : nil) }],
            [name(L("midiPickupMode", "Pickup Mode")), row([Choice(pickup, r["pickupMode"]) { e.set(i, "pickupMode", $0) }, name("Group"), numeric("pickupGroupIndex", "none")], spacing: 6)],
            [name(L("midiLearnSensitivity", "Speed")), row([numeric("rotarySensitivity", "default"), name(L("midiLearnAcceleration", "Reaction")), numeric("rotaryAcceleration", "50")], spacing: 6)],
        ])

        let o = r["output"] as? Dict
        var lines: [[NSView]] = [[name(L("midiLearnMidiOutLabel", "MIDI Out")), Switch("", o != nil) { e.set(i, "output", $0 ? Dict() : nil) }]]
        if let o {
            let out = { (key: String, hint: String) -> Field in
                Field(Advanced.show(o[key]), width: 56, hint: hint) { [weak self] s in
                    let v = Advanced.number(s)
                    if v == nil, !s.isEmpty { NSSound.beep(); self?.fill(); return }
                    e.setOutput(i, key, v)
                }
            }
            let same: [(String, Any?)] = [("Same as control", nil)]
            lines += [
                [name(L("midiType", "Type")), row([Choice(same + types, o["midiMessageType"]) { e.setOutput(i, "midiMessageType", $0) },
                                                   Choice(same + channels, o["midiChannel"]) { e.setOutput(i, "midiChannel", $0) }], spacing: 6)],
                [name("Number"), row([out("midiData", "same"), name(L("Invert", "Invert")), Switch("", o["flipped"] as? Bool == true) { e.setOutput(i, "flipped", $0 ? true : nil) }], spacing: 6)],
                [name("Min / Max"), row([out("midiMinValue", "0"), out("midiMaxValue", "127"), name("Disabled"), out("midiDisabledValue", "none")], spacing: 6)],
                [name(L("midiLearnControlTypeLabel", "Control Type")), Choice([("Default", nil), ("Button, blinking", "button-blinking"), (L("midiControlType-control", "Fader / Knob"), "control")], o["controlType"]) { e.setOutput(i, "controlType", $0) }],
            ]
        }
        let raw = Key("Whole Row…", tip: "The row as it stands in the file, every key editable") { [weak self] in self?.editRaw(i) }
        lines.append([name("Everything"), raw])
        let columns = row([left, middle, grid(lines)], spacing: 34)
        columns.alignment = .top
        put(columns)
    }

    private func grid(_ v: [[NSView]]) -> NSGridView {
        let g = NSGridView(views: v)
        g.rowSpacing = 6; g.columnSpacing = 10; g.column(at: 0).xPlacement = .trailing; g.rowAlignment = .none
        for r in 0..<g.numberOfRows { g.row(at: r).yPlacement = .center }
        g.translatesAutoresizingMaskIntoConstraints = false
        return g
    }
    private func put(_ v: NSView) {
        addSubview(v)
        NSLayoutConstraint.activate([v.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4), v.topAnchor.constraint(equalTo: topAnchor, constant: 6)])
    }

    private func editRaw(_ i: Int) {
        guard let e = win.editor, let d = try? Files.bytes(Row.clean(e.rows[i])) else { return }
        let scroll = NSTextView.scrollableTextView(); scroll.frame = NSRect(x: 0, y: 0, width: 520, height: 300)
        let t = scroll.documentView as! NSTextView
        t.string = String(decoding: d, as: UTF8.self); t.font = T.mono(12); t.isAutomaticQuoteSubstitutionEnabled = false; t.isAutomaticDashSubstitutionEnabled = false
        guard ask("Whole row", "As it stands in the file.", ["Change", Names.label("Cancel", "Cancel")], extra: scroll) == 0 else { return }
        attempt {
            guard let new = try PropertyListSerialization.propertyList(from: Data(t.string.utf8), format: nil) as? Dict else { throw Refused("This is not a row.") }
            e.replace(i, new)
        }
    }
}
