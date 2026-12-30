import AppKit
import Carbon.HIToolbox
import Combine

// Everything the menu shows. Main thread only, except the connection loop.
final class Model: ObservableObject {
    enum Situation: Equatable { case none, attachable(pid_t), attached }

    @Published var settings: Settings { didSet { if settings != oldValue { changed() } } }
    @Published private(set) var running = false
    @Published private(set) var connection = "waiting for game"
    @Published private(set) var state = GameState()
    @Published private(set) var situation = Situation.none
    @Published private(set) var busy = false
    @Published var notice = ""
    @Published var update: String?
    @Published var confirmingExtreme = false
    @Published var capturing: KeyPath<Settings, Binding>? { didSet { hotKeysChanged?() } }
    @Published private(set) var clock: TokenClock
    var hotKeysChanged: (() -> Void)?

    private let lock = NSLock()
    private var command = Command()
    private var stopped = false
    private var saveTimer: Timer?
    private var noticeTimer: Timer?
    private let settingsURL: URL

    init(settingsURL: URL = Paths.settings) {
        self.settingsURL = settingsURL
        let loaded = Settings.load(settingsURL)
        settings = loaded
        clock = TokenClock(lastGrant: loaded.lastTokenGrant)
        command.settings = loaded
    }

    private func update(_ body: (inout Command) -> Void) {
        lock.lock()
        body(&command)
        lock.unlock()
    }

    private func changed() {
        update { $0.settings = settings }
        hotKeysChanged?()
        saveTimer?.invalidate()
        saveTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: false) { [weak self] _ in self?.save()
        }
    }

    func save() {
        saveTimer?.invalidate()
        saveTimer = nil
        do { try settings.save(settingsURL) } catch {
            Log.shared.write("Settings", "save failed: \(error.localizedDescription)")
        }
    }

    func say(_ text: String) {
        notice = text
        noticeTimer?.invalidate()
        noticeTimer = Timer.scheduledTimer(withTimeInterval: 6, repeats: false) { [weak self] _ in
            self?.notice = ""
        }
    }

    func toggleRunning() {
        running.toggle()
        update { $0.running = running }
        Log.shared.write("Menu", running ? "resumed" : "paused")
    }

    func openGift(emote: Bool) {
        update { $0.giftRequest = (($0.giftRequest >> 1) + 1) << 1 | (emote ? 1 : 0) }
    }

    func setExtreme(_ on: Bool) {
        if on {
            confirmingExtreme = true
            return
        }
        confirmingExtreme = false
        var s = settings
        s.extremeRates = false
        s.validate()
        settings = s
        save()
    }

    func setRate(_ key: WritableKeyPath<Settings, Int>, _ value: Int) {
        var s = settings
        s[keyPath: key] = value
        s.validate()
        settings = s
    }

    func confirmExtreme() {
        confirmingExtreme = false
        settings.extremeRates = true
        save()
    }

    func resetSettings() {
        if running { toggleRunning() }
        confirmingExtreme = false
        var fresh = Settings()
        fresh.lastTokenGrant = settings.lastTokenGrant
        settings = fresh
        save()
        say("settings reset")
    }

    func bind(_ key: WritableKeyPath<Settings, Binding>, to binding: Binding) {
        capturing = nil
        let other: KeyPath<Settings, Binding> = key == \Settings.menuKey ? \.pauseKey : \.menuKey
        if binding != .none, settings[keyPath: other] == binding {
            return say("Choose a different binding for each action")
        }
        settings[keyPath: key] = binding
    }

    func attach() {
        guard case .attachable(let pid) = situation, !busy else { return }
        busy = true
        connection = "attaching"
        DispatchQueue.global().async {
            let problem = Game.attach(pid)
            Log.shared.write("Connection", "attach pid=\(pid) result=\(problem ?? "ok")")
            DispatchQueue.main.async {
                self.busy = false
                if let problem { self.say(problem) }
            }
        }
    }

    func checkForUpdate() {
        Task.detached {
            let version = await Update.check()
            await MainActor.run { self.update = version }
        }
    }

    func start() { Thread.detachNewThread { [weak self] in self?.loop() } }

    func stop() {
        lock.lock()
        stopped = true
        command.running = false
        command.settings.instaGift = false
        lock.unlock()
        // One more exchange tells the component to go quiet.
        Thread.sleep(forTimeInterval: 0.3)
        save()
    }

    private func current() -> (line: String, stopped: Bool) {
        lock.lock()
        defer { lock.unlock() }
        return (command.line, stopped)
    }

    private func publish(_ text: String, _ next: Situation, _ state: GameState = GameState()) {
        DispatchQueue.main.async {
            if self.busy, case .attachable = next { return }
            if self.connection != text {
                self.connection = text
                Log.shared.write("Connection", text)
            }
            if self.situation != next { self.situation = next }
            if self.state != state {
                if self.state.message != state.message, !state.message.isEmpty {
                    Log.shared.write("State", state.message)
                }
                self.state = state
            }
            var clock = self.clock
            clock.observe(state.normalTokens, state.emoteTokens, now: Date().timeIntervalSince1970)
            if clock.lastGrant != self.clock.lastGrant { self.settings.lastTokenGrant = clock.lastGrant }
            self.clock = clock
        }
    }

    private func loop() {
        while !current().stopped {
            guard let pid = Game.running() else {
                publish("waiting for game", .none)
                Thread.sleep(forTimeInterval: 0.75)
                continue
            }
            do {
                let socket = try ControlSocket(path: ControlSocket.path(pid))
                _ = try socket.exchange(Log.shared.handshake)
                while true {
                    let now = current()
                    let state = GameState.parse(try socket.exchange(now.line))
                    publish(state.waiting ? "waiting for game initialization" : "attached", .attached, state)
                    if now.stopped { return }
                    Thread.sleep(forTimeInterval: 0.1)
                }
            } catch {
                switch Game.loaderStatus(pid) {
                case .some(let text) where text.hasPrefix("failed"): publish(text, .none)
                case .some: publish("waiting for game initialization", .none)
                case .none: publish("waiting for component", .attachable(pid))
                }
                Thread.sleep(forTimeInterval: 0.75)
            }
        }
    }
}

