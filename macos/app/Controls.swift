import AppKit

extension NSColor {
    convenience init(_ rgb: Int) {
        self.init(
            srgbRed: CGFloat(rgb >> 16 & 255) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
            blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }
    convenience init(_ r: Int, _ g: Int, _ b: Int) { self.init(r << 16 | g << 8 | b) }
}

enum Skin {
    static let background = NSColor(15, 16, 19), panel = NSColor(22, 23, 27), border = NSColor(58, 58, 64),
        text = NSColor(202, 201, 206), muted = NSColor(128, 126, 135), logoText = NSColor(238, 235, 232),
        field = NSColor(100, 100, 100)
    static var accent = NSColor(0xE0A189)
    static let font = NSFont(name: "Tahoma", size: 11) ?? .systemFont(ofSize: 11)
    // Consolas comes with Microsoft Office only; Menlo at this size has the same letter width.
    static let logo =
        NSFont(name: "Consolas-Bold", size: 18) ?? NSFont(name: "Menlo-Bold", size: 16.5)
        ?? .boldSystemFont(ofSize: 18)

    static func width(_ text: String, _ font: NSFont = font) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }

    static func text(_ text: String, _ rect: NSRect, _ color: NSColor, _ alignment: NSTextAlignment = .left) {
        let style = NSMutableParagraphStyle()
        style.alignment = alignment
        style.lineBreakMode = .byTruncatingTail
        let height = ceil(font.ascender - font.descender)
        (text as NSString).draw(
            with: NSRect(
                x: rect.minX, y: rect.minY + floor((rect.height - height) / 2), width: rect.width,
                height: height),
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
            attributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
    }

    static func drawLogo(_ block: NSRect) {
        let whole = width("autocat", logo), x = block.minX + floor((block.width - whole) / 2)
        let word = NSMutableAttributedString(
            string: "auto", attributes: [.font: logo, .foregroundColor: logoText])
        word.append(NSAttributedString(string: "cat", attributes: [.font: logo, .foregroundColor: accent]))
        word.draw(at: NSPoint(x: x, y: block.minY))
    }

    // A one-pixel outline covering the same pixels as GDI's DrawRectangle.
    static func outline(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ color: NSColor) {
        color.setStroke()
        NSBezierPath(rect: NSRect(x: x + 0.5, y: y + 0.5, width: width, height: height)).stroke()
    }

    static func gradient(_ rect: NSRect, _ top: NSColor, _ bottom: NSColor) {
        // Flipped views: 90 runs top to bottom.
        NSGradient(starting: top, ending: bottom)?.draw(in: rect, angle: 90)
    }

    static func hex(_ rgb: Int) -> String { String(format: "%06X", rgb) }

    static func parse(_ text: String) -> Int? {
        let t = text.trimmingCharacters(in: .whitespaces).drop { $0 == "#" }
        guard t.count == 6, t.allSatisfy(\.isHexDigit) else { return nil }
        return Int(t, radix: 16)
    }
}

// What every control shares: top-left origin, keyboard focus, and acting on the first click.
class Micro: NSView {
    var title = "" { didSet { if title != oldValue { needsDisplay = true } } }
    private(set) var hover = false
    var tracksHover: Bool { false }
    var hand: Bool { false }
    var focused: Bool { window?.isKeyWindow == true && window?.firstResponder === self }

    init(_ title: String, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) {
        super.init(frame: NSRect(x: x, y: y, width: width, height: height))
        self.title = title
        focusRingType = .none
        setAccessibilityElement(true)
    }
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func becomeFirstResponder() -> Bool {
        needsDisplay = true
        return true
    }
    override func resignFirstResponder() -> Bool {
        needsDisplay = true
        return true
    }
    override func accessibilityLabel() -> String? { title }
    func position(_ event: NSEvent) -> NSPoint { convert(event.locationInWindow, from: nil) }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        if tracksHover {
            addTrackingArea(
                NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways], owner: self))
        }
    }
    override func resetCursorRects() { if hand { addCursorRect(bounds, cursor: .pointingHand) } }
    override func mouseEntered(with event: NSEvent) {
        hover = true
        needsDisplay = true
    }
    override func mouseExited(with event: NSEvent) {
        hover = false
        needsDisplay = true
    }

    // Space, return and enter.
    static func isPress(_ event: NSEvent) -> Bool { [49, 36, 76].contains(event.keyCode) }
}

