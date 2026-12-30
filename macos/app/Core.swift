import CryptoKit
import Darwin
import Foundation

struct Settings: Codable, Equatable {
    var taps = 10, emoteRate = 10
    var clicker = false, emoting = false, gifts = false, pawPass = false, exchange = false, instaGift = false
    var extremeRates = false
    var accent = 0xE0A189
    var lastTokenGrant: Double = 0
    // F6 and F7, as Mac keyboards have no Insert key.
    var menuKey = Binding(code: 97, modifiers: 0)
    var pauseKey = Binding(code: 98, modifiers: 0)

    static let normalTaps = 200, normalEmotes = 100, maximum = 100_000_000

    init() {}

    // A missing or damaged entry falls back to its default instead of discarding the file.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
            ((try? c.decodeIfPresent(T.self, forKey: key)) ?? nil) ?? fallback
        }
        let d = Settings()
        taps = read(.taps, d.taps)
        emoteRate = read(.emoteRate, d.emoteRate)
        clicker = read(.clicker, false)
        emoting = read(.emoting, false)
        gifts = read(.gifts, false)
        pawPass = read(.pawPass, false)
        exchange = read(.exchange, false);
        instaGift = read(.instaGift, false)
        extremeRates = read(.extremeRates, false)
        accent = read(.accent, d.accent)
        lastTokenGrant = read(.lastTokenGrant, 0)
        menuKey = read(.menuKey, d.menuKey)
        pauseKey = read(.pauseKey, d.pauseKey)
        validate()
    }

    mutating func validate() {
        taps = max(1, min(extremeRates ? Settings.maximum : Settings.normalTaps, taps))
        emoteRate = max(1, min(extremeRates ? Settings.maximum : Settings.normalEmotes, emoteRate))
        accent &= 0xFFFFFF
        if !lastTokenGrant.isFinite || lastTokenGrant < 0
            || lastTokenGrant > Date().timeIntervalSince1970 + 86400
        {
            lastTokenGrant = 0
        }
        if !menuKey.usable { menuKey = Settings().menuKey }
        if !pauseKey.usable { pauseKey = Settings().pauseKey }
        if menuKey == pauseKey, menuKey != .none {
            pauseKey = Settings().pauseKey
            menuKey = Settings().menuKey
        }
    }

    static func load(_ url: URL) -> Settings {
        guard let data = try? Data(contentsOf: url),
            let value = try? JSONDecoder().decode(Settings.self, from: data)
        else { return Settings() }
        return value
    }

    func save(_ url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: url, options: .atomic)
    }
}

struct Binding: Codable, Equatable {
    static let command = 256, shift = 512, option = 2048, control = 4096
    static let mouse = 1000, wheel = 1256
    static let none = Binding(code: -1, modifiers: 0)
    var code: Int
    var modifiers: Int
    var isMouse: Bool { code >= Binding.mouse }

    static let functionKeys: Set<Int> = [
        122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80, 90,
        114, 115, 116, 117, 119, 121,
    ]
    // A bare letter as a system-wide key would swallow it in every other app.
    var usable: Bool {
        modifiers & ~Binding.shift != 0 || Binding.functionKeys.contains(code) || isMouse || self == .none
    }
}

enum Paths {
    static let settings = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/AutoCat/settings.json")
    static let logs = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
        "Library/Logs/AutoCat")
    static let temporary: String = {
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        return confstr(_CS_DARWIN_USER_TEMP_DIR, &buffer, buffer.count) > 0
            ? String(cString: buffer) : "/tmp/"
    }()
    static let component = settings.deletingLastPathComponent().appendingPathComponent("component")
}

final class Log {
    static let shared = Log()
    let session = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
    private let queue = DispatchQueue(label: "autocat.log")
    private var handle: FileHandle?
    private let stamp: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    func start() {
        let files = FileManager.default
        try? files.createDirectory(at: Paths.logs, withIntermediateDirectories: true)
        // Keep the seven newest sessions of each kind, as on Windows.
        for prefix in ["menu-", "diagnostic-"] {
            let old =
                ((try? files.contentsOfDirectory(
                    at: Paths.logs, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [])
                .filter { $0.lastPathComponent.hasPrefix(prefix) && $0.pathExtension == "log" }
                .sorted { Log.modified($0) > Log.modified($1) }
            for file in old.dropFirst(7) {
                for suffix in ["", ".1", ".2", ".game.active"] {
                    try? files.removeItem(atPath: file.path + suffix)
                }
            }
        }
        let url = Paths.logs.appendingPathComponent("menu-\(session).log")
        files.createFile(atPath: url.path, contents: nil)
        handle = try? FileHandle(forWritingTo: url)
        write("Session", "start \(Log.summary)")
    }

    private static func modified(_ url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
            ?? .distantPast
    }

    static var summary: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        return
            "AutoCat=\(version) platform=macOS session=\(shared.session) OS=\(ProcessInfo.processInfo.operatingSystemVersionString)"
    }

    func write(_ subsystem: String, _ message: String) {
        let line =
            "\(stamp.string(from: Date())) [menu] [\(subsystem)] "
            + message.replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: NSHomeDirectory(), with: "~") + "\n"
        queue.async { [handle] in handle?.write(Data(line.utf8)) }
    }

