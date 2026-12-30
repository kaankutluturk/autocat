import Foundation

enum Update {
    static let running = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    private static let limit = 2 << 20

    // Windows releases share the list, so the latest release is not the latest Mac release.
    private static let list = URL(
        string: "https://api.github.com/repos/kaankutluturk/autocat/releases?per_page=100")!

    private struct Release: Decodable { let tag_name: String, draft: Bool, prerelease: Bool }

    static func page(_ version: String) -> URL {
        URL(string: "https://github.com/kaankutluturk/autocat/releases/tag/v\(version)-mac")!
    }

    // One to four ASCII digits per part, without a leading zero.
    static func numbers(_ version: String) -> [Int]? {
        let part = "(0|[1-9][0-9]{0,3})"
        guard version.range(of: "\\A\(part)\\.\(part)\\.\(part)\\z", options: .regularExpression) != nil
        else { return nil }
        return version.split(separator: ".").compactMap { Int($0) }
    }

    // The newest Mac version in a reply, or nil when the reply is not usable.
    static func newest(_ reply: Data) -> String? {
        guard reply.count <= limit, let releases = try? JSONDecoder().decode([Release].self, from: reply)
        else { return nil }
        return releases.filter { !$0.draft && !$0.prerelease }.map(\.tag_name)
            .filter { $0.hasPrefix("v") && $0.hasSuffix("-mac") }.map { String($0.dropFirst().dropLast(4)) }
            .compactMap { version in numbers(version).map { (version, $0) } }
            .max { $0.1.lexicographicallyPrecedes($1.1) }?.0
    }

    static func isNewer(_ version: String, than running: String) -> Bool {
        guard let new = numbers(version), let old = numbers(running) else { return false }
        return old.lexicographicallyPrecedes(new)
    }

    private static func fetch() async throws -> Data? {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForResource = 10
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        // Without these the system sends its own version and the user's languages.
        configuration.httpAdditionalHeaders = ["User-Agent": "AutoCat", "Accept-Language": "en"]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(from: list)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        var reply = Data()
        for try await byte in bytes {
            reply.append(byte)
            if reply.count > limit { return nil }
        }
        return reply
    }

    static func check() async -> String? {
        do {
            guard let reply = try await fetch(), let version = newest(reply) else {
                Log.shared.write("Update", "result=failed reason=response")
                return nil
            }
            let newer = isNewer(version, than: running)
            Log.shared.write("Update", newer ? "result=newer latest=\(version)" : "result=none")
            return newer ? version : nil
        } catch {
            Log.shared.write("Update", "result=failed reason=network")
            return nil
        }
    }
}
