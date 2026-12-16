import Foundation
import CryptoKit

struct DupFile: Identifiable, Hashable {
    var id: String { path }
    let path: String
    let modified: Date
    var selected: Bool
}

struct DupGroup: Identifiable {
    let id = UUID()
    let size: Int64
    var files: [DupFile]
    var wasted: Int64 { size * Int64(max(0, files.count - 1)) }
}

/// Finds exact copies (same content) by size, then a quick hash of the first 64 KB, then a full hash.
enum Dupes {
    static let roots = ["~/Downloads", "~/Desktop", "~/Documents"].map(expand)
    static let skipDirs: Set<String> = ["node_modules", "Library", ".git", "venv", ".venv", "build", "Build", "DerivedData",
                                        "Temp", "obj", "Logs", "__pycache__", ".build"]

    static func scan(minSize: Int64 = 1_000_000, progress: @escaping (String) -> Void) -> [DupGroup] {
        var bySize: [Int64: [String]] = [:]
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey, .isSymbolicLinkKey]
        for root in roots where exists(root) {
            progress("Listing \((root as NSString).lastPathComponent)…")
            guard let en = fm.enumerator(at: URL(fileURLWithPath: root), includingPropertiesForKeys: keys,
                                         options: [.skipsHiddenFiles, .skipsPackageDescendants], errorHandler: { _, _ in true }) else { continue }
            for case let url as URL in en {
                guard let v = try? url.resourceValues(forKeys: Set(keys)) else { continue }
                if v.isDirectory == true { if skipDirs.contains(url.lastPathComponent) { en.skipDescendants() }; continue }
                if v.isSymbolicLink == true { continue }
                let s = Int64(v.fileSize ?? 0)
                if s >= minSize { bySize[s, default: []].append(url.path) }
            }
        }
        var groups: [DupGroup] = []
        let candidates = bySize.filter { $0.value.count > 1 }
        var done = 0
        for (size, paths) in candidates {
            done += 1
            if done % 20 == 0 { progress("Comparing files… \(done)/\(candidates.count)") }
            var byQuick: [String: [String]] = [:]
            for p in paths { if let h = hash(p, limit: 65_536) { byQuick[h, default: []].append(p) } }
            for (_, same) in byQuick where same.count > 1 {
                var byFull: [String: [String]] = [:]
                for p in same { if let h = hash(p, limit: nil) { byFull[h, default: []].append(p) } }
                for (_, copies) in byFull where copies.count > 1 {
                    let files = copies.map { p in
                        DupFile(path: p, modified: (try? URL(fileURLWithPath: p).resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast, selected: false)
                    }.sorted { $0.modified > $1.modified }
                    // Keep the newest. Older copies are pre-selected only when every copy sits in Downloads or Desktop.
                    let loose = files.allSatisfy { $0.path.hasPrefix(home + "/Downloads/") || $0.path.hasPrefix(home + "/Desktop/") }
                    var f = files
                    for i in f.indices.dropFirst() { f[i].selected = loose }
                    groups.append(DupGroup(size: size, files: f))
                }
            }
        }
        return groups.sorted { $0.wasted > $1.wasted }
    }

    static func hash(_ path: String, limit: Int?) -> String? {
        guard let h = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? h.close() }
        var hasher = SHA256()
        var read = 0
        while true {
            let want = limit.map { min(1 << 20, $0 - read) } ?? (1 << 20)
            if want <= 0 { break }
            let chunk = h.readData(ofLength: want)
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
            read += chunk.count
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
