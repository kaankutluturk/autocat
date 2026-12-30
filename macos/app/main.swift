import AppKit
import Combine

final class MenuWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

final class Delegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let model = Model(), hotKeys = HotKeys()
    var window: MenuWindow!, view: MenuView!, item: NSStatusItem!
    var monitors: [Any] = [], timer: Timer?, watch: AnyCancellable?
    var previous: NSRunningApplication?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Opening AutoCat again brings the first copy forward.
        let others = NSRunningApplication.runningApplications(
            withBundleIdentifier: Bundle.main.bundleIdentifier ?? ""
        )
        .filter { $0 != .current }
        if let first = others.first {
            first.activate()
            exit(0)
        }
        Log.shared.start()
        view = MenuView(model)
        window = MenuWindow(
            contentRect: NSRect(origin: .zero, size: MenuView.size), styleMask: [.borderless],
            backing: .buffered, defer: false)
        window.title = "autocat"
        window.isReleasedWhenClosed = false
        window.level = .floating
        window.backgroundColor = Skin.background
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = view
        window.autorecalculatesKeyViewLoop = true
        window.delegate = self
        rescale()
        window.center()
        mainMenu()

        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let icon = NSImage(named: NSImage.applicationIconName)?.copy() as? NSImage
        icon?.size = NSSize(width: 18, height: 18)
        item.button?.image = icon
        item.button?.target = self
        item.button?.action = #selector(trayClicked)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])

        model.hotKeysChanged = { [weak self] in self?.registerKeys() }
        registerKeys()
        watchInput()
        watch = model.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.refresh()
        }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.refresh() }
        model.start()
        model.checkForUpdate()
        show()
    }

    private func refresh() {
        if window.isVisible { view.refresh() }
        let known = [
            "waiting for game", "attaching", "attached", "waiting for component",
            "waiting for game initialization",
        ]
        item.button?.toolTip =
            "autocat\n" + (known.contains(model.connection) ? model.connection : "connection problem") + " · "
            + (model.running ? "running" : "paused")
    }

    private var registered: [Binding] = []
    private func registerKeys() {
        let wanted = model.capturing == nil ? [model.settings.menuKey, model.settings.pauseKey] : []
        if wanted == registered { return }
        registered = wanted
        let actions =
            [{ [weak self] in self?.toggle() }, { [weak self] in self?.model.toggleRunning() }]
            as [() -> Void]
        let keys = zip(wanted, actions).filter { !$0.0.isMouse && $0.0 != .none }.map { ($0.0, $0.1) }
        if !hotKeys.set(keys) { model.say("another app already uses one of those keys") }
    }

    private func watchInput() {
        // Input to the menu itself: only while a binding is being chosen, and then it goes nowhere else.
        if let local = NSEvent.addLocalMonitorForEvents(
            matching: Binding.mouseEvents.union(.keyDown),
            handler: { [weak self] event in
                guard let self, let key = self.model.capturing as? WritableKeyPath<Settings, Binding> else {
                    return event
                }
                if event.type == .keyDown, event.keyCode == 53 {
                    self.model.bind(key, to: .none)
                } else if let binding = Binding(event: event) {
                    binding.usable
                        ? self.model.bind(key, to: binding)
                        : self.model.say("add ctrl, alt or cmd to that key")
                }
                return nil
            })
        {
            monitors.append(local)
        }
        // Mouse input to other apps; a click on the visible menu never fires a binding.
        if let global = NSEvent.addGlobalMonitorForEvents(
            matching: Binding.mouseEvents,
            handler: { [weak self] event in
                guard let self, self.model.capturing == nil, let binding = Binding(event: event) else {
                    return
                }
                if binding == self.model.settings.menuKey {
                    self.toggle()
                } else if binding == self.model.settings.pauseKey {
                    self.model.toggleRunning()
                }
            })
        {
            monitors.append(global)
        }
    }

    @objc private func trayClicked() {
        guard NSApp.currentEvent?.type == .rightMouseUp else { return toggle() }
        let menu = NSMenu()
        menu.addItem(
            withTitle: window.isVisible ? "hide menu" : "show menu", action: #selector(toggle),
            keyEquivalent: ""
        ).target = self
        menu.addItem(withTitle: "unload", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        item.menu = menu
        item.button?.performClick(nil)
        item.menu = nil
    }

    // macOS needs these for cmd-Q and for copy and paste in the text boxes.
    private func mainMenu() {
        let main = NSMenu(), application = NSMenu(), edit = NSMenu(title: "Edit")
        application.addItem(
            withTitle: "unload autocat", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        for submenu in [application, edit] {
            let holder = NSMenuItem()
            holder.submenu = submenu
            main.addItem(holder)
        }
        NSApp.mainMenu = main
    }

    // Grows with the screen as on Windows: 1x up to 1920 by 1080 points, at most 3x.
    private func rescale() {
        guard let screen = window.screen ?? NSScreen.main else { return }
        let scale = max(1, min(3, min(screen.frame.width / 1920, screen.frame.height / 1080)))
        let size = NSSize(
            width: (MenuView.size.width * scale).rounded(), height: (MenuView.size.height * scale).rounded())
        if window.frame.size != size {
            window.setContentSize(size)
            view.setFrameSize(size)
            view.setBoundsSize(MenuView.size)
        }
        if !screen.visibleFrame.contains(window.frame), window.isVisible { centerOn(screen) }
    }

    private func centerOn(_ screen: NSScreen) {
        let area = screen.visibleFrame
        window.setFrameOrigin(
            NSPoint(x: area.midX - window.frame.width / 2, y: area.midY - window.frame.height / 2))
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) { rescale() }
    func windowDidBecomeKey(_ notification: Notification) { view.refresh() }
    func windowDidResignKey(_ notification: Notification) {
        model.capturing = nil
        view.refresh()
    }

    @objc func toggle() { window.isVisible ? hide() : show() }

    func hide() {
        model.capturing = nil
        model.save()
        window.orderOut(nil)
        NSApp.setActivationPolicy(.accessory)
        previous?.activate()
        previous = nil
    }

    func show() {
        if let front = NSWorkspace.shared.frontmostApplication, front != .current { previous = front }
        NSApp.setActivationPolicy(.regular)
        if !NSScreen.screens.contains(where: { $0.visibleFrame.intersects(window.frame) }),
            let screen = NSScreen.main
        {
            centerOn(screen)
        }
        view.refresh()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        show()
        return true
    }
    func applicationWillTerminate(_ notification: Notification) { model.stop() }
}

let arguments = CommandLine.arguments
if arguments.contains("--self-test") { exit(SelfTest.run()) }
let application = NSApplication.shared
if let at = arguments.firstIndex(of: "--render"), at + 1 < arguments.count {
    let unused = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(
        "autocat-render-\(getpid())/settings.json")
    do { try MenuView(Model(settingsURL: unused)).render(arguments[at + 1]) } catch { print(error); exit(1) }
    try? FileManager.default.removeItem(at: unused.deletingLastPathComponent())
    exit(0)
}
let delegate = Delegate()
application.delegate = delegate
application.run()
