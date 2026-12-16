import Foundation
import AppKit

struct AppEntry: Identifiable, Hashable {
    var id: String { path }
    let name: String
    let path: String
    let bundleID: String
    let size: Int64
    let lastUsed: Date?
    let isApple: Bool
    var icon: NSImage { NSWorkspace.shared.icon(forFile: path) }
}

struct Leftover: Identifiable, Hashable {
    var id: String { path }
    let path: String
    let size: Int64
    var selected = true
}

enum Apps {
    /// When the app was last opened, from Spotlight (more reliable than the file's access date).
    static func lastUsed(_ path: String) -> Date? {
        if let item = MDItemCreate(kCFAllocatorDefault, path as CFString),
           let d = MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date { return d }
        return (try? URL(fileURLWithPath: path).resourceValues(forKeys: [.contentAccessDateKey]))?.contentAccessDate
    }

    /// Sizes for an already-listed set of apps, measured in parallel.
    static func withSizes(_ raw: [AppEntry]) -> [AppEntry] {
        var sizes = [Int64](repeating: 0, count: raw.count)
        sizes.withUnsafeMutableBufferPointer { buf in
            let b = buf
            DispatchQueue.concurrentPerform(iterations: raw.count) { i in b[i] = diskSize(raw[i].path) }
        }
        return zip(raw, sizes).map { a, s in
            AppEntry(name: a.name, path: a.path, bundleID: a.bundleID, size: s, lastUsed: a.lastUsed, isApple: a.isApple)
        }.sorted { $0.size > $1.size }
    }

    private static func diskSize(_ p: String) -> Int64 { Sweep.diskSize(p) }

    /// All apps without sizes (fast), so the list can appear right away.
    static func listUnsized() -> [AppEntry] {
        func diskSize(_ p: String) -> Int64 { 0 }
        var out: [AppEntry] = []
        for dir in ["/Applications", home + "/Applications", "/Applications/Utilities"] {
            for p in children(dir) where p.hasSuffix(".app") {
                guard let b = Bundle(path: p) else { continue }
                let id = b.bundleIdentifier ?? ""
                let name = (b.infoDictionary?["CFBundleDisplayName"] as? String)
                    ?? (b.infoDictionary?["CFBundleName"] as? String)
                    ?? ((p as NSString).lastPathComponent as NSString).deletingPathExtension
                let used = lastUsed(p)
                out.append(AppEntry(name: name, path: p, bundleID: id, size: diskSize(p), lastUsed: used,
                                    isApple: id.hasPrefix("com.apple.")))
            }
            // Folders like /Applications/Unity hold apps one level down
            for p in children(dir) where !p.hasSuffix(".app") && dir == "/Applications" && p != "/Applications/Utilities" {
                for q in children(p) where q.hasSuffix(".app") {
                    guard let b = Bundle(path: q) else { continue }
                    out.append(AppEntry(name: ((q as NSString).lastPathComponent as NSString).deletingPathExtension + " (" + (p as NSString).lastPathComponent + ")",
                                        path: q, bundleID: b.bundleIdentifier ?? "", size: diskSize(q), lastUsed: lastUsed(q), isApple: false))
                }
            }
        }
        return out.sorted { $0.size > $1.size }
    }

    /// Support files the app left in the user's Library, found by bundle id or app name.
    static func leftovers(for app: AppEntry) -> [Leftover] {
        let lib = home + "/Library"
        let places = ["Application Support", "Caches", "Preferences", "Containers", "Group Containers", "Saved Application State",
                      "Logs", "HTTPStorages", "WebKit", "LaunchAgents", "Application Scripts", "Cookies"]
        let id = app.bundleID.lowercased()
        let name = app.name.lowercased().replacingOccurrences(of: " ", with: "")
        guard !id.isEmpty || name.count >= 4 else { return [] }
        var found: [Leftover] = []
        for place in places {
            for p in children(lib + "/" + place) {
                let n = (p as NSString).lastPathComponent.lowercased()
                let squashed = n.replacingOccurrences(of: " ", with: "")
                let matchID = !id.isEmpty && (n == id || n.hasPrefix(id + ".") || n.hasSuffix("." + id) || n.contains(id + ".plist"))
                let matchName = name.count >= 4 && (squashed == name || squashed.hasPrefix(name + "."))
                if (matchID || matchName) && Safety.canRemove(p) {
                    found.append(Leftover(path: p, size: diskSize(p)))
                }
            }
        }
        return found.sorted { $0.size > $1.size }
    }

    static func isRunning(_ app: AppEntry) -> Bool {
        NSWorkspace.shared.runningApplications.contains { $0.bundleURL?.path == app.path || (!app.bundleID.isEmpty && $0.bundleIdentifier == app.bundleID) }
    }
}

struct StartupItem: Identifiable, Hashable {
    var id: String { path }
    let path: String
    let label: String
    let program: String
    let scope: String      // "You", "All users", "System daemon"
    let editable: Bool
    var loaded: Bool
}

enum Startup {
    static func list() -> [StartupItem] {
        let loadedLabels = Set(sh("/bin/launchctl", ["list"]).split(separator: "\n").compactMap { $0.split(separator: "\t").last.map(String.init) })
        var out: [StartupItem] = []
        let dirs: [(String, String, Bool)] = [(home + "/Library/LaunchAgents", "You", true),
                                              ("/Library/LaunchAgents", "All users", false),
                                              ("/Library/LaunchDaemons", "System daemon", false)]
        for (dir, scope, editable) in dirs {
            for p in children(dir) where p.hasSuffix(".plist") {
                let d = NSDictionary(contentsOfFile: p)
                let label = d?["Label"] as? String ?? ((p as NSString).lastPathComponent as NSString).deletingPathExtension
                let prog = (d?["Program"] as? String) ?? ((d?["ProgramArguments"] as? [String])?.first ?? "")
                out.append(StartupItem(path: p, label: label, program: prog, scope: scope, editable: editable,
                                       loaded: loadedLabels.contains(label)))
            }
        }
        return out
    }

    /// Stops a user agent and moves its plist to the Trash.
    static func remove(_ item: StartupItem) -> Bool {
        guard item.editable else { return false }
        sh("/bin/launchctl", ["bootout", "gui/\(getuid())", item.path])
        return (try? FileManager.default.trashItem(at: URL(fileURLWithPath: item.path), resultingItemURL: nil)) != nil
    }
}
