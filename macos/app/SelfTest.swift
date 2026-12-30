import Darwin
import Foundation

enum SelfTest {
    static func run() -> Int32 {
        var failures = 0
        func check(_ name: String, _ ok: Bool) {
            print((ok ? "PASS " : "FAIL ") + name)
            if !ok { failures += 1 }
        }
        let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(
            "autocat-test-\(getpid())")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let file = folder.appendingPathComponent("a/settings.json")
        var s = Settings()
        s.taps = 77
        s.gifts = true
        s.accent = 0x123456
        s.pauseKey = Binding(code: 46, modifiers: Binding.control)
        try? s.save(file)
        check("settings survive a round trip", Settings.load(file) == s)
        try? Data(#"{"taps":5000,"emoteRate":"x","clicker":true}"#.utf8).write(to: file)
        let partial = Settings.load(file)
        check(
            "damaged entries fall back, others are kept and limited",
            partial.taps == 200 && partial.emoteRate == 10 && partial.clicker)
        try? Data(#"{"menuKey":{"code":2,"modifiers":0},"pauseKey":{"code":2,"modifiers":4096}}"#.utf8).write(to: file)
        let bare = Settings.load(file)
        check(
            "a saved bare letter falls back, a letter with ctrl is kept",
            bare.menuKey == Settings().menuKey && bare.pauseKey == Binding(code: 2, modifiers: Binding.control))
        try? Data("nonsense".utf8).write(to: file)
        check("an unreadable file gives defaults", Settings.load(file) == Settings())

        var c = Command()
        c.settings.gifts = true
        c.settings.clicker = true
        c.settings.instaGift = true
        c.settings.taps = 25
        check("paused: only insta gift is on", c.line == "SET|0|0|0|0|10|1|0|0|0|0|25")
        c.running = true
        c.giftRequest = 5
        check("running command", c.line == "SET|1|1|0|0|10|1|0|0|5|1|25")

        func b64(_ t: String) -> String { Data(t.utf8).base64EncodedString() }
        let state = GameState.parse(
            "OK|10|20|5|1|0|3|4|2|7|0|\(b64("hi"))|9|9|1|16.6|20|10|4|6|\(b64("pass"))")
        check(
            "state line",
            state.ready && state.claims == 7 && state.message == "hi" && state.normalTokens == 4
                && state.emoteTokens == 6 && state.pawPass == "pass")
        check(
            "waiting and error lines",
            !GameState.parse("WAIT").ready && GameState.parse("ERROR|\(b64("bad"))").message == "bad")

        var clock = TokenClock()
        clock.observe(2, 3, now: 100)
        check("no grant seen yet", clock.next(2, 3, now: 100) == "within 31 min")
        clock.observe(3, 4, now: 1000)
        check("a grant starts the clock", clock.next(3, 4, now: 1060) == "~29:00")
        clock.observe(0, 0, now: 1100)
        clock.observe(3, 4, now: 1101)
        check("an inventory refresh is no grant", clock.lastGrant == 1000)
        check("full", clock.next(10, 10, now: 1) == "full")

        let component = folder.appendingPathComponent("component")
        let checksum = try? Game.unpack(to: component)
        let library = component.appendingPathComponent("autocat-loader.dylib").path
        check(
            "the game component is unpacked without a download mark and loads",
            FileManager.default.isExecutableFile(atPath: component.path + "/autocat-attach")
                && FileManager.default.fileExists(atPath: component.path + "/autocat.runtime.dll")
                && getxattr(library, "com.apple.quarantine", nil, 0, 0, 0) < 0
                && dlopen(library, RTLD_NOW) != nil)
        let helper = component.appendingPathComponent("autocat-attach")
        check("the attach helper's checksum", (try? Data(contentsOf: helper)).map(Game.sha256) == checksum)

        // Runs the attach command without administrator rights and with a stand-in helper.
        func attach(_ folder: URL, _ checksum: String) -> (code: Int32, output: String) {
            let process = Process(), pipe = Pipe()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", Game.attachCommand(42, folder, checksum)]
            process.standardOutput = pipe
            process.standardError = pipe
            guard (try? process.run()) != nil else { return (-1, "") }
            let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
            return (process.terminationStatus, output)
        }
        let odd = folder.appendingPathComponent("it's a \"$HOME\" folder")
        try? FileManager.default.createDirectory(at: odd, withIntermediateDirectories: true)
        let stand = Data("#!/bin/sh\necho \"$0\"; echo \"$1 $2\"; exit 3\n".utf8)
        try? stand.write(to: odd.appendingPathComponent("autocat-attach"))
        let normal = attach(odd, Game.sha256(stand))
        let lines = normal.output.split(separator: "\n").map(String.init)
        check(
            "attach runs a private copy and keeps its result",
            normal.code == 3 && lines.count == 2 && lines[0].hasPrefix("/private/tmp/autocat.")
                && lines[1] == "42 \(odd.path)/autocat-loader.dylib")
        check(
            "attach leaves no folder behind",
            lines.count == 2
                && !FileManager.default.fileExists(atPath: (lines[0] as NSString).deletingLastPathComponent))
        try? Data("#!/bin/sh\necho swapped\n".utf8).write(to: odd.appendingPathComponent("autocat-attach"))
        let swapped = attach(odd, Game.sha256(stand))
        check(
            "attach refuses a swapped helper",
            swapped.code == 1 && swapped.output == "The attach helper was changed, so it was not run\n")
        func reply(_ tags: [String], _ extra: String = "\"draft\":false,\"prerelease\":false") -> Data {
            Data(("[" + tags.map { "{\"tag_name\":\"\($0)\",\(extra)}" }.joined(separator: ",") + "]").utf8)
        }
        check(
            "the newest Mac release is found among Windows releases",
            Update.newest(reply(["v2.0.0", "v1.3.9-mac", "v1.9.0", "v1.3.10-mac"])) == "1.3.10"
                && Update.newest(reply(["v2.0.0", "v1.9.0"])) == nil)
        check(
            "drafts, prereleases and malformed tags are skipped",
            Update.newest(reply(["v1.4.0-mac"], "\"draft\":true,\"prerelease\":false")) == nil
                && Update.newest(reply(["v1.4.0-mac"], "\"draft\":false,\"prerelease\":true")) == nil
                && Update.newest(
                    reply([
                        "1.4.0-mac", "v1.4-mac", "v1.4.0.1-mac", "v01.4.0-mac", "v1.4.0-mac2", "v1.4.x-mac",
                        "v1.4.0\\n-mac", "v1.4.\u{0664}-mac", "v1.4.00000-mac", "v../../x-mac", "-mac", "v-mac",
                    ])) == nil)
        check(
            "damaged and oversized replies are refused",
            Update.newest(Data("nonsense".utf8)) == nil && Update.newest(Data()) == nil
                && Update.newest(reply(["v1.4.0-mac"]) + Data(repeating: 32, count: 3 << 20)) == nil)
        check(
            "versions compare as numbers",
            Update.isNewer("1.3.10", than: "1.3.9") && Update.isNewer("2.0.0", than: "1.9.9")
                && !Update.isNewer("1.3.1", than: "1.3.1") && !Update.isNewer("1.3.0", than: "1.3.1")
                && !Update.isNewer("1.4.0", than: ""))
        check("this build knows its version", Update.numbers(Update.running) != nil)
        check(
            "the notice opens the Mac release page",
            Update.page("1.4.0").absoluteString
                == "https://github.com/kaankutluturk/autocat/releases/tag/v1.4.0-mac")
        check(
            "key rules",
            !Binding(code: 46, modifiers: 0).usable && !Binding(code: 46, modifiers: Binding.shift).usable
                && Binding(code: 97, modifiers: 0).usable && Settings().menuKey.usable
                && Settings().pauseKey.usable)
        check(
            "key name",
            Binding(code: 122, modifiers: Binding.control | Binding.option).name == "ctrl + alt + f1"
                && Settings().menuKey.name == "f6" && Settings().pauseKey.name == "f7"
                && Binding.none.name == "none"
                && Binding(code: 1257, modifiers: 512).name == "shift + wheel down")
        let model = Model(settingsURL: folder.appendingPathComponent("model.json"))
        check("footer text", MenuView.footerText(model) == "waiting for game · paused")
        model.setRate(\.taps, 1000)
        model.setRate(\.emoteRate, 0)
        check("rates are limited", model.settings.taps == 200 && model.settings.emoteRate == 1)
        model.setExtreme(true)
        let pending = !model.settings.extremeRates
        model.confirmExtreme()
        model.setRate(\.taps, 1000)
        let raised = model.settings.taps == 1000
        model.setExtreme(false)
        check(
            "extreme rates need confirming and clamp when turned off",
            pending && raised && model.settings.taps == 200 && !model.settings.extremeRates)
        model.bind(\.pauseKey, to: model.settings.menuKey)
        check(
            "a binding already in use is refused",
            model.settings.pauseKey == Settings().pauseKey
                && model.notice == "Choose a different binding for each action")
        check(
            "accent colors",
            Skin.parse(" #0a14FF") == 0x0A14FF && Skin.parse("12345") == nil && Skin.hex(0x0A14FF) == "0A14FF"
                && ColorWheel.rgb(0, 1, 1) == 0xFF0000 && ColorWheel.rgb(240, 1, 1) == 0x0000FF)

        let path = "/tmp/autocat-test-\(getpid()).sock"
        let listener = socket(AF_UNIX, SOCK_STREAM, 0)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: Array(path.utf8)) }
        _ = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(listener, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        listen(listener, 1)
        Thread.detachNewThread {
            let peer = accept(listener, nil, nil)
            var bytes = [UInt8](repeating: 0, count: 100)
            _ = recv(peer, &bytes, 100, 0)
            for part in ["LOG", "OK\r\nWA"] {
                _ = send(peer, part, part.utf8.count, 0)
                usleep(20000)
            }
            _ = recv(peer, &bytes, 100, 0)
            _ = send(peer, "IT\n", 3, 0)
            close(peer)
        }
        do {
            let client = try ControlSocket(path: path)
            check(
                "split replies are joined",
                try client.exchange("a") == "LOGOK" && client.exchange("b") == "WAIT")
            check("a closed connection is an error", (try? client.exchange("c")) == nil)
        } catch { check("control socket", false) }
        close(listener)
        unlink(path)
        print(failures == 0 ? "ALL PASS" : "\(failures) FAILED")
        return failures == 0 ? 0 : 1
    }
}