final class FieldGroup: Micro {
    override var acceptsFirstResponder: Bool { false }
    override func accessibilityRole() -> NSAccessibility.Role? { .group }
    override func draw(_ dirty: NSRect) {
        let w = bounds.width, h = bounds.height
        Skin.panel.setFill()
        bounds.fill()
        Skin.outline(0, 7, w - 1, h - 8, .black)
        Skin.outline(1, 8, w - 3, h - 10, Skin.border)
        let width = Skin.width(title) + 13
        Skin.panel.setFill()
        NSRect(x: 11, y: 1, width: width, height: 14).fill()
        Skin.text(title, NSRect(x: 14, y: 0, width: width, height: 15), Skin.text)
    }
}

final class MicroButton: Micro {
    var action: () -> Void
    private var pressed = false { didSet { needsDisplay = true } }
    init(_ title: String, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ action: @escaping () -> Void) {
        self.action = action
        super.init(title, x, y, width, 24)
    }
    required init?(coder: NSCoder) { nil }
    override var tracksHover: Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityPerformPress() -> Bool {
        action()
        return true
    }
    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        pressed = true
    }
    override func mouseUp(with event: NSEvent) {
        let click = pressed && bounds.contains(position(event))
        pressed = false
        if click { action() }
    }
    override func keyDown(with event: NSEvent) {
        Micro.isPress(event) ? action() : super.keyDown(with: event)
    }
    override func draw(_ dirty: NSRect) {
        let top = pressed ? NSColor(32, 30, 35) : hover ? NSColor(54, 47, 44) : NSColor(44, 44, 49)
        Skin.gradient(bounds, top, NSColor(29, 29, 33))
        Skin.outline(0, 0, bounds.width - 1, bounds.height - 1, focused ? Skin.accent : Skin.border)
        Skin.text(title, bounds.insetBy(dx: 5, dy: 0), Skin.text, .center)
    }
}

final class NoticeLink: Micro {
    let action: () -> Void
    init(_ action: @escaping () -> Void) {
        self.action = action
        super.init("", 0, 0, 0, 17)
    }
    required init?(coder: NSCoder) { nil }
    override var tracksHover: Bool { true }
    override var hand: Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .link }
    override func accessibilityPerformPress() -> Bool {
        action()
        return true
    }
    override func mouseDown(with event: NSEvent) { window?.makeFirstResponder(self) }
    override func mouseUp(with event: NSEvent) { if bounds.contains(position(event)) { action() } }
    // A held key repeats; it acts once, on the first press.
    override func keyDown(with event: NSEvent) {
        if !Micro.isPress(event) { super.keyDown(with: event) } else if !event.isARepeat { action() }
    }
    override func draw(_ dirty: NSRect) {
        Skin.text(title, NSRect(x: 0, y: 0, width: bounds.width, height: 14), Skin.accent)
        guard hover || focused else { return }
        Skin.accent.setFill()
        NSRect(x: 0, y: 13, width: min(Skin.width(title), bounds.width), height: 1).fill()
    }
}

final class MicroCheck: Micro {
    private let get: () -> Bool, set: (Bool) -> Void
    init(
        _ title: String, _ y: CGFloat, _ width: CGFloat, _ get: @escaping () -> Bool,
        _ set: @escaping (Bool) -> Void
    ) {
        self.get = get
        self.set = set
        super.init(title, 14, y, width, 20)
    }
    required init?(coder: NSCoder) { nil }
    private func toggle() {
        set(!get())
        needsDisplay = true
    }
    override func accessibilityRole() -> NSAccessibility.Role? { .checkBox }
    override func accessibilityValue() -> Any? { get() ? 1 : 0 }
    override func accessibilityPerformPress() -> Bool {
        toggle()
        return true
    }
    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        toggle()
    }
    override func keyDown(with event: NSEvent) { event.keyCode == 49 ? toggle() : super.keyDown(with: event) }
    override func draw(_ dirty: NSRect) {
        NSColor(29, 29, 33).setFill()
        NSRect(x: 0, y: 5, width: 10, height: 10).fill()
        Skin.outline(0, 5, 10, 10, focused ? Skin.accent : Skin.border)
        if get() {
            Skin.gradient(NSRect(x: 2, y: 7, width: 7, height: 7), NSColor(243, 201, 180), Skin.accent)
        }
        Skin.text(title, NSRect(x: 18, y: 0, width: bounds.width - 18, height: 20), Skin.text)
    }
}

