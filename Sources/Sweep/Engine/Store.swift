import Foundation

/// ~/Library/Application Support/Sweep — the clean log and the daily size snapshots.
let supportDir: String = {
    let d = home + "/Library/Application Support/Sweep"
    try? FileManager.default.createDirectory(atPath: d, withIntermediateDirectories: true)
    return d
}()

private func readJSON<T: Decodable>(_ file: String, _ t: T.Type) -> T? {
    guard let d = try? Data(contentsOf: URL(fileURLWithPath: file)) else { return nil }
    return try? JSONDecoder().decode(T.self, from: d)
}
private func writeJSON<T: Encodable>(_ v: T, _ file: String) {
    try? JSONEncoder().encode(v).write(to: URL(fileURLWithPath: file), options: .atomic)
}

// MARK: - Clean log (undo)

struct LogItem: Codable, Hashable {
    let path: String
    let size: Int64
    let trashed: String?   // where it went in the Trash; nil = deleted for good
}

struct LogEntry: Codable, Identifiable {
    var id: Double { date.timeIntervalSince1970 }
    let date: Date
    let source: String
    let freed: Int64
    let trashed: Int64
    let items: [LogItem]
}

enum CleanLog {
    static let file = supportDir + "/log.json"
    private static let lock = NSLock()

    static func load() -> [LogEntry] { readJSON(file, [LogEntry].self) ?? [] }

    static func append(_ e: LogEntry) {
        lock.lock(); defer { lock.unlock() }
        var all = load()
        all.insert(e, at: 0)
        writeJSON(Array(all.prefix(400)), file)
    }

    /// Last time a path was cleaned, from the log.
    static func lastCleaned(_ path: String, in log: [LogEntry]) -> Date? {
        log.first { $0.items.contains { $0.path == path } }?.date
    }

    static func canPutBack(_ i: LogItem) -> Bool {
        guard let t = i.trashed else { return false }
        return exists(t) && !exists(i.path)
    }

    /// Moves an item from the Trash back where it was.
    static func putBack(_ i: LogItem) -> Bool {
        guard canPutBack(i), let t = i.trashed else { return false }
        let parent = (i.path as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: parent, withIntermediateDirectories: true)
        return (try? FileManager.default.moveItem(atPath: t, toPath: i.path)) != nil
    }
}

// MARK: - Daily size snapshots ("what grew")

struct GrowthSnap: Codable {
    let date: Date
    let sizes: [String: Int64]
}

struct GrowthRow: Identifiable {
    var id: String { path }
    let path: String
    let before: Int64
    let now: Int64
    var delta: Int64 { now - before }
}

enum Growth {
    static let file = supportDir + "/growth.json"
    private static let lock = NSLock()

    /// Folders measured every day: each cache, developer folder and app-support folder, plus the big user folders.
    static func tracked() -> [String] {
        var t = children(home + "/Library/Caches") + children(home + "/Library/Developer")
            + children(home + "/Library/Application Support") + children(home + "/Library/Containers")
            + children(home + "/Library/Group Containers")
        t += ["~/Downloads", "~/Desktop", "~/Documents", "~/Movies", "~/Pictures", "~/Projects", "~/.npm", "~/.cache",
              "~/.vscode/extensions", "~/.Trash", "/Applications"].map(expand)
        return t.filter(exists)
    }

    static func load() -> [GrowthSnap] { readJSON(file, [GrowthSnap].self) ?? [] }

    /// Measures every tracked folder (slow: run in the background) and saves the snapshot.
    @discardableResult
    static func record() -> GrowthSnap {
        var sizes: [String: Int64] = [:]
        for p in tracked() {
            let s = diskSize(p)
            if s >= 10_000_000 { sizes[p] = s }
        }
        let snap = GrowthSnap(date: Date(), sizes: sizes)
        lock.lock(); defer { lock.unlock() }
        var all = load()
        all.append(snap)
        writeJSON(Array(all.suffix(90)), file)
        return snap
    }

    /// Change between the latest snapshot and the one about `days` days earlier.
    static func deltas(days: Int) -> (from: Date, to: Date, rows: [GrowthRow])? {
        let all = load()
        guard all.count >= 2, let latest = all.last else { return nil }
        let target = latest.date.addingTimeInterval(-Double(days) * 86400)
        let base = all.dropLast().first(where: { $0.date >= target }) ?? all[all.count - 2]
        var rows: [GrowthRow] = []
        for p in Set(latest.sizes.keys).union(base.sizes.keys) {
            let a = base.sizes[p] ?? 0, b = latest.sizes[p] ?? 0
            if abs(b - a) >= 20_000_000 { rows.append(GrowthRow(path: p, before: a, now: b)) }
        }
        return (base.date, latest.date, rows.sorted { $0.delta > $1.delta })
    }
}

/// Readable name for a path: "~/Library/Caches/BraveSoftware" → "BraveSoftware (Caches)".
func friendly(_ path: String) -> String {
    let name = (path as NSString).lastPathComponent
    let parent = ((path as NSString).deletingLastPathComponent as NSString).lastPathComponent
    if path == home + "/.Trash" { return "Trash" }
    if ["Caches", "Application Support", "Containers", "Group Containers", "Developer"].contains(parent) {
        return "\(JunkScanner.prettyName(name)) (\(parent))"
    }
    return name
}
