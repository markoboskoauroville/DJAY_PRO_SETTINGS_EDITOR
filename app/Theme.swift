// Theme.swift: the Mantra Production COPPER tokens and the few controls the window is made of.
import AppKit

extension NSColor {
    convenience init(_ hex: Int) {
        self.init(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
}

enum T {
    static let bg = NSColor(0x171411), sf = NSColor(0x1e1a16), rs = NSColor(0x28221c), hi = NSColor(0x3a3027), ln = NSColor(0x3b3229)
    static let ink = NSColor(0xf3ecdf), mu = NSColor(0xa5998a), fa = NSColor(0x7d7266)
    static let ac = NSColor(0xe9853b), ac2 = NSColor(0xffb56b), on = NSColor(0x33D17A), er = NSColor(0xff6f5b)
    static func sans(_ s: CGFloat, _ w: NSFont.Weight = .regular) -> NSFont { .systemFont(ofSize: s, weight: w) }
    static func mono(_ s: CGFloat, _ w: NSFont.Weight = .regular) -> NSFont { .monospacedSystemFont(ofSize: s, weight: w) }
}

@MainActor
func text(_ s: String, _ font: NSFont = T.sans(13), _ color: NSColor = T.ink) -> NSTextField {
    let t = NSTextField(labelWithString: s)
    t.font = font; t.textColor = color; t.lineBreakMode = .byTruncatingTail
    t.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    return t
}

/// A small dark key; the main one is copper.
@MainActor
final class Key: NSButton {
    private var run: (() -> Void)?
    var main = false { didSet { needsDisplay = true } }
    convenience init(_ title: String, main: Bool = false, symbol: String? = nil, tip: String? = nil, _ run: @escaping () -> Void) {
        self.init(frame: .zero)
        self.title = title; self.main = main; self.run = run
        if let symbol { image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip ?? title); imagePosition = title.isEmpty ? .imageOnly : .imageLeading }
        toolTip = tip; setAccessibilityLabel(title.isEmpty ? tip : title)
        isBordered = false; target = self; action = #selector(fire)
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 26).isActive = true
    }
    @objc private func fire() { run?() }
    private var words: NSAttributedString {
        NSAttributedString(string: title, attributes: [.font: T.sans(12.5, main ? .semibold : .regular),
            .foregroundColor: !isEnabled ? T.fa : main ? T.bg : T.ink])
    }
    override var intrinsicContentSize: NSSize {
        let w = title.isEmpty ? 0 : ceil(words.size().width)
        return NSSize(width: w + (image == nil ? 28 : title.isEmpty ? 30 : 46), height: 26)
    }
    override var title: String { didSet { invalidateIntrinsicContentSize(); needsDisplay = true } }
    override func draw(_ r: NSRect) {
        let p = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 7, yRadius: 7)
        (main && isEnabled ? (isHighlighted ? T.ac2 : T.ac) : isHighlighted ? T.hi : T.rs).setFill(); p.fill()
        if !(main && isEnabled) { T.ln.setStroke(); p.stroke() }
        let s = title.isEmpty ? .zero : words.size()
        var x = (bounds.width - s.width) / 2
        if let image {
            let tint: NSColor = !isEnabled ? T.fa : main ? T.bg : T.ac2
            let i = image.withSymbolConfiguration(.init(pointSize: 12, weight: .medium).applying(.init(paletteColors: [tint]))) ?? image
            if title.isEmpty { x = (bounds.width - i.size.width) / 2 } else { x += 9 }
            i.draw(in: NSRect(x: title.isEmpty ? x : x - i.size.width - 5, y: (bounds.height - i.size.height) / 2, width: i.size.width, height: i.size.height),
                   from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        if !title.isEmpty { words.draw(at: NSPoint(x: x, y: (bounds.height - s.height) / 2)) }
    }
}

/// On is green, off is white.
@MainActor
final class Switch: NSButton {
    private var run: ((Bool) -> Void)?
    convenience init(_ label: String, _ on: Bool, _ run: @escaping (Bool) -> Void) {
        self.init(frame: .zero)
        setButtonType(.toggle); isBordered = false; title = label; state = on ? .on : .off; self.run = run
        setAccessibilityLabel(label); target = self; action = #selector(fire)
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 22).isActive = true
    }
    @objc private func fire() { needsDisplay = true; run?(state == .on) }
    private var words: NSAttributedString { NSAttributedString(string: title, attributes: [.font: T.sans(12), .foregroundColor: isEnabled ? T.ink : T.fa]) }
    override var intrinsicContentSize: NSSize { NSSize(width: 36 + ceil(words.size().width), height: 22) }
    override func draw(_ r: NSRect) {
        let on = state == .on, box = NSRect(x: 1, y: bounds.midY - 7, width: 26, height: 14)
        (on ? T.on : NSColor.white).withAlphaComponent(isEnabled ? 1 : 0.35).setFill()
        NSBezierPath(roundedRect: box, xRadius: 7, yRadius: 7).fill()
        T.bg.setFill()
        NSBezierPath(ovalIn: NSRect(x: on ? box.maxX - 12 : box.minX + 2, y: box.minY + 2, width: 10, height: 10)).fill()
        let s = words.size(); words.draw(at: NSPoint(x: 34, y: (bounds.height - s.height) / 2))
    }
}

