import AppKit

final class MenuView: Micro {
    static let size = NSSize(width: 480, height: 274)
    let model: Model
    let tabs = MenuTabs("", 158, 5, 307, 40)
    private let footer = TextLabel("", 18, 245, 444, 17)
    private var pages: [Micro] = []
    private var starts: [MicroButton] = []
    private var tokens: TextLabel!, warning: TextLabel!, confirm: MicroButton!
    private var wheel: ColorWheel!, hex: Entry!
    private lazy var link = NoticeLink { [weak self] in self?.model.attach() }
    private lazy var updateLink = NoticeLink { [weak self] in self?.openReleasePage() }

    init(_ model: Model) {
        self.model = model
        super.init("autocat", 0, 0, MenuView.size.width, MenuView.size.height)
        setAccessibilityElement(false)
        Skin.accent = NSColor(model.settings.accent)
        tabs.change = { [weak self] in self?.select($0) }
        addSubview(tabs)
        for i in MenuTabs.names.indices {
            let page = Page("", 16, 57, 448, 179)
            page.isHidden = i != 0
            page.setAccessibilityElement(false)
            pages.append(page)
            addSubview(page)
        }
        buildClicker()
        buildAutomation()
        buildExperimental()
        buildTheme()
        buildMisc()
        addSubview(footer)
        addSubview(updateLink)
        addSubview(link)
        refresh()
    }
    required init?(coder: NSCoder) { nil }

    private final class Page: Micro {
        override var acceptsFirstResponder: Bool { false }
    }

    override var acceptsFirstResponder: Bool { false }

    func select(_ index: Int) {
        guard pages.indices.contains(index) else { return }
        model.capturing = nil
        tabs.selected = index
        for (i, page) in pages.enumerated() { page.isHidden = i != index }
        refresh()
    }

    @discardableResult private func add<V: NSView>(_ parent: NSView, _ view: V) -> V {
        parent.addSubview(view)
        return view
    }

    private func check(_ group: NSView, _ title: String, _ y: CGFloat, _ key: WritableKeyPath<Settings, Bool>)
    {
        add(
            group,
            MicroCheck(
                title, y, group.bounds.width - 28, { [model] in model.settings[keyPath: key] },
                { [model] in model.settings[keyPath: key] = $0 }))
    }

    private func buildClicker() {
        let click = rateGroup(emote: false), emote = rateGroup(emote: true)
        emote.isHidden = true
        add(
            pages[0],
            MicroButton("auto clicking", 0, 0, 218) {
                click.isHidden = false
                emote.isHidden = true
            })
        add(
            pages[0],
            MicroButton("auto emoting", 230, 0, 218) {
                click.isHidden = true
                emote.isHidden = false
            })
    }

    private func rateGroup(emote: Bool) -> FieldGroup {
        let group = add(pages[0], FieldGroup(emote ? "auto emoting" : "auto clicking", 0, 30, 448, 144))
        let key: WritableKeyPath<Settings, Int> = emote ? \.emoteRate : \.taps
        check(group, "enabled", 24, emote ? \.emoting : \.clicker)
        let normal = emote ? Settings.normalEmotes : Settings.normalTaps
        let slider = add(
            group,
            MicroSlider(
                emote ? "emote rate" : "click rate", 12, 57, 420, maximum: Double(normal),
                { [model] in Double(min(normal, model.settings[keyPath: key])) },
                { [model] in model.setRate(key, Int($0)) }))
        slider.display = { [model] in "\(model.settings[keyPath: key].formatted()) / s" }

        let exact = add(group, Entry(250, 55, 170, right: true))
        exact.isHidden = true
        var ending = false
        exact.finish = { [model, unowned exact, unowned slider] commit, byKey in
            if exact.isHidden || ending { return }
            ending = true
            let digits = exact.text.trimmingCharacters(in: .whitespaces)
                .replacingOccurrences(of: Locale.current.groupingSeparator ?? ",", with: "")
            if commit, let value = Int(digits) { model.setRate(key, value) }
            if byKey { slider.window?.makeFirstResponder(slider) }
            exact.isHidden = true
            slider.needsDisplay = true
            ending = false
        }
        slider.editValue = { [model, unowned exact] in
            exact.text = String(model.settings[keyPath: key])
            exact.isHidden = false
            exact.focus()
        }
        starts.append(
            add(group, MicroButton("resume automation", 14, 108, 420) { [model] in model.toggleRunning() }))
        return group
    }