// System-wide keys through Carbon, which needs no Accessibility or Input Monitoring permission.
final class HotKeys {
    private var references: [EventHotKeyRef] = []
    private var handler: EventHandlerRef?
    static var actions: [UInt32: () -> Void] = [:]

    init() {
        var type = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, _ in
                var id = EventHotKeyID()
                GetEventParameter(
                    event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                    MemoryLayout<EventHotKeyID>.size, nil, &id)
                HotKeys.actions[id.id]?()
                return noErr
            }, 1, &type, nil, &handler)
    }

    // Returns whether macOS accepted every key.
    @discardableResult func set(_ keys: [(Binding, () -> Void)]) -> Bool {
        references.forEach { UnregisterEventHotKey($0) }
        references = []
        HotKeys.actions = [:]
        var accepted = true
        for (index, key) in keys.enumerated() {
            var reference: EventHotKeyRef?
            let id = EventHotKeyID(signature: 0x41_43_41_54, id: UInt32(index + 1))
            let status = RegisterEventHotKey(
                UInt32(key.0.code), UInt32(key.0.modifiers), id, GetApplicationEventTarget(), 0, &reference)
            if status == noErr, let reference {
                references.append(reference)
                HotKeys.actions[id.id] = key.1
            } else {
                accepted = false
            }
        }
        return accepted
    }
}

extension Binding {
    static let mouseEvents: NSEvent.EventTypeMask = [
        .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel,
    ]

    // The key, mouse button or wheel direction of an event; nil for a trackpad scroll and unnamed buttons.
    init?(event: NSEvent) {
        var m = 0
        if event.modifierFlags.contains(.command) { m |= Binding.command }
        if event.modifierFlags.contains(.shift) { m |= Binding.shift }
        if event.modifierFlags.contains(.option) { m |= Binding.option }
        if event.modifierFlags.contains(.control) { m |= Binding.control }
        switch event.type {
        case .keyDown: self.init(code: Int(event.keyCode), modifiers: m)
        case .leftMouseDown: self.init(code: Binding.mouse + 1, modifiers: m)
        case .rightMouseDown: self.init(code: Binding.mouse + 2, modifiers: m)
        case .otherMouseDown where (2...4).contains(event.buttonNumber):
            self.init(code: Binding.mouse + 1 + event.buttonNumber, modifiers: m)
        case .scrollWheel where event.phase.isEmpty && event.momentumPhase.isEmpty:
            let sign: CGFloat = event.isDirectionInvertedFromDevice ? -1 : 1
            let up = event.scrollingDeltaY * sign, left = event.scrollingDeltaX * sign
            if up == 0, left == 0 { return nil }
            self.init(
                code: Binding.wheel + (abs(up) >= abs(left) ? (up > 0 ? 0 : 1) : (left > 0 ? 2 : 3)),
                modifiers: m)
        default: return nil
        }
    }

    var name: String {
        if self == .none { return "none" }
        var text = ""
        if modifiers & Binding.control != 0 { text += "ctrl + " }
        if modifiers & Binding.shift != 0 { text += "shift + " }
        if modifiers & Binding.option != 0 { text += "alt + " }
        if modifiers & Binding.command != 0 { text += "cmd + " }
        let mouse = [
            Binding.mouse + 1: "mouse 1", Binding.mouse + 2: "mouse 2", Binding.mouse + 3: "mouse 3",
            Binding.mouse + 4: "mouse 4",
            Binding.mouse + 5: "mouse 5", Binding.wheel: "wheel up", Binding.wheel + 1: "wheel down",
            Binding.wheel + 2: "wheel left", Binding.wheel + 3: "wheel right",
        ]
        return text + (mouse[code] ?? Binding.key(code).lowercased())
    }

    private static func key(_ code: Int) -> String {
        let named = [
            36: "return", 48: "tab", 49: "space", 51: "delete", 53: "esc", 117: "fwd delete", 115: "home",
            119: "end",
            116: "page up", 121: "page down", 123: "←", 124: "→", 125: "↓", 126: "↑", 122: "F1", 120: "F2",
            99: "F3",
            118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12",
            105: "F13", 107: "F14", 113: "F15", 106: "F16", 64: "F17", 79: "F18", 80: "F19", 90: "F20",
            114: "help",
        ]
        if let name = named[code] { return name }
        // The letter this key types on the current keyboard layout.
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
            let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
        else { return "key \(code)" }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        var dead: UInt32 = 0, length = 0
        var characters = [UniChar](repeating: 0, count: 4)
        let status = data.withUnsafeBytes {
            UCKeyTranslate(
                $0.bindMemory(to: UCKeyboardLayout.self).baseAddress, UInt16(code),
                UInt16(kUCKeyActionDisplay), 0,
                UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, 4, &length,
                &characters)
        }
        let text = String(utf16CodeUnits: characters, count: length).uppercased().trimmingCharacters(
            in: .whitespacesAndNewlines)
        return status == noErr && !text.isEmpty ? text : "key \(code)"
    }
}