final class MicroSlider: Micro {
    let maximum: Double
    var display: () -> String = { "" }
    var editValue: () -> Void = {}
    private let get: () -> Double, set: (Double) -> Void
    private var dragging = false
    init(
        _ title: String, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, maximum: Double,
        _ get: @escaping () -> Double, _ set: @escaping (Double) -> Void
    ) {
        self.maximum = maximum
        self.get = get
        self.set = set
        super.init(title, x, y, width, 36)
    }
    required init?(coder: NSCoder) { nil }
    private func change(_ value: Double) {
        set(max(1, min(maximum, value.rounded())))
        needsDisplay = true
    }
    private func place(_ x: CGFloat) {
        change(1 + (maximum - 1) * max(0, min(1, Double((x - 12) / (bounds.width - 24)))))
    }
    override func accessibilityRole() -> NSAccessibility.Role? { .slider }
    override func accessibilityValue() -> Any? { get() }
    override func accessibilityPerformIncrement() -> Bool {
        change(get() + 1)
        return true
    }
    override func accessibilityPerformDecrement() -> Bool {
        change(get() - 1)
        return true
    }
    override func mouseDown(with event: NSEvent) {
        let p = position(event)
        if p.y < 20, p.x >= bounds.width - 170 { return editValue() }
        window?.makeFirstResponder(self)
        if p.x < 12 {
            change(get() - 1)
        } else if p.x >= bounds.width - 12 {
            change(get() + 1)
        } else {
            dragging = true
            place(p.x)
        }
    }
    override func mouseDragged(with event: NSEvent) { if dragging { place(position(event).x) } }
    override func mouseUp(with event: NSEvent) { dragging = false }
    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 123: change(get() - 1)
        case 124: change(get() + 1)
        default: super.keyDown(with: event)
        }
    }
    override func draw(_ dirty: NSRect) {
        let w = bounds.width - 24, label = NSRect(x: 12, y: 0, width: w, height: 19)
        Skin.text(title, label, Skin.text)
        Skin.text(display(), label, Skin.muted, .right)
        NSColor(12, 12, 15).setFill()
        NSRect(x: 12, y: 24, width: w, height: 4).fill()
        Skin.accent.setFill()
        NSRect(x: 13, y: 25, width: floor((w - 2) * max(0, min(1, (get() - 1) / (maximum - 1)))), height: 2)
            .fill()
        Skin.outline(12, 24, w, 4, focused ? Skin.accent : Skin.border)
        Skin.text("-", NSRect(x: 0, y: 18, width: 12, height: 16), Skin.muted)
        Skin.text("+", NSRect(x: bounds.width - 12, y: 18, width: 12, height: 16), Skin.muted, .right)
    }
}

final class MenuTabs: Micro {
    static let names = ["auto clicker", "automation", "experimental", "theme", "misc"]
    var selected = 0 { didSet { needsDisplay = true } }
    var change: (Int) -> Void = { _ in }
    private lazy var widths: [CGFloat] = {
        let natural = MenuTabs.names.map { Skin.width($0) + 16 }, total = natural.reduce(0, +)
        var shares = natural.map { ($0 * bounds.width / total).rounded() }
        shares[shares.count - 1] = bounds.width - shares.dropLast().reduce(0, +)
        return shares
    }()
    override func accessibilityRole() -> NSAccessibility.Role? { .tabGroup }
    override func accessibilityValue() -> Any? { MenuTabs.names[selected] }
    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        var x: CGFloat = 0
        for (i, width) in widths.enumerated() {
            x += width
            if position(event).x < x { return change(i) }
        }
    }
    override func keyDown(with event: NSEvent) {
        let count = MenuTabs.names.count
        switch event.keyCode {
        case 123: change((selected + count - 1) % count)
        case 124: change((selected + 1) % count)
        default: super.keyDown(with: event)
        }
    }
    override func draw(_ dirty: NSRect) {
        var x: CGFloat = 0
        for (i, width) in widths.enumerated() {
            Skin.text(
                MenuTabs.names[i], NSRect(x: x, y: 0, width: width, height: bounds.height - 5),
                i == selected ? .white : Skin.muted, .center)
            (i == selected ? Skin.accent : Skin.border).setFill()
            NSRect(x: x + 3, y: bounds.height - 6, width: width - 6, height: 2).fill()
            x += width
        }
    }
}

