import Foundation

struct JunkItem: Identifiable, Hashable {
    let id = UUID()
    let name: String
    let path: String
    let size: Int64
    let method: RemoveMethod
    var selected: Bool
    var note: String = ""
}

struct JunkCategory: Identifiable {
    let id: String
    let title: String
    let icon: String
    let blurb: String
    var items: [JunkItem]
    var size: Int64 { items.reduce(0) { $0 + $1.size } }
    var selectedSize: Int64 { items.filter(\.selected).reduce(0) { $0 + $1.size } }
}

/// Finds files that can be removed. Read-only: it never deletes anything.
enum JunkScanner {
    static let minSize: Int64 = 1_000_000 // ignore items under 1 MB

    static func scan(progress: @escaping (String) -> Void = { _ in }) -> [JunkCategory] {
        var cats: [JunkCategory] = []

        progress("User caches")
        cats.append(JunkCategory(id: "caches", title: "App caches", icon: "shippingbox",
            blurb: "Temporary files apps rebuild by themselves, including downloaded app updates.",
            items: folderItems(home + "/Library/Caches", method: .delete, select: true,
                               skip: ["com.apple.HomeKit", "CloudKit", "com.apple.containermanagerd", "FamilyCircle"])))

        progress("Logs")
        var logs = folderItems(home + "/Library/Logs", method: .delete, select: true, skip: [])
        logs += folderItems(home + "/Library/Application Support/CrashReporter", method: .delete, select: true, skip: [])
        cats.append(JunkCategory(id: "logs", title: "Logs and crash reports", icon: "doc.text",
            blurb: "Diagnostic logs written by apps. Nothing needs them after the fact.", items: logs))

        progress("Xcode and simulators")
        var dev: [JunkItem] = []
        let devPaths: [(String, String, Bool, String)] = [
            ("~/Library/Developer/Xcode/DerivedData", "Xcode build data", true, "Rebuilt on the next build."),
            ("~/Library/Developer/CoreSimulator/Caches", "Simulator caches", true, "Refills as simulators run."),
            ("~/Library/Developer/Xcode/iOS DeviceSupport", "iPhone debug support", false, "Xcode copies it again (slowly) when the phone is plugged in."),
            ("~/Library/Developer/Xcode/Archives", "Xcode archives", false, "Old app builds you archived."),
            ("~/.npm/_cacache", "npm cache", true, "Downloaded packages; npm fetches them again."),
            ("~/.cache", "Tool caches (pip, etc.)", true, "Command-line tool caches."),
            ("~/.gradle/caches", "Gradle cache", true, "Downloaded build dependencies."),
            ("~/Library/Caches/Homebrew", "Homebrew downloads", true, "Old package downloads."),
        ]
        for (p, name, sel, note) in devPaths {
            let full = expand(p)
            guard exists(full) else { continue }
            let s = diskSize(full)
            if s >= minSize { dev.append(JunkItem(name: name, path: full, size: s, method: .delete, selected: sel, note: note)) }
        }
        // Brave/Chrome downloaded update copies ("Temp" app versions)
        cats.append(JunkCategory(id: "dev", title: "Developer junk", icon: "hammer",
            blurb: "Build output and package caches from Xcode, npm and other tools.", items: dev))

        progress("Project leftovers")
        cats.append(JunkCategory(id: "projects", title: "Project leftovers", icon: "folder.badge.gearshape",
            blurb: "node_modules, Python venvs and Unity Library folders. They are rebuilt when you open the project again.",
            items: projectJunk()))

        progress("Installers in Downloads")
        var inst: [JunkItem] = []
        for p in children(home + "/Downloads") {
            let ext = (p as NSString).pathExtension.lowercased()
            guard ["dmg", "pkg", "mpkg", "xip"].contains(ext) else { continue }
            let s = diskSize(p)
            if s >= minSize { inst.append(JunkItem(name: (p as NSString).lastPathComponent, path: p, size: s, method: .trash, selected: true, note: "Installer, goes to the Trash")) }
        }
        let mailDl = home + "/Library/Containers/com.apple.mail/Data/Library/Mail Downloads"
        if exists(mailDl) {
            let s = diskSize(mailDl)
            if s >= minSize { inst.append(JunkItem(name: "Mail attachments already opened", path: mailDl, size: s, method: .delete, selected: true, note: "Copies; the originals stay in Mail")) }
        }
        cats.append(JunkCategory(id: "installers", title: "Installers and downloads", icon: "arrow.down.circle",
            blurb: "Disk images and installers that already did their job.", items: inst.sorted { $0.size > $1.size }))

        progress("Trash")
        let trash = home + "/.Trash"
        let ts = diskSize(trash)
        cats.append(JunkCategory(id: "trash", title: "Trash", icon: "trash",
            blurb: ts == 0 ? "Empty, or Sweep needs Full Disk Access to see it." : "Files you already moved to the Trash.",
            items: ts >= minSize ? [JunkItem(name: "Trash", path: trash, size: ts, method: .delete, selected: true, note: "Emptied permanently")] : []))

        return cats.filter { !$0.items.isEmpty || $0.id == "trash" }
    }

