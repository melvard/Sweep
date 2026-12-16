import Foundation

struct DevItem: Identifiable, Hashable {
    var id: String { path }
    let name: String
    let path: String
    let size: Int64
    let note: String
    var selected: Bool
    let method: RemoveMethod
    var locked = false
}

struct DevGroup: Identifiable {
    let id: String
    let title: String
    let icon: String
    let blurb: String
    var items: [DevItem]
    var size: Int64 { items.reduce(0) { $0 + $1.size } }
}

/// Developer leftovers: Xcode, Unity editors, VS Code extensions, Claude workspaces.
enum DevScanner {
    static func scan() -> [DevGroup] {
        var groups: [DevGroup] = []
        let dev = home + "/Library/Developer"

        // Xcode
        var x: [DevItem] = []
        let ds = dev + "/Xcode/iOS DeviceSupport"
        let versions = children(ds).sorted { last($0).compare(last($1), options: .numeric) == .orderedDescending }
        for (i, p) in versions.enumerated() {
            x.append(DevItem(name: "iPhone support · \(last(p))", path: p, size: diskSize(p),
                             note: i == 0 ? "Your phone's version — Xcode copies it again (slowly) next time you plug it in"
                                          : "Older iOS version, not needed",
                             selected: i > 0, method: .delete))
        }
        for p in children(dev + "/Xcode/DerivedData") {
            let s = diskSize(p)
            if s >= 5_000_000 {
                x.append(DevItem(name: "Build data · \(last(p).components(separatedBy: "-").first ?? last(p))", path: p, size: s,
                                 note: "Rebuilt the next time you build", selected: true, method: .delete))
            }
        }
        for p in children(dev + "/Xcode/Archives") {
            x.append(DevItem(name: "Archives · \(last(p))", path: p, size: diskSize(p), note: "Old app builds you archived",
                             selected: false, method: .trash))
        }
        for p in children(dev + "/Xcode/UserData/Previews") + [dev + "/CoreSimulator/Caches"] where exists(p) {
            let s = diskSize(p)
            if s >= 5_000_000 { x.append(DevItem(name: friendly(p), path: p, size: s, note: "Preview and simulator caches", selected: true, method: .delete)) }
        }
        groups.append(DevGroup(id: "xcode", title: "Xcode", icon: "hammer",
                               blurb: "Old iPhone debug files, build data and archives.", items: x))

        // Unity editors
        var u: [DevItem] = []
        for base in ["/Applications/Unity/Hub/Editor", "/Applications/Unity"] {
            for p in children(base) where last(p).first?.isNumber == true {
                let locked = !Safety.canRemove(p)
                u.append(DevItem(name: "Unity \(last(p))", path: p, size: diskSize(p),
                                 note: locked ? "Protected — the version you work in" : "Reinstall from Unity Hub if a project needs it",
                                 selected: false, method: .trash, locked: locked))
            }
        }
        for p in [home + "/Library/Unity/Asset Store-5.x", home + "/Library/Unity/cache"] where exists(p) {
            let s = diskSize(p)
            if s >= 5_000_000 { u.append(DevItem(name: friendly(p), path: p, size: s, note: "Downloaded Asset Store packages / Unity cache", selected: false, method: .delete)) }
        }
        if !u.isEmpty {
            groups.append(DevGroup(id: "unity", title: "Unity", icon: "cube",
                                   blurb: "Unity editor versions and caches. Your working version is locked.", items: u.sorted { $0.size > $1.size }))
        }

        // VS Code
        var v: [DevItem] = []
        let ext = home + "/.vscode/extensions"
        var byKey: [String: [(ver: String, path: String)]] = [:]
        for p in children(ext) {
            let n = last(p)
            guard let r = n.range(of: #"-\d+\.\d+\.\d+"#, options: .regularExpression) else { continue }
            byKey[String(n[..<r.lowerBound]), default: []].append((String(n[r.lowerBound...].dropFirst()), p))
        }
        var seen = Set<String>()
        for (key, list) in byKey where list.count > 1 {
            let sorted = list.sorted { $0.ver.compare($1.ver, options: .numeric) == .orderedDescending }
            for old in sorted.dropFirst() {
                seen.insert(old.path)
                v.append(DevItem(name: "\(key) \(old.ver)", path: old.path, size: diskSize(old.path),
                                 note: "Older version; \(sorted[0].ver) is kept", selected: true, method: .delete))
            }
        }
        if let d = try? Data(contentsOf: URL(fileURLWithPath: ext + "/.obsolete")),
           let obs = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
            for name in obs.keys {
                let p = ext + "/" + name
                if exists(p) && !seen.contains(p) {
                    v.append(DevItem(name: name, path: p, size: diskSize(p), note: "VS Code marked it obsolete", selected: true, method: .delete))
                }
            }
        }
        if !v.isEmpty {
            groups.append(DevGroup(id: "vscode", title: "VS Code extensions", icon: "chevron.left.forwardslash.chevron.right",
                                   blurb: "Old versions VS Code keeps after updating an extension.", items: v.sorted { $0.size > $1.size }))
        }

        // Claude
        var c: [DevItem] = []
        let claude = home + "/Library/Application Support/Claude"
        for p in children(claude + "/scratch-workspaces") {
            let mod = (try? URL(fileURLWithPath: p).resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? Date()
            let old = Date().timeIntervalSince(mod) > 3 * 86400
            let s = diskSize(p)
            if s >= 1_000_000 {
                c.append(DevItem(name: "Scratch workspace · \(mod.ago)", path: p, size: s,
                                 note: old ? "Leftover temporary task folder" : "Recent — may be in use", selected: old, method: .delete))
            }
        }
        let vm = claude + "/vm_bundles"
        if exists(vm) {
            c.append(DevItem(name: "Claude VM bundles", path: vm, size: diskSize(vm), note: "Downloaded again when needed",
                             selected: false, method: .delete))
        }
        if !c.isEmpty {
            groups.append(DevGroup(id: "claude", title: "Claude", icon: "sparkle",
                                   blurb: "Temporary task folders and downloaded VM images.", items: c.sorted { $0.size > $1.size }))
        }
        return groups
    }

    static func simulatorInfo() -> (size: Int64, unavailable: Int) {
        let out = sh("/usr/bin/xcrun", ["simctl", "list", "devices", "unavailable"])
        return (diskSize(home + "/Library/Developer/CoreSimulator/Devices"), out.components(separatedBy: "(unavailable").count - 1)
    }

    static func deleteUnavailableSimulators() { sh("/usr/bin/xcrun", ["simctl", "delete", "unavailable"]) }

    private static func last(_ p: String) -> String { (p as NSString).lastPathComponent }
}