final class ColorWheel: Micro {
    var changed: (Int) -> Void = { _ in }
    private var hue = 0.0, saturation = 1.0, brightness = 1.0
    private var image: CGImage?
    init(_ x: CGFloat, _ y: CGFloat) { super.init("accent color", x, y, 112, 112) }
    required init?(coder: NSCoder) { nil }

    static func rgb(_ h: Double, _ s: Double, _ v: Double) -> Int {
        let c = v * s,
            sector = (h.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) / 60
        let x = c * (1 - abs(sector.truncatingRemainder(dividingBy: 2) - 1)), m = v - c
        let (r, g, b) = [(c, x, 0), (x, c, 0), (0, c, x), (0, x, c), (x, 0, c), (c, 0, x)][
            min(5, Int(sector))]
        func byte(_ value: Double) -> Int { max(0, min(255, Int(((value + m) * 255).rounded()))) }
        return byte(r) << 16 | byte(g) << 8 | byte(b)
    }
    var value: Int { ColorWheel.rgb(hue, saturation, brightness) }

    func setColor(_ rgb: Int) {
        // A drag reports the wheel's own color back.
        if rgb == value { return }
        let r = Double(rgb >> 16 & 255) / 255, g = Double(rgb >> 8 & 255) / 255, b = Double(rgb & 255) / 255
        let high = max(r, g, b), d = high - min(r, g, b)
        saturation = high <= 0 ? 0 : d / high
        hue =
            d <= 0.00001
            ? 0 : high == r ? 60 * (g - b) / d : high == g ? 60 * ((b - r) / d + 2) : 60 * ((r - g) / d + 4)
        if hue < 0 { hue += 360 }
        if max(0.05, high) != brightness {
            brightness = max(0.05, high)
            image = nil
        }
        needsDisplay = true
    }

    private func wheel() -> CGImage? {
        if let image { return image }
        let size = 224, r = Double(size) / 2
        var pixels = [UInt8](repeating: 0, count: size * size * 4)
        for y in 0..<size {
            for x in 0..<size {
                let dx = Double(x) + 0.5 - r, dy = Double(y) + 0.5 - r,
                    distance = (dx * dx + dy * dy).squareRoot() / r
                if distance > 1 { continue }
                let color = ColorWheel.rgb(atan2(dy, dx) * 180 / .pi, distance, brightness),
                    at = (y * size + x) * 4
                pixels[at] = UInt8(color >> 16 & 255)
                pixels[at + 1] = UInt8(color >> 8 & 255)
                pixels[at + 2] = UInt8(color & 255)
                pixels[at + 3] = 255
            }
        }
        image = CGDataProvider(data: Data(pixels) as CFData).flatMap {
            CGImage(
                width: size, height: size, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: size * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: $0, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        }
        return image
    }

    private func pick(_ p: NSPoint) {
        let dx = Double(p.x) - 56, dy = Double(p.y) - 56
        hue = atan2(dy, dx) * 180 / .pi
        if hue < 0 { hue += 360 }
        saturation = min(1, (dx * dx + dy * dy).squareRoot() / 56)
        needsDisplay = true
        changed(value)
    }
    override func accessibilityRole() -> NSAccessibility.Role? { .colorWell }
    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        pick(position(event))
    }
    override func mouseDragged(with event: NSEvent) { pick(position(event)) }
    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 123: hue = (hue + 358).truncatingRemainder(dividingBy: 360)
        case 124: hue = (hue + 2).truncatingRemainder(dividingBy: 360)
        case 126: saturation = min(1, saturation + 0.02)
        case 125: saturation = max(0, saturation - 0.02)
        default: return super.keyDown(with: event)
        }
        needsDisplay = true
        changed(value)
    }
    override func draw(_ dirty: NSRect) {
        if let image = wheel() {
            NSImage(cgImage: image, size: bounds.size).draw(
                in: bounds, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil
            )
        }
        let angle = hue * .pi / 180, px = 56 + 56 * saturation * cos(angle),
            py = 56 + 56 * saturation * sin(angle)
        for (radius, width, color) in [(6.0, 3.0, NSColor.black), (5.0, 1.0, NSColor.white)] {
            let ring = NSBezierPath(
                ovalIn: NSRect(x: px - radius, y: py - radius, width: radius * 2, height: radius * 2))
            ring.lineWidth = width
            color.setStroke()
            ring.stroke()
        }
        Skin.outline(0, 0, 111, 111, focused ? Skin.accent : Skin.border)
    }
}

