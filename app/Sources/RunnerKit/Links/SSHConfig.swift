import Foundation
import RunnerWire

/// The hosts that the user already named in their ssh config.
public enum SSHConfig {
    public static func hosts(in file: URL = .homeDirectory.appending(path: ".ssh/config")) -> [String] {
        hosts((try? String(contentsOf: file, encoding: .utf8)) ?? "")
    }

    /// Whether this Mac has a key that `ssh-copy-id` can give to another one.
    public static func hasKey(in folder: URL = .homeDirectory.appending(path: ".ssh")) -> Bool {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return files.contains { $0.hasPrefix("id_") && $0.hasSuffix(".pub") }
    }

    static func hosts(_ config: String) -> [String] {
        var seen: Set<String> = []
        return config.split(whereSeparator: \.isNewline).flatMap { line -> [String] in
            let words = line.split { $0.isWhitespace || $0 == "=" }
            guard words.first?.lowercased() == "host" else { return [] }
            return words.dropFirst().prefix { !$0.hasPrefix("#") }.map(String.init)
        }.filter { host in
            !host.contains { "*?!\"".contains($0) } && LineConnection.isValidHost(host) && seen.insert(host).inserted
        }
    }
}