    // What the game's component needs to join this session's log.
    var handshake: String { "LOG|\(session)|2|\(Data(Paths.logs.path.utf8).base64EncodedString())" }
}

struct GameState: Equatable {
    var ready = false
    var normalTokens = -1, emoteTokens = -1
    var possible = 0, claims = 0, exchanges = 0
    var frameMs = 0.0, peakMs = 0.0, emoteBudget = 0.0
    var message = "", pawPass = ""
    var waiting = false

    static func parse(_ line: String) -> GameState {
        let p = line.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        var s = GameState()
        if p.count >= 21, p[0] == "OK" {
            s.ready = (Int(p[1]) ?? -1) >= 0 && (Int(p[2]) ?? -1) >= 0
            s.possible = Int(p[8]) ?? 0
            s.claims = Int(p[9]) ?? 0
            s.exchanges = Int(p[10]) ?? 0
            s.message = text(p[11])
            s.frameMs = Double(p[15]) ?? 0
            s.peakMs = Double(p[16]) ?? 0
            s.emoteBudget = Double(p[17]) ?? 0
            s.normalTokens = Int(p[18]) ?? -1
            s.emoteTokens = Int(p[19]) ?? -1
            s.pawPass = text(p[20])
        } else if p.count > 1, p[0] == "ERROR" {
            s.message = text(p[1])
        } else if p[0] == "WAIT" {
            s.waiting = true
        }
        return s
    }

    private static func text(_ value: String) -> String {
        Data(base64Encoded: value).flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }
}

// Steam grants a normal and an emote token at most every 30 minutes and does not announce the next one.
struct TokenClock {
    static let interval: TimeInterval = 1800
    var lastGrant: TimeInterval = 0
    private var normal = -1, emote = -1
    private var zeroSince: TimeInterval = 0

    init(lastGrant: TimeInterval = 0) { self.lastGrant = lastGrant }

    mutating func observe(_ n: Int, _ e: Int, now: TimeInterval) {
        if n < 0 || e < 0 { return }
        // Inventory refreshes read 0/0 for under a second.
        if n == 0, e == 0, normal > 0 || emote > 0 {
            if zeroSince == 0 { zeroSince = now }
            if now - zeroSince < 5 { return }
        }
        zeroSince = 0
        let dn = n - normal, de = e - emote
        if normal >= 0, emote >= 0, (0...1).contains(dn), (0...1).contains(de), dn + de > 0 {
            lastGrant = now
        }
        normal = n
        emote = e
    }

    func next(_ n: Int, _ e: Int, now: TimeInterval) -> String {
        if n >= 10, e >= 10 { return "full" }
        if lastGrant == 0 { return "within 31 min" }
        let left = lastGrant + TokenClock.interval - now
        return left > 0 ? "~\(Int(left) / 60):" + String(format: "%02d", Int(left) % 60) : "any moment"
    }
}

// The game's control pipe: Mono on macOS implements a named pipe as a Unix socket in the temporary folder.
final class ControlSocket {
    struct Failure: Error { let text: String }
    private let descriptor: Int32
    private var buffer = Data()

    static func path(_ pid: pid_t) -> String { Paths.temporary + "CoreFxPipe_autocat-control-\(pid)" }

    init(path: String) throws {
        descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw Failure(text: "no socket") }
        var one: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        var limit = timeval(tv_sec: 2, tv_usec: 500_000)
        setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(descriptor, SOL_SOCKET, SO_SNDTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else {
            close(descriptor)
            throw Failure(text: "socket path too long")
        }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard result == 0 else {
            close(descriptor)
            throw Failure(text: "not listening")
        }
    }

    deinit { close(descriptor) }