final class BindingEditor: Micro {
    var name: () -> String = { "" }
    var capturing: () -> Bool = { false }
    var edit: () -> Void = {}
    override var hand: Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityValue() -> Any? { name() }
    override func accessibilityPerformPress() -> Bool {
        edit()
        return true
    }
    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        edit()
    }
    override func keyDown(with event: NSEvent) { Micro.isPress(event) ? edit() : super.keyDown(with: event) }
    override func draw(_ dirty: NSRect) {
        Skin.outline(0, 0, bounds.width - 1, bounds.height - 1, capturing() ? Skin.accent : Skin.border)
        if !capturing() { Skin.text(name(), bounds, Skin.text, .center) }
    }
}

final class TextLabel: Micro {
    var color = Skin.muted { didSet { needsDisplay = true } }
    override var acceptsFirstResponder: Bool { false }
    override func accessibilityRole() -> NSAccessibility.Role? { .staticText }
    override func accessibilityValue() -> Any? { title }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirty: NSRect) {
        for (i, line) in title.components(separatedBy: "\n").enumerated() {
            Skin.text(line, NSRect(x: 2, y: CGFloat(i) * 13, width: bounds.width - 2, height: 14), color)
        }
    }
}

final class Swatch: Micro {
    override var acceptsFirstResponder: Bool { false }
    override func draw(_ dirty: NSRect) {
        Skin.accent.setFill()
        bounds.fill()
        Skin.outline(0, 0, bounds.width - 1, bounds.height - 1, Skin.field)
    }
}

// A single-line text box. Return commits, Escape drops the text, and losing focus commits.
final class Entry: Micro, NSTextFieldDelegate {
    private let field = NSTextField()
    var finish: (_ commit: Bool, _ byKey: Bool) -> Void = { _, _ in }
    var text: String {
        get { field.stringValue }
        set { if field.stringValue != newValue { field.stringValue = newValue } }
    }
    var editing: Bool { field.currentEditor() != nil }
    private var limit: Int?

    init(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, right: Bool = false, limit: Int? = nil) {
        super.init("", x, y, width, 21)
        self.limit = limit
        field.frame = NSRect(x: 2, y: 3, width: width - 4, height: 15)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = Skin.font
        field.textColor = Skin.text
        field.alignment = right ? .right : .left
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.delegate = self
        setAccessibilityElement(false)
        addSubview(field)
    }
    required init?(coder: NSCoder) { nil }
    override var acceptsFirstResponder: Bool { false }
    override func mouseDown(with event: NSEvent) { focus() }
    func focus() { window?.makeFirstResponder(field) }
    func controlTextDidChange(_ note: Notification) {
        if let limit, field.stringValue.count > limit {
            field.stringValue = String(field.stringValue.prefix(limit))
        }
    }
    func controlTextDidEndEditing(_ note: Notification) { finish(true, false) }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard
            selector == #selector(NSResponder.insertNewline(_:))
                || selector == #selector(NSResponder.cancelOperation(_:))
        else { return false }
        finish(selector == #selector(NSResponder.insertNewline(_:)), true)
        return true
    }
    override func draw(_ dirty: NSRect) {
        Skin.panel.setFill()
        bounds.fill()
        Skin.outline(0, 0, bounds.width - 1, bounds.height - 1, Skin.field)
    }
}
