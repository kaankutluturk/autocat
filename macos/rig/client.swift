import Darwin
import Foundation

// usage: client <pid> <seconds> <log folder>
// Joins the component as the menu does, asks for 50 taps a second, then pauses.
@main struct Client {
    static func connect(_ pid: pid_t, attempts: Int) -> ControlSocket? {
        for _ in 0..<attempts where kill(pid, 0) == 0 {
            if let socket = try? ControlSocket(path: ControlSocket.path(pid)) { return socket }
            usleep(100_000)
        }
        return nil
    }

    static func main() throws {
        let pid = pid_t(CommandLine.arguments[1])!, seconds = Double(CommandLine.arguments[2])!
        var command = Command()
        command.settings.taps = 50
        command.settings.clicker = true
        command.running = true
        do {
            guard let socket = connect(pid, attempts: 150) else {
                print("no control socket, loader says: \(Game.loaderStatus(pid) ?? "nothing")")
                exit(1)
            }
            let folder = Data(CommandLine.arguments[3].utf8).base64EncodedString()
            let log = try socket.exchange("LOG|\(String(repeating: "a", count: 32))|2|\(folder)")
            print("found game: \(Game.running() == pid), log: \(log)")
            let end = Date().addingTimeInterval(seconds)
            var last = ""
            while Date() < end {
                last = try socket.exchange(command.line)
                usleep(100_000)
            }
            print("last state: \(last)")
        }
        // Closing and reopening the menu must never disturb the game.
        command.settings.clicker = false
        for round in 1...8 {
            command.running = round % 2 == 0
            guard let socket = connect(pid, attempts: 30) else {
                print("reconnect \(round) failed")
                exit(1)
            }
            _ = try socket.exchange(command.line)
        }
        print("8 reconnects ok, alive: \(kill(pid, 0) == 0)")
    }
}
