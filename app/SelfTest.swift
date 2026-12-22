// SelfTest.swift: `<app binary> --selftest [folder of COPIES]`: the app's own code against real files, nothing real written.
// Everything happens in a temporary folder: the given files are copied there first. Without a folder (on GitHub, where
// there is no djay) a small made-up configuration is used. Prints one JSON object; exit code 0 = all passed.
import AppKit
import CoreMIDI

@MainActor
enum SelfTest {
    static var results: [(String, Bool, String)] = []
    static func check(_ name: String, _ detail: String = "", _ f: () throws -> Bool) {
        do { results.append((name, try f(), detail)) } catch { results.append((name, false, "\(error.localizedDescription)")) }
    }

    static let sample: Dict = [
        "USBID": 1, "endpointName": ["Test Device"], "uuid": "TEST", "version": 2, "schemeVersion": 1,
        "controls": [["headingTitle": "Deck 1 - Basics"],
                     ["keyPath": "turntable1.playPause", "midiChannel": 1, "midiData": 7, "midiMessageType": 1, "output": Dict()],
                     ["keyPath": "turntable1.lowEQ", "midiChannel": 1, "midiData": 2, "midiMessageType": 3, "rotarySensitivity": 5.0]] as [Dict]]

    static func run(files: String?) -> Int32 {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("djayedit-selftest-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: tmp) }
        Place.user = tmp.appendingPathComponent("maps"); Place.backups = tmp.appendingPathComponent("support/Backups")
        Place.settings = tmp.appendingPathComponent("settings.plist").path
        Files.djayRunning = { false }
        try? fm.createDirectory(at: Place.user, withIntermediateDirectories: true)
        if let files {
            for u in (try? fm.contentsOfDirectory(at: URL(fileURLWithPath: files), includingPropertiesForKeys: nil)) ?? [] where u.pathExtension == Place.ext {
                try? fm.copyItem(at: u, to: Place.user.appendingPathComponent(u.lastPathComponent))
            }
        } else {
            for n in ["Sample A", "Sample B"] { try? Files.bytes(sample).write(to: Config.user(n).url) }
        }
        let all = Files.userConfigs()
        check("files found", "\(all.count)") { all.count >= 2 }
        guard all.count >= 2 else { return report() }

        var same = 0
        for c in all {
            check("round trip: \(c.name)") {
                let before = try Data(contentsOf: c.url), d = try Files.load(c.url)
                try Files.write(d, to: c.url)
                let after = try Data(contentsOf: c.url)
                if before == after { same += 1 } else if (d["editor"] as? String)?.hasPrefix("djay") == true { throw Refused("not byte for byte what djay wrote") }
                return equal(try Files.load(c.url), d)
            }
        }
        results.append(("byte for byte", same > 0, "\(same) of \(all.count)"))

        let a = all.first { $0.name == "DJControl Mix Ultra (app)" } ?? all[0]
        let b = all.first { $0.name == "Mantra" } ?? all[1]
        check("edit, save, undo, backup") {
            let original = try Data(contentsOf: b.url), e = try Editor(b)
            guard let i = e.rows.firstIndex(where: { ($0["keyPath"] as? String)?.hasSuffix(".playPause") == true }) else { return false }
            let was = e.rows[i], n = e.rows.count
            e.setTarget(i, "turntable3"); e.setAction(i, "reverse"); e.setControl(i, type: 3, channel: 9, data: 99); e.set(i, "condition", "modifier1 == 5")
            let added = e.insert([["headingTitle": "Added"], ["midiMessageType": 1, "midiChannel": 0, "midiData": 1]], after: nil)
            e.move(added, to: 0)
            guard e.dirty, let copy = try e.save(), !e.dirty else { return false }
            let r = (try Files.load(b.url)["controls"] as? [Dict]) ?? []
            guard r.count == n + 2, r[0]["headingTitle"] as? String == "Added", r[i + 2]["keyPath"] as? String == "turntable3.reverse",
                  r[i + 2]["midiData"] as? Int == 99, r[i + 2]["condition"] as? String == "modifier1 == 5", equal(r[i + 2]["output"], was["output"]) else { return false }
            guard try Data(contentsOf: copy) == original else { return false }
            while e.undo.canUndo { e.undo.undo() }
            try e.save()
            return try Data(contentsOf: b.url) == original
        }
        check("a target without an action is not written") {
            let e = try Editor(b), i = e.rows.firstIndex { $0["keyPath"] != nil }!
            e.setTarget(i, "no such target")
            return Row.target(e.rows[i]) == "no such target" && e.document["controls"].map { (($0 as! [Dict])[i]).keys.contains(Row.pending) } == false
        }
        check("transfer everything") {
            let A = try Files.load(a.url), B = try Files.load(b.url), new = Files.transfer(A, onto: B)
            try Files.write(new, to: b.url)
            let r = try Files.load(b.url)
            return equal(r["controls"], A["controls"]) && ["USBID", "endpointName", "uuid", "version", "name"].allSatisfy { equal(r[$0], B[$0]) }
        }
        check("transfer some rows") {
            let r1: Dict = ["keyPath": "mixer.crossfade", "midiChannel": 15, "midiData": 126, "midiMessageType": 3]
            var r2 = (try Files.load(b.url)["controls"] as! [Dict]).first { !Row.isHeading($0) }!
            r2["keyPath"] = "mixer.masterLevel"
            let B = try Files.load(b.url), n = (B["controls"] as! [Dict]).filter { !Row.isHeading($0) && Row.identity($0) == Row.identity(r2) }.count
            let r = Files.transfer(rows: [r1, r2], onto: B, heading: "From test")["controls"] as! [Dict]
            return r.count == (B["controls"] as! [Dict]).count - n + 3 && equal(r.last, r1) && r.contains { equal($0, r2) } && r[r.count - 2]["headingTitle"] as? String == "From test"
        }
        check("rename, delete, names in use") {
            let c = Config.user("Self Test"); try Files.write(sample, to: c.url)
            let d = try Files.rename(c, to: "Self Test 2")
            var refused = false; do { try Files.checkName("self test 2") } catch { refused = true }
            try Files.delete(d)
            return refused && !FileManager.default.fileExists(atPath: d.url.path) && !FileManager.default.fileExists(atPath: c.url.path)
        }
        check("never inside an app") {
            let app = tmp.appendingPathComponent("X.app"); try fm.createDirectory(at: app, withIntermediateDirectories: true)
            do { try Files.write(sample, to: app.appendingPathComponent("a.djayMidiMapping")); return false } catch { return error is Refused }
        }
        check("stand-in for a built-in, and back (scratch settings, names with š and ž)") {
            let k = "Test Device.midiConfiguration", old = "/old/Božić – staro", c = Config.user("Božićni koncert")
            try Files.write(sample, to: c.url); defer { try? Files.delete(c) }
            shell("/usr/bin/defaults", ["write", Place.settings, k, "-string", old]); shell("/usr/bin/defaults", ["write", Place.settings, k + ".wasBuiltIn", "-bool", "YES"])
            try StandIn.use(c, for: "Test Device")
            guard StandIn.get(k) == Place.asDjayStores(c.url), StandIn.get(k + ".wasBuiltIn") == nil else { return false }
            try StandIn.back("Test Device")
            return StandIn.get(k) == old && StandIn.get(k + ".wasBuiltIn") == "1" && StandIn.saved.isEmpty
        }
        check("stand-in refused while djay runs, nothing written") {
            let k = "Test Device.midiConfiguration"
            shell("/usr/bin/defaults", ["write", Place.settings, k, "-string", "/old/path"])
            Files.djayRunning = { true }; defer { Files.djayRunning = { false } }
            var refused = 0
            do { try StandIn.use(b, for: "Test Device") } catch is Refused { refused += 1 }
            let untouched = StandIn.get(k) == "/old/path" && StandIn.saved.isEmpty
            Files.djayRunning = { false }; try StandIn.use(b, for: "Test Device"); Files.djayRunning = { true }
            do { try StandIn.back("Test Device") } catch is Refused { refused += 1 }
            let stays = StandIn.get(k) == Place.asDjayStores(b.url) && StandIn.saved["Test Device"]?["path"] == "/old/path"
            Files.djayRunning = { false }; try StandIn.back("Test Device")
            return refused == 2 && untouched && stays && StandIn.get(k) == "/old/path"
        }
        check("a backup of the old file before every write, rename and delete") {
            func backups() -> Set<String> { Set((try? fm.contentsOfDirectory(atPath: Place.backups.path)) ?? []) }
            func kept(_ c: Config, _ f: () throws -> Void) throws -> Bool {
                let old = try Data(contentsOf: c.url), before = backups(); try f()
                let new = backups().subtracting(before)
                return new.count == 1 && (try? Data(contentsOf: Place.backups.appendingPathComponent(new.first!).appendingPathComponent(c.url.lastPathComponent))) == old
            }
            let c = Config.user("Backup Test"), d = Config.user("Backup Test 2"); try Files.write(sample, to: c.url)
            var other = sample; other["version"] = 3
            return try kept(c) { try Files.write(other, to: c.url) } && kept(c) { _ = try Files.rename(c, to: d.name) } && kept(d) { try Files.delete(d) }
        }
        updater(tmp)
        if Names.available {
            check("names and menus from the installed djay") {
                Names.title("turntable2") == "Deck 2" && Names.title("turntable2.playPause") == "Play / Pause" && Names.title("turntableSelected.playPause") == "Play / Pause"
                    && Names.actions(target: "turntable1", fader: false).count > 100 && Names.targets(fader: true).contains("mixer")
            }
            if let u = Files.builtins().first(where: { $0.config.name == "Hercules DJControl Mix Ultra" }) {
                check("a built-in is edited as a copy") {
                    let before = try Data(contentsOf: u.config.url), e = try Editor(u.config)
                    e.setTarget(1, "turntable3")
                    let taken = e.changedOutside; try Files.write(sample, to: e.config.url); let nowTaken = e.changedOutside   // somebody took the name
                    try e.save()
                    let after = try Data(contentsOf: u.config.url)
                    return !e.config.builtin && !taken && nowTaken && e.config.name.hasPrefix("Hercules DJControl Mix Ultra Edit") && fm.fileExists(atPath: e.config.url.path) && after == before
                }
            }
        }
        learn(b)
        window(b)
        return report()
    }

    /// The start check against a stand-in for gh whose first lookup fails, as on 22.12.2026: the question must still come.
    static func updater(_ tmp: URL) {
        let fm = FileManager.default, dir = tmp.appendingPathComponent("updater"), name = (Bundle.main.bundlePath as NSString).lastPathComponent
        let app = dir.appendingPathComponent(name), gh = dir.appendingPathComponent("gh"), count = dir.appendingPathComponent("lookups")
        let old = (Updater.gh, Updater.cache, Updater.onNewer)
        defer { (Updater.gh, Updater.cache, Updater.onNewer) = old }
        var asked: [Int] = []
        check("update question comes although the first lookup fails") {
            try fm.createDirectory(at: app, withIntermediateDirectories: true); try Data("x".utf8).write(to: app.appendingPathComponent("x"))
            let sh = """
            #!/bin/sh
            if [ "$2" = download ]; then exec /usr/bin/ditto -c -k --keepParent "\(app.path)" "$9/app.zip"; fi
            echo x >> "\(count.path)"
            [ $(wc -l < "\(count.path)") -gt 1 ] || exit 1
            echo '{"tagName":"v\(VERSION + 1)","name":"","body":"test"}'
            """
            try Data(sh.utf8).write(to: gh); try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: gh.path)
            Updater.gh = gh.path; Updater.cache = dir.appendingPathComponent("cache"); Updater.onNewer = { v, _, _ in asked.append(v) }
            Updater.checkAtStart(delay: 0, retries: [0.2, 0.2])
            let end = Date().addingTimeInterval(10)
            while asked.isEmpty, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
            RunLoop.main.run(until: Date().addingTimeInterval(0.5))       // and only once
            return asked == [VERSION + 1]
        }
    }

