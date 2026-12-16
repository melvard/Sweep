import Foundation

/// The one place that decides what Sweep is never allowed to delete.
enum Safety {
    /// Paths (and everything inside them) that are never removed.
    static let protected: [String] = [
        "/System", "/bin", "/sbin", "/usr", "/private/var/db", "/Library/Apple",
        "/Applications/Unity/6000.3.28f1",           // example: an editor version you never want removed
        "/Applications/Unity/Hub/Editor/6000.3.28f1",
        home + "/Library/Mobile Documents",           // iCloud Drive
        home + "/Library/Keychains",
        home + "/Library/Mail",
        home + "/Library/Messages",
        home + "/Library/Photos",
        home + "/Pictures/Photos Library.photoslibrary",
        home + "/Library/Application Support/MobileSync", // iPhone backups: shown, never auto-removed
        home + "/Library/Application Support/Sweep",      // Sweep's own history
    ]

    /// Exact paths that may not be removed themselves (their contents may be).
    static let roots: Set<String> = [
        "/", "/Applications", "/Library", "/Users", home,
        home + "/Library", home + "/Library/Caches", home + "/Library/Logs", home + "/Library/Application Support",
        home + "/Documents", home + "/Desktop", home + "/Downloads", home + "/Projects", home + "/Pictures",
        home + "/Movies", home + "/Music", home + "/.Trash", home + "/.vscode", home + "/.vscode/extensions",
        "/Applications/Unity", "/Applications/Unity/Hub", "/Applications/Unity/Hub/Editor",
    ]

    static func canRemove(_ path: String) -> Bool {
        let p = (path as NSString).standardizingPath
        if roots.contains(p) { return false }
        for q in protected where p == q || p.hasPrefix(q + "/") { return false }
        return p.hasPrefix(home + "/") || p.hasPrefix("/Applications/")
    }

    /// Personal documents are never selected automatically.
    static func isPersonal(_ path: String) -> Bool {
        ["/Documents/", "/Desktop/", "/Pictures/", "/Movies/", "/Music/", "/Projects/"].contains { path.hasPrefix(home + $0) }
    }
}

enum RemoveMethod: String, Codable { case delete = "Delete", trash = "Move to Trash" }

struct CleanItem {
    let path: String
    let method: RemoveMethod
    var size: Int64 = -1
}

struct CleanResult {
    var freed: Int64 = 0     // space freed now (deleted items)
    var trashed: Int64 = 0   // moved to the Trash (freed once the Trash is emptied)
    var removed = 0
    var failed: [String] = []
}

enum Cleaner {
    /// Removes the given items and writes them to the clean log.
    /// `.delete` is for caches and logs that apps rebuild; everything else goes to the Trash so it can be put back.
    static func remove(_ items: [CleanItem], source: String) -> CleanResult {
        var r = CleanResult()
        var logged: [LogItem] = []
        let fm = FileManager.default
        for it in items {
            let path = it.path
            guard Safety.canRemove(path), exists(path) else { r.failed.append(path); continue }
            let size = it.size >= 0 ? it.size : diskSize(path)
            do {
                if it.method == .trash {
                    var out: NSURL?
                    try fm.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: &out)
                    logged.append(LogItem(path: path, size: size, trashed: out?.path))
                    r.trashed += size
                } else {
                    sh("/bin/chmod", ["-R", "u+w", path])
                    try fm.removeItem(atPath: path)
                    logged.append(LogItem(path: path, size: size, trashed: nil))
                    r.freed += size
                }
                r.removed += 1
            } catch {
                r.failed.append(path)
            }
        }
        if !logged.isEmpty {
            CleanLog.append(LogEntry(date: Date(), source: source, freed: r.freed, trashed: r.trashed, items: logged))
        }
        return r
    }

    /// Empties the user's Trash (needs Full Disk Access).
    static func emptyTrash() -> CleanResult {
        var r = CleanResult()
        var logged: [LogItem] = []
        for p in children(home + "/.Trash") {
            let s = diskSize(p)
            do { try FileManager.default.removeItem(atPath: p); r.removed += 1; r.freed += s; logged.append(LogItem(path: p, size: s, trashed: nil)) }
            catch { r.failed.append(p) }
        }
        if !logged.isEmpty { CleanLog.append(LogEntry(date: Date(), source: "Empty Trash", freed: r.freed, trashed: 0, items: logged)) }
        return r
    }
}

/// Caches that are always safe to delete without asking: update downloads, browser caches, package caches.
enum AutoClean {
    static func safePaths() -> [String] {
        var out: [String] = []
        for p in children(home + "/Library/Caches") {
            let n = (p as NSString).lastPathComponent.lowercased()
            if n.hasSuffix(".shipit") || n.contains("updater") || n.contains("update") && n.contains("cache")
                || ["bravesoftware", "google", "homebrew", "com.unity3d.unityeditor", "unity", "pip", "yarn",
                    "com.spotify.client", "mozilla", "firefox"].contains(n) {
                out.append(p)
            }
        }
        out += ["~/Library/Developer/CoreSimulator/Caches", "~/.npm/_cacache", "~/Library/Developer/Xcode/DerivedData"].map(expand)
        return out.filter(exists)
    }
}