    private func buildAutomation() {
        let gifts = add(pages[1], FieldGroup("gifts", 0, 0, 218, 148))
        check(gifts, "auto collect", 24, \.gifts)
        check(gifts, "auto claim pawpass", 48, \.pawPass)
        let exchanges = add(pages[1], FieldGroup("duplicate exchanges", 230, 0, 218, 148))
        check(exchanges, "auto-slot + exchange", 24, \.exchange)
    }

    private func buildExperimental() {
        let gifts = add(pages[2], FieldGroup("insta gift", 0, 0, 448, 148))
        check(gifts, "enabled", 24, \.instaGift)
        add(gifts, MicroButton("open normal gift", 14, 52, 205) { [model] in model.openGift(emote: false) })
        add(gifts, MicroButton("open emote gift", 229, 52, 205) { [model] in model.openGift(emote: true) })
        tokens = add(gifts, TextLabel("", 14, 88, 190, 54))
    }

    private func buildTheme() {
        let colors = add(pages[3], FieldGroup("accent color", 0, 0, 448, 148))
        wheel = add(colors, ColorWheel(14, 24))
        wheel.changed = { [model] in model.settings.accent = $0 }
        hex = add(colors, Entry(150, 24, 90, limit: 7))
        hex.finish = { [weak self] commit, byKey in
            guard let self else { return }
            if commit, let color = Skin.parse(self.hex.text) { self.model.settings.accent = color }
            self.hex.text = Skin.hex(self.model.settings.accent)
            if byKey { self.window?.makeFirstResponder(self.wheel) }
        }
        add(colors, Swatch("", 248, 24, 30, 23))
        add(
            colors, MicroButton("reset", 284, 24, 80) { [model] in model.settings.accent = Settings().accent }
        )
    }

    private func buildMisc() {
        let binds = add(pages[4], FieldGroup("bindings", 0, 0, 218, 100))
        for (title, y, key) in [
            ("menu", 24.0, \Settings.menuKey), ("pause/resume", 64.0, \Settings.pauseKey),
        ] {
            add(binds, TextLabel(title, 14, y + 5, 87, 18))
            let editor = add(binds, BindingEditor(title, 105, y, 99, 23))
            editor.name = { [model] in model.settings[keyPath: key].name }
            editor.capturing = { [model] in model.capturing == key }
            editor.edit = { [model] in model.capturing = key }
        }
        let app = add(pages[4], FieldGroup("app", 230, 0, 218, 100))
        add(app, MicroButton("reset settings", 14, 24, 190) { [model] in model.resetSettings() })
        add(app, MicroButton("unload autocat", 14, 64, 190) { NSApp.terminate(nil) })
        let danger = add(pages[4], FieldGroup("danger zone", 0, 106, 448, 70))
        add(
            danger,
            MicroCheck(
                "allow extreme rates", 23, 163,
                { [model] in model.settings.extremeRates || model.confirmingExtreme },
                { [model] in model.setExtreme($0) }))
        warning = add(danger, TextLabel("", 182, 22, 252, 34))
        confirm = add(danger, MicroButton("enable", 14, 44, 150) { [model] in model.confirmExtreme() })
    }

    static func footerText(_ model: Model) -> String {
        let s = model.state
        var text = model.connection + " · " + (model.running ? "running" : "paused")
        if !model.notice.isEmpty { text += " · " + model.notice }
        if !s.message.isEmpty, s.message != model.connection, s.message != model.notice {
            text += " · " + s.message
        }
        if !s.pawPass.isEmpty { text += " · " + s.pawPass }
        if model.running, model.settings.emoting, s.emoteBudget > 0,
            s.emoteBudget < Double(model.settings.emoteRate) - 0.01
        {
            text += String(
                format: " · emote throttled: %.1f/s (avg %.1fms, peak %.1fms)", s.emoteBudget, s.frameMs,
                s.peakMs)
        }
        return text
    }

