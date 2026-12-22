// djay Pro Settings Editor (Mantra): djay Pro's MIDI configurations edited outside djay, the way djay's own editor does.
// Marko, 22.12.2026: "it works the same way as original editor in djay Pro. Everything is the same, just as external and
// work outside of djay Pro without opening it."
import AppKit

let VERSION = 3
let APP_NAME = "djay Pro Settings Editor (Mantra)"

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static func main() {
        let args = CommandLine.arguments
        if args.contains("--version") { print(VERSION); return }
        if let i = args.firstIndex(of: "--selftest") { exit(SelfTest.run(files: args.count > i + 1 ? args[i + 1] : nil)) }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        app.run()
        _ = delegate
    }

    var win: MainWindow!
    let midi = Midi()

    func applicationDidFinishLaunching(_ n: Notification) {
        win = MainWindow()
        buildMenu()
        win.showWindow(nil)
        // DJAYMAP_QUIET (tests): the window opens behind the others and nothing is asked
        if ProcessInfo.processInfo.environment["DJAYMAP_QUIET"] == nil {
            NSApp.activate(ignoringOtherApps: true)
            Updater.checkAtStart()
        }
        midi.onReceive = { [weak self] m, port in MainActor.assumeIsolated { self?.win.received(m, from: port) } }
        midi.start()
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ s: NSApplication) -> NSApplication.TerminateReply { win.canQuit() ? .terminateNow : .terminateCancel }
    @objc func checkUpdates(_ s: Any?) { Updater.checkAtStart(delay: 0, manual: true) }

    private func buildMenu() {
        let main = NSMenu()
        func menu(_ title: String, _ items: [(String, Selector?, String, AnyObject?)]) {
            let m = NSMenu(title: title), top = NSMenuItem()
            for (t, a, k, target) in items {
                if t == "-" { m.addItem(.separator()); continue }
                let i = NSMenuItem(title: t, action: a, keyEquivalent: k); i.target = target; m.addItem(i)
            }
            top.submenu = m; main.addItem(top)
        }
        menu(APP_NAME, [("About \(APP_NAME)", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), "", nil),
                        ("Check for Updates…", #selector(checkUpdates(_:)), "", self), ("-", nil, "", nil),
                        ("Hide", #selector(NSApplication.hide(_:)), "h", nil), ("Quit", #selector(NSApplication.terminate(_:)), "q", nil)])
        menu("File", [("Save", #selector(MainWindow.saveDocument(_:)), "s", win), ("Transfer…", #selector(MainWindow.showTransfer), "t", win),
                      ("Edit Configurations…", #selector(MainWindow.showManage), "e", win), ("-", nil, "", nil),
                      ("Show Backups", #selector(MainWindow.revealBackups(_:)), "", win), ("Close", #selector(NSWindow.performClose(_:)), "w", nil)])
        menu("Edit", [("Undo", #selector(MainWindow.undoChange(_:)), "z", win), ("Redo", #selector(MainWindow.redoChange(_:)), "Z", win), ("-", nil, "", nil),
                      ("Cut", #selector(NSText.cut(_:)), "x", nil), ("Copy", #selector(NSText.copy(_:)), "c", nil), ("Paste", #selector(NSText.paste(_:)), "v", nil),
                      ("Select All", #selector(NSText.selectAll(_:)), "a", nil), ("-", nil, "", nil),
                      ("Duplicate Rows", #selector(MainWindow.duplicateRows), "d", win), ("Delete Rows", #selector(MainWindow.removeRows), "", win)])
        NSApp.mainMenu = main
    }
}
