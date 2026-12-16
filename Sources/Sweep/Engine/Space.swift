import Foundation

struct SpaceNode: Identifiable, Hashable {
    var id: String { path }
    let path: String
    let name: String
    let size: Int64
    let isDir: Bool
}

struct BigFile: Identifiable, Hashable {
    var id: String { path }
    let path: String
    let size: Int64
    let lastOpened: Date?
    let kind: String
    var added: Date? = nil
    var selected = false
}

enum Space {
    /// Children of a folder with their sizes, biggest first. Sizes are measured in parallel.
    static func scan(_ dir: String) async -> [SpaceNode] {
        let kids = children(dir)
        return await withTaskGroup(of: SpaceNode?.self) { g in
            for p in kids {
                g.addTask {
                    var isDir: ObjCBool = false
                    FileManager.default.fileExists(atPath: p, isDirectory: &isDir)
                    let pkg = p.hasSuffix(".app") || p.hasSuffix(".photoslibrary") || p.hasSuffix(".bundle")
                    return SpaceNode(path: p, name: (p as NSString).lastPathComponent, size: diskSize(p), isDir: isDir.boolValue && !pkg)
                }
            }
            var out: [SpaceNode] = []
            for await n in g { if let n { out.append(n) } }
            return out.sorted { $0.size > $1.size }
        }
    }

    /// Items in Downloads added more than `days` days ago (files and folders, 1 MB and up).
    static func oldDownloads(days: Int) -> [BigFile] {
        let cutoff = Date().addingTimeInterval(-Double(days) * 86400)
        return children(home + "/Downloads").compactMap { p in
            let rv = try? URL(fileURLWithPath: p).resourceValues(forKeys: [.addedToDirectoryDateKey, .contentModificationDateKey,
                                                                           .contentAccessDateKey, .localizedTypeDescriptionKey])
            let added = rv?.addedToDirectoryDate ?? rv?.contentModificationDate
            guard let a = added, a < cutoff else { return nil }
            let size = diskSize(p)
            guard size >= 1_000_000 else { return nil }
            return BigFile(path: p, size: size, lastOpened: rv?.contentAccessDate, kind: rv?.localizedTypeDescription ?? "File", added: a)
        }.sorted { $0.size > $1.size }
    }

    /// Files over `minBytes` in the home folder, via Spotlight (fast), skipping Library internals.
    static func bigFiles(minBytes: Int64) -> [BigFile] {
        // A direct search: Spotlight's index can be incomplete and skips hidden folders.
        let out = sh("/usr/bin/find", [home, "-xdev", "-type", "f", "-size", "+\(minBytes / 1024)k",
                                       "-not", "-path", home + "/Library/*", "-not", "-path", home + "/.Trash/*"])
        let fm = FileManager.default
        return out.split(separator: "\n").compactMap { s in
            let p = String(s)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: p, isDirectory: &isDir), !isDir.boolValue else { return nil }
            if p.hasPrefix(home + "/Library/") && !p.hasPrefix(home + "/Library/Mobile Documents") { return nil }
            if p.contains(".app/") || p.contains("/.Trash/") { return nil }
            let rv = try? URL(fileURLWithPath: p).resourceValues(forKeys: [.totalFileAllocatedSizeKey, .contentAccessDateKey, .localizedTypeDescriptionKey])
            let size = Int64(rv?.totalFileAllocatedSize ?? 0)
            guard size >= minBytes / 2 else { return nil }   // skip mostly-empty sparse files
            return BigFile(path: p, size: size, lastOpened: rv?.contentAccessDate, kind: rv?.localizedTypeDescription ?? "File")
        }.sorted { $0.size > $1.size }
    }
}