    func refresh() {
        Skin.accent = NSColor(model.settings.accent)
        let s = model.state
        func count(_ value: Int) -> String { value < 0 ? "—" : value.formatted() }
        tokens.title =
            "normal: \(count(s.normalTokens))\nemote: \(count(s.emoteTokens))\nnext token: "
            + (s.normalTokens < 0
                ? "—" : model.clock.next(s.normalTokens, s.emoteTokens, now: Date().timeIntervalSince1970))
        starts.forEach { $0.title = model.running ? "pause automation" : "resume automation" }
        warning.title =
            model.confirmingExtreme
            ? "High rates may reduce FPS and\nunlock achievements immediately."
            : "allows custom click and emote rates"
        warning.color = model.confirmingExtreme ? Skin.accent : Skin.muted
        confirm.isHidden = !model.confirmingExtreme
        wheel.setColor(model.settings.accent)
        if !hex.editing { hex.text = Skin.hex(model.settings.accent) }
        footer.title = MenuView.footerText(model)
        layoutFooter()
        redraw(self)
    }

    private func redraw(_ view: NSView) {
        view.needsDisplay = true
        view.subviews.forEach(redraw)
    }

    // The links sit at the right end of the footer; the update notice only shows when the status text still fits.
    private func layoutFooter() {
        var attachable = false
        if case .attachable = model.situation { attachable = !model.busy }
        link.title = "attach"
        link.isHidden = !attachable
        updateLink.title = "update available: " + (model.update ?? "")
        updateLink.isHidden = true
        var right: CGFloat = 462
        func place(_ link: NoticeLink) {
            let width = Skin.width(link.title) + 1
            link.frame = NSRect(x: right - width, y: 245, width: width, height: 17)
            right -= width + 12
        }
        if attachable { place(link) }
        let room = right - Skin.width(updateLink.title) - 1 - 12 - 18
        if model.update != nil, Skin.width(footer.title) <= room {
            updateLink.isHidden = false
            place(updateLink)
        }
        footer.frame.size.width = right - 18
    }

    private func openReleasePage() {
        guard let version = model.update else { return }
        if !NSWorkspace.shared.open(Update.page(version)) { model.say("Could not open the release page") }
    }

    override func draw(_ dirty: NSRect) {
        Skin.background.setFill()
        bounds.fill()
        let w = bounds.width, h = bounds.height
        Skin.outline(0, 0, w - 1, h - 1, .black)
        Skin.outline(3, 3, w - 7, h - 7, Skin.border)
        Skin.outline(10, 50, w - 20, h - 88, Skin.border)
        Skin.outline(5, 5, w - 11, h - 11, NSColor(39, 39, 44))
        Skin.drawLogo(NSRect(x: 6, y: 17, width: 152, height: 21))
    }

    private func inFooter(_ p: NSPoint) -> Bool { footer.frame.contains(p) }

    override func mouseDown(with event: NSEvent) {
        let p = position(event)
        if (p.x < 158 && p.y < 50) || inFooter(p) { window?.performDrag(with: event) }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard inFooter(position(event)) else { return nil }
        let menu = NSMenu()
        for (title, action) in [
            ("open logs folder", #selector(openLogs)), ("copy session ID", #selector(copySession)),
            ("copy diagnostic summary", #selector(copySummary)),
        ] {
            menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
        }
        return menu
    }

    @objc private func openLogs() {
        if !NSWorkspace.shared.open(Paths.logs) { model.say("Could not open logs folder") }
    }
    @objc private func copySession() { copy(Log.shared.session) }
    @objc private func copySummary() { copy(Log.summary) }
    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        model.say(
            NSPasteboard.general.setString(text, forType: .string) ? "copied" : "Could not copy diagnostics")
    }

    // Writes a picture of every tab, as autocat.exe --render does.
    func render(_ folder: String) throws {
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        func shot(_ name: String) throws {
            guard
                let bitmap = NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: 960, pixelsHigh: 548, bitsPerSample: 8,
                    samplesPerPixel: 4,
                    hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
                    bitsPerPixel: 0)
            else { return }
            bitmap.size = bounds.size
            refresh()
            cacheDisplay(in: bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])?.write(
                to: URL(fileURLWithPath: folder + "/\(name).png"))
        }
        for (i, name) in ["auto-clicker", "automation", "experimental", "theme", "misc"].enumerated() {
            select(i)
            try shot(name)
        }
        model.setExtreme(true)
        try shot("misc-confirmation")
        model.confirmExtreme()
        try shot("misc-enabled")
    }
}