    func exchange(_ line: String) throws -> String {
        let data = Array((line + "\n").utf8)
        var sent = 0
        while sent < data.count {
            let n = data[sent...].withUnsafeBytes { send(descriptor, $0.baseAddress, $0.count, 0) }
            if n <= 0 { throw Failure(text: "connection closed") }
            sent += n
        }
        while true {
            if let end = buffer.firstIndex(of: 10) {
                let reply = String(decoding: buffer[buffer.startIndex..<end], as: UTF8.self)
                buffer.removeSubrange(buffer.startIndex...end)
                return reply.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if buffer.count > 65536 { throw Failure(text: "unexpected reply") }
            var chunk = [UInt8](repeating: 0, count: 4096)
            let n = recv(descriptor, &chunk, chunk.count, 0)
            if n <= 0 { throw Failure(text: "connection closed") }
            buffer.append(contentsOf: chunk[0..<n])
        }
    }
}

enum Game {
    static let executable = "/BongoCat.app/Contents/MacOS/BongoCat"

    static func running() -> pid_t? {
        var pids = [pid_t](repeating: 0, count: 8192)
        let count = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size)))
        guard count > 0 else { return nil }
        var path = [CChar](repeating: 0, count: 4096)
        for pid in pids.prefix(min(count, pids.count)) where pid > 0 {
            if proc_pidpath(pid, &path, UInt32(path.count)) > 0, String(cString: path).hasSuffix(executable) {
                return pid
            }
        }
        return nil
    }

    // Writes the parts that go into the game to AutoCat's own folder. macOS marks every file of a downloaded
    // app, and refuses to load a marked library into another program even after the app itself was approved.
    // Returns the checksum of the attach helper.
    static func unpack(to folder: URL) throws -> String {
        var checksum = ""
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        for name in ["autocat-loader.dylib", "autocat-attach", "autocat.runtime.dll"] {
            let target = folder.appendingPathComponent(name)
            let data = try Data(contentsOf: Bundle.main.resourceURL!.appendingPathComponent(name))
            try data.write(to: target, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: target.path)
            if name == "autocat-attach" { checksum = sha256(data) }
        }
        return checksum
    }

    static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    // The component folder is writable without a password, so only a checked copy in a private folder runs as root.
    static func attachCommand(_ pid: pid_t, _ folder: URL, _ checksum: String) -> String {
        func quoted(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        return """
            d=$(/usr/bin/mktemp -d /private/tmp/autocat.XXXXXXXXXX) || exit 1
            trap '/bin/rm -rf "$d"' EXIT
            /bin/cat \(quoted(folder.path + "/autocat-attach")) > "$d/autocat-attach" || exit 1
            if [ "$(/usr/bin/shasum -a 256 < "$d/autocat-attach")" != '\(checksum)  -' ]; then
            echo 'The attach helper was changed, so it was not run' >&2; exit 1; fi
            /bin/chmod 700 "$d/autocat-attach" || exit 1
            "$d/autocat-attach" \(pid) \(quoted(folder.path + "/autocat-loader.dylib"))
            """
    }

    // Attaches to a running game. macOS shows its own password dialog; AutoCat never sees the password.
    static func attach(_ pid: pid_t) -> String? {
        let checksum: String
        do { checksum = try unpack(to: Paths.component) } catch {
            Log.shared.write("Connection", "unpack failed: \(error.localizedDescription)")
            return "Could not prepare the game component"
        }
        let command = attachCommand(pid, Paths.component, checksum)
        let literal = command.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(
            of: "\"", with: "\\\"")
        let process = Process(), errors = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = [
            "-e",
            "do shell script \"\(literal)\" with prompt \"AutoCat needs to attach to Bongo Cat.\" with administrator privileges",
        ]
        // The root shell inherits this environment.
        process.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
        process.standardError = errors
        process.standardOutput = FileHandle.nullDevice
        do { try process.run() } catch { return "Could not start the attach helper" }
        let text = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        if process.terminationStatus == 0 { return nil }
        if text.contains("-128") { return "attach cancelled" }
        // osascript wraps the helper's own message: "0:59: execution error: <message> (1)".
        let message = text.components(separatedBy: "execution error: ").last ?? text
        return message.replacingOccurrences(of: #"\s*\(-?\d+\)\s*$"#, with: "", options: .regularExpression)
    }

    static func loaderStatus(_ pid: pid_t) -> String? {
        (try? String(contentsOfFile: Paths.temporary + "autocat-loader-\(pid).txt", encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

struct Command: Equatable {
    var running = false
    var settings = Settings()
    var giftRequest = 0

    var line: String {
        func b(_ v: Bool) -> String { v ? "1" : "0" }
        let s = settings
        return
            "SET|\(b(running))|\(b(running && s.gifts))|\(b(running && s.exchange))|\(b(running && s.emoting))|\(s.emoteRate)|"
            + "\(b(s.instaGift))|0|\(b(running && s.pawPass))|\(giftRequest)|\(b(running && s.clicker))|\(s.taps)"
    }
}
