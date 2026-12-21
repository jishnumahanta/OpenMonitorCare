import Foundation

/// Remembers displays that did not answer DDC/CI, so commands do not pay a ~6 s kernel timeout every run.
/// Entries expire after `ttl`. `openmonitorcare list` and `--recheck` always probe again.
public struct SilentDisplayCache: Sendable {
    public let url: URL
    public let ttl: TimeInterval

    public init(
        url: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("OpenMonitorCare/silent-displays.json"),
        ttl: TimeInterval = 600
    ) {
        self.url = url
        self.ttl = ttl
    }

    public func isKnownSilent(_ identifier: String, now: Date = Date()) -> Bool {
        guard let since = load()[identifier] else { return false }
        return now.timeIntervalSince(since) < ttl
    }

    public func record(_ identifier: String, silent: Bool, now: Date = Date()) {
        var entries = load()
        if silent { entries[identifier] = now } else { entries[identifier] = nil }
        save(entries)
    }

    private func load() -> [String: Date] {
        guard let data = try? Data(contentsOf: url) else { return [:] }
        return (try? JSONDecoder().decode([String: Date].self, from: data)) ?? [:]
    }

    private func save(_ entries: [String: Date]) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(entries).write(to: url, options: .atomic)
    }
}
