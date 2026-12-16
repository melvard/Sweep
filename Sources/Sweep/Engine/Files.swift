import Foundation
import AppKit

let home = FileManager.default.homeDirectoryForCurrentUser.path

/// Formats a byte count the way Finder does.
func fmt(_ bytes: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
}

func expand(_ p: String) -> String { (p as NSString).expandingTildeInPath }

/// Allocated size on disk of a file or folder (does not follow symlinks).
func diskSize(_ path: String) -> Int64 {
    let url = URL(fileURLWithPath: path)
    let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .isDirectoryKey, .isSymbolicLinkKey]
    guard let rv = try? url.resourceValues(forKeys: Set(keys)) else { return 0 }
    if rv.isSymbolicLink == true { return 0 }
    if rv.isDirectory != true {
        return Int64(rv.totalFileAllocatedSize ?? rv.fileAllocatedSize ?? 0)
    }
    var total: Int64 = 0
    guard let en = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys, options: [], errorHandler: { _, _ in true }) else { return 0 }
    for case let f as URL in en {
        if let v = try? f.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey]) {
            total += Int64(v.totalFileAllocatedSize ?? v.fileAllocatedSize ?? 0)
        }
    }
    return total
}

func exists(_ p: String) -> Bool { FileManager.default.fileExists(atPath: p) }

func children(_ p: String) -> [String] {
    ((try? FileManager.default.contentsOfDirectory(atPath: p)) ?? [])
        .filter { $0 != ".DS_Store" && $0 != ".localized" }
        .map { (p as NSString).appendingPathComponent($0) }
}

func reveal(_ path: String) {
    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
}

/// Free / total space of the start-up disk, as Finder counts it (includes purgeable space).
func diskSpace() -> (free: Int64, total: Int64) {
    let url = URL(fileURLWithPath: "/")
    let v = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey])
    return (v?.volumeAvailableCapacityForImportantUsage ?? 0, Int64(v?.volumeTotalCapacity ?? 0))
}

/// Runs a command and returns its standard output.
@discardableResult
func sh(_ cmd: String, _ args: [String]) -> String {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: cmd)
    p.arguments = args
    let out = Pipe()
    p.standardOutput = out
    p.standardError = Pipe()
    do { try p.run() } catch { return "" }
    let data = out.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return String(decoding: data, as: UTF8.self)
}