/// A pop-up of (title, value) pairs.
@MainActor
final class Choice: NSPopUpButton {
    private var run: ((Any?) -> Void)?
    private var values: [Any?] = []
    convenience init(_ items: [(String, Any?)], _ current: Any?, _ run: @escaping (Any?) -> Void) {
        self.init(frame: .zero, pullsDown: false)
        values = items.map(\.1)
        menu?.autoenablesItems = false
        for i in items { menu?.addItem(NSMenuItem(title: i.0, action: nil, keyEquivalent: "")) }
        if let i = values.firstIndex(where: { equal($0, current) }) { selectItem(at: i) }
        else { values.append(current); menu?.addItem(NSMenuItem(title: "\(current ?? "")", action: nil, keyEquivalent: "")); selectItem(at: values.count - 1) }
        controlSize = .small; font = T.sans(12); self.run = run
        target = self; action = #selector(fire)
        translatesAutoresizingMaskIntoConstraints = false
    }
    var value: Any? { values.indices.contains(indexOfSelectedItem) ? values[indexOfSelectedItem] : nil }
    @objc private func fire() { run?(value) }
}

/// A text field that reports when the text was really changed (Return or leaving it).
@MainActor
final class Field: NSTextField, NSTextFieldDelegate {
    private var run: ((String) -> Void)?
    private var last = ""
    convenience init(_ s: String, width: CGFloat = 70, hint: String = "", _ run: @escaping (String) -> Void) {
        self.init(frame: .zero)
        stringValue = s; last = s; placeholderString = hint; self.run = run; delegate = self
        font = T.mono(12); controlSize = .small; bezelStyle = .roundedBezel
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: width).isActive = true
    }
    func controlTextDidEndEditing(_ n: Notification) {
        guard stringValue != last else { return }
        last = stringValue; run?(stringValue)
    }
}

@MainActor
func row(_ v: [NSView], spacing: CGFloat = 8) -> NSStackView {
    let s = NSStackView(views: v); s.orientation = .horizontal; s.spacing = spacing; s.alignment = .centerY
    s.translatesAutoresizingMaskIntoConstraints = false
    return s
}
@MainActor
func column(_ v: [NSView], spacing: CGFloat = 6) -> NSStackView {
    let s = NSStackView(views: v); s.orientation = .vertical; s.spacing = spacing; s.alignment = .leading
    s.translatesAutoresizingMaskIntoConstraints = false
    return s
}
@MainActor
func gap() -> NSView {
    let v = NSView(); v.setContentHuggingPriority(.init(1), for: .horizontal); v.setContentCompressionResistancePriority(.init(1), for: .horizontal)
    return v
}

/// Ask with buttons; returns the index of the one pressed.
@MainActor
func ask(_ title: String, _ info: String, _ buttons: [String], extra: NSView? = nil) -> Int {
    let a = NSAlert(); a.messageText = title; a.informativeText = info
    buttons.forEach { a.addButton(withTitle: $0) }
    if let extra { a.accessoryView = extra; a.window.initialFirstResponder = extra }
    return a.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
}
@MainActor
func askText(_ title: String, _ info: String, _ value: String, ok: String) -> String? {
    let f = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24)); f.stringValue = value
    return ask(title, info, [ok, Names.label("Cancel", "Cancel")], extra: f) == 0 ? f.stringValue : nil
}
@MainActor
func attempt(_ f: () throws -> Void) {
    do { try f() } catch { _ = ask("Not done", error.localizedDescription, ["OK"]) }
}
