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

/// A part of the disk the History screen can be limited to.
struct GrowthScope: Hashable, Identifiable {
    var id: String { path ?? "" }
    let title: String
    let path: String?          // nil = the whole Mac
    var custom = false
}

enum Growth {
    static let file = supportDir + "/growth.json"
    private static let lock = NSLock()
    private static let libraryGroups = ["Caches", "Application Support", "Containers", "Group Containers", "Developer"]
    static let defaultFolders = ["~/Downloads", "~/Desktop", "~/Documents", "~/Movies", "~/Pictures", "~/Projects"]

    /// Folders whose sub-folders are measured one by one, so the History screen can show what grew inside them.
    static var folders: [String] {
        get { (UserDefaults.standard.stringArray(forKey: "growthFolders") ?? defaultFolders).map(expand).filter(exists) }
        set { UserDefaults.standard.set(newValue.map { $0.replacingOccurrences(of: home, with: "~") }, forKey: "growthFolders") }
    }

    static func addFolder(_ path: String) {
        var f = folders
        if !f.contains(path) { f.append(path); folders = f }
    }

    static func removeFolder(_ path: String) { folders = folders.filter { $0 != path } }

    /// The choices for the folder picker: the whole Mac, the Library groups, then the watched folders.
    static func scopes() -> [GrowthScope] {
        var out = [GrowthScope(title: "Whole Mac", path: nil)]
        out += libraryGroups.map { GrowthScope(title: "Library › \($0)", path: home + "/Library/" + $0) }.filter { exists($0.path!) }
        let defaults = Set(defaultFolders.map(expand))
        out += folders.map { GrowthScope(title: $0.replacingOccurrences(of: home, with: "~"), path: $0, custom: !defaults.contains($0)) }
        return out
    }

    /// Folders measured every day: each cache, developer folder and app-support folder, the big user folders,
    /// and the sub-folders of every watched folder.
    static func tracked() -> [String] {
        var t = libraryGroups.flatMap { children(home + "/Library/" + $0) }
        t += ["~/.npm", "~/.cache", "~/.vscode/extensions", "~/.Trash", "/Applications"].map(expand)
        for f in folders { t.append(f); t += children(f) }
        return Array(Set(t)).filter(exists)
    }

    static func load() -> [GrowthSnap] { readJSON(file, [GrowthSnap].self) ?? [] }

    /// Measures every tracked folder (slow: run in the background) and saves the snapshot.
    @discardableResult
    static func record() -> GrowthSnap {
        var sizes: [String: Int64] = [:]
        let paths = tracked()
        let q = DispatchQueue(label: "growth")
        DispatchQueue.concurrentPerform(iterations: paths.count) { i in
            let s = diskSize(paths[i])
            if s >= 10_000_000 { q.sync { sizes[paths[i]] = s } }
        }
        let snap = GrowthSnap(date: Date(), sizes: sizes)
        lock.lock(); defer { lock.unlock() }
        var all = load()
        all.append(snap)
        writeJSON(Array(all.suffix(120)), file)
        return snap
    }

    struct Result {
        let from: Date, to: Date, rows: [GrowthRow]
        let wanted: Date          // the date that was asked for
        var short: Bool { from.timeIntervalSince(wanted) > 12 * 3600 }   // not enough history yet
    }

    /// Change between the latest snapshot and the one about `days` days earlier, limited to `scope`.
    /// Whole Mac: one row per tracked folder (watched folders as a whole). A folder: one row per sub-folder.
    static func deltas(days: Int, scope: String? = nil) -> Result? {
        var all = load()
        if let scope {   // only measurements taken while this folder was watched
            all = all.filter { $0.sizes.keys.contains { $0.hasPrefix(scope + "/") } }
        }
        guard all.count >= 2, let latest = all.last else { return nil }
        let target = latest.date.addingTimeInterval(-Double(days) * 86400)
        let base = all.dropLast().last(where: { $0.date <= target.addingTimeInterval(6 * 3600) }) ?? all.first!
        let watched = Set(folders)
        let parent = { (p: String) in (p as NSString).deletingLastPathComponent }
        var rows: [GrowthRow] = []
        for p in Set(latest.sizes.keys).union(base.sizes.keys) {
            if let scope { guard parent(p) == scope else { continue } }
            else if watched.contains(parent(p)) { continue }           // counted in the folder itself
            let a = base.sizes[p] ?? 0, b = latest.sizes[p] ?? 0
            if abs(b - a) >= (scope == nil ? 20_000_000 : 5_000_000) { rows.append(GrowthRow(path: p, before: a, now: b)) }
        }
        return Result(from: base.date, to: latest.date, rows: rows.sorted { $0.delta > $1.delta }, wanted: target)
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