    static func folderItems(_ dir: String, method: RemoveMethod, select: Bool, skip: [String]) -> [JunkItem] {
        children(dir).compactMap { p in
            let name = (p as NSString).lastPathComponent
            if skip.contains(where: { name.hasPrefix($0) }) { return nil }
            let s = diskSize(p)
            guard s >= minSize else { return nil }
            return JunkItem(name: prettyName(name), path: p, size: s, method: method, selected: select)
        }.sorted { $0.size > $1.size }
    }

    /// node_modules, venvs and Unity `Library` folders under the usual project places.
    static func projectJunk() -> [JunkItem] {
        var out: [JunkItem] = []
        let roots = ["/Projects", "/Documents", "/Desktop", "/Developer"].map { home + $0 }.filter(exists)
        let fm = FileManager.default
        for root in roots {
            guard let en = fm.enumerator(at: URL(fileURLWithPath: root), includingPropertiesForKeys: [.isDirectoryKey],
                                         options: [.skipsPackageDescendants], errorHandler: { _, _ in true }) else { continue }
            for case let url as URL in en {
                if en.level > 6 { en.skipDescendants(); continue }
                guard (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else { continue }
                let name = url.lastPathComponent
                let parent = url.deletingLastPathComponent().path
                var kind: String?
                if name == "node_modules" { kind = "node_modules" }
                else if name == "venv" || name == ".venv" { kind = "Python venv" }
                else if name == "Library" && exists(parent + "/Assets") && exists(parent + "/ProjectSettings") { kind = "Unity Library" }
                else if name == ".git" || name.hasPrefix(".") && name != ".venv" { en.skipDescendants(); continue }
                guard let k = kind else { continue }
                en.skipDescendants()
                let s = diskSize(url.path)
                if s >= 20_000_000 {
                    let project = (parent as NSString).lastPathComponent
                    out.append(JunkItem(name: "\(project) — \(k)", path: url.path, size: s, method: .delete, selected: false,
                                        note: k == "Unity Library" ? "Unity rebuilds it on next open (takes a while)" : "Reinstalled by the project's setup command"))
                }
            }
        }
        return out.sorted { $0.size > $1.size }
    }

    /// "com.microsoft.VSCode.ShipIt" → "VSCode update download"
    static func prettyName(_ n: String) -> String {
        var s = n
        let isUpdate = s.hasSuffix(".ShipIt") || s.lowercased().contains("updater")
        s = s.replacingOccurrences(of: ".ShipIt", with: "")
        let parts = s.split(separator: ".")
        if parts.count >= 3, ["com", "org", "net", "io", "app", "dev"].contains(String(parts[0])) {
            s = parts.dropFirst(2).joined(separator: " ")
            if s.isEmpty { s = String(parts[1]) }
        }
        return isUpdate ? "\(s) update download" : s
    }
}