    /// A real virtual CoreMIDI source, private to this process: djay and other programs do not see it.
    /// Channel 16, note 126 and CC 125: nothing uses them.
    static func learn(_ c: Config) {
        var client = MIDIClientRef(), src = MIDIEndpointRef()
        guard MIDIClientCreateWithBlock("selftest" as CFString, &client, nil) == noErr,
              MIDISourceCreate(client, "DJControl Mix Ultra TEST" as CFString, &src) == noErr else {
            results.append(("MIDI learn", false, "no virtual source on this machine")); return
        }
        defer { MIDIEndpointDispose(src); MIDIClientDispose(client) }
        MIDIObjectSetIntegerProperty(src, kMIDIPropertyPrivate, 1)
        guard let e = try? Editor(c) else { return }
        let midi = Midi(); var got: [Editor.Learned] = [], ports: Set<String> = [], into: Int?
        midi.onReceive = { m, port in
            guard port == "selftest source" else { return }
            ports.insert(port); got.append(e.learn(type: m.type, channel: m.channel, data: m.data, into: into)); into = nil
        }
        midi.start(); midi.connect(src, name: "selftest source")
        func send(_ b: [UInt8]) {
            var l = MIDIPacketList(); let p = MIDIPacketListInit(&l)
            _ = MIDIPacketListAdd(&l, MemoryLayout<MIDIPacketList>.size, p, 0, b.count, b)
            MIDIReceived(src, &l); RunLoop.main.run(until: Date().addingTimeInterval(0.25))
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        let n = e.rows.count
        send([0x9F, 126, 100]); send([0x8F, 126, 0]); send([0x9F, 126, 100]); into = n; send([0xBF, 125, 64])
        let last = e.rows.last ?? [:]
        let ok = got == [.added(n), .found(n), .set(n)] && last["midiMessageType"] as? Int == 3 && last["midiChannel"] as? Int == 15 && last["midiData"] as? Int == 125
        results.append(("MIDI learn through a virtual source", ok, "\(got)"))
    }

    /// The real window on the copies (never shown): opens a file, fills the table and the advanced options, builds the menus.
    static func window(_ c: Config) {
        _ = NSApplication.shared
        let w = MainWindow(); w.load(c)
        guard let e = w.editor, let i = e.rows.firstIndex(where: { $0["keyPath"] != nil }) else { results.append(("window", false, "nothing opened")); return }
        w.table.selectRowIndexes([i], byExtendingSelection: false)
        w.showAdvanced(true)
        w.window?.contentView?.layoutSubtreeIfNeeded()
        let cell = w.table.view(atColumn: 3, row: i, makeIfNecessary: true) as? NSTableCellView
        let ok = w.table.numberOfRows == e.rows.count && cell?.textField?.stringValue == Row.actionTitle(e.rows[i]) && !w.actionMenu(e.rows[i]).items.isEmpty
        results.append(("window: table, cells and menus", ok, "\(e.rows.count) rows"))
        shot(w.window, "advanced")
        if Names.available {                         // the same menu entries a click chooses, then the same save as Done
            func pick(_ m: NSMenu, _ value: String) { if let n = m.items.firstIndex(where: { $0.representedObject as? String == value }) { m.performActionForItem(at: n) } }
            pick(w.targetMenu(e.rows[i]), "turntable4"); w.table.selectRowIndexes([i], byExtendingSelection: false)
            pick(w.actionMenu(e.rows[i]), Row.isFader(e.rows[i]) ? "highEQ" : "reverse")
            let want = "turntable4." + (Row.isFader(e.rows[i]) ? "highEQ" : "reverse"), saved = w.save()
            let r = ((try? Files.load(c.url))?["controls"] as? [Dict]) ?? []
            let title = (w.table.view(atColumn: 3, row: i, makeIfNecessary: true) as? NSTableCellView)?.textField?.stringValue ?? ""
            results.append(("window: an edit through the menus is in the file", saved && r.indices.contains(i) && r[i]["keyPath"] as? String == want && title == Names.title(want), "\(want) = \(title)"))
            shot(w.window, "edited")
        }
        let m = ManageSheet(w); shot(m.window, "manage")
        w.table.selectRowIndexes(IndexSet(i..<min(i + 3, e.rows.count)), byExtendingSelection: false)
        let t = TransferSheet(w); shot(t.window, "transfer"); t.show(builtin: true); shot(t.window, "transfer-built-in")
    }

    /// Pictures of the app's own windows, only when asked: DJAYMAP_SHOTS=<folder>.
    static func shot(_ w: NSWindow?, _ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["DJAYMAP_SHOTS"], let v = w?.contentView?.superview else { return }
        v.layoutSubtreeIfNeeded()
        guard let b = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: b)
        try? b.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
    }

    static func report() -> Int32 {
        let bad = results.filter { !$0.1 }
        let j: Dict = ["version": VERSION, "passed": results.count - bad.count, "failed": bad.count, "djay": Names.available,
                       "tests": results.map { ["name": $0.0, "ok": $0.1, "detail": $0.2] as Dict }]
        print(String(decoding: (try? JSONSerialization.data(withJSONObject: j, options: [.prettyPrinted, .sortedKeys])) ?? Data(), as: UTF8.self))
        return bad.isEmpty ? 0 : 1
    }
}
