import Foundation

struct BatteryInfo {
    var percent = 0
    var cycles = 0
    var health = 0.0          // max capacity now / design capacity
    var maxMah = 0
    var designMah = 0
    var tempC = 0.0
    var charging = false
    var plugged = false
}

struct EnergyUse: Identifiable, Hashable {
    var id: String { name }
    let name: String
    let power: Double
}

enum Battery {
    /// Battery facts from the power-management driver (no special permission needed).
    static func read() -> BatteryInfo? {
        let out = sh("/usr/sbin/ioreg", ["-r", "-n", "AppleSmartBattery", "-a"])
        guard let data = out.data(using: .utf8),
              let arr = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [[String: Any]],
              let d = arr.first else { return nil }
        var b = BatteryInfo()
        // Newer macOS keeps the details in a nested "BatteryData" record; older versions at the top level.
        let bd = d["BatteryData"] as? [String: Any] ?? [:]
        func int(_ k: String) -> Int? { (d[k] as? Int) ?? (bd[k] as? Int) }
        b.cycles = int("CycleCount") ?? 0
        b.designMah = int("DesignCapacity") ?? 0
        b.maxMah = int("AppleRawMaxCapacity") ?? int("FullChargeCapacity") ?? int("NominalChargeCapacity") ?? 0
        if b.designMah > 0 { b.health = Double(b.maxMah) / Double(b.designMah) }
        b.tempC = Double(int("Temperature") ?? int("VirtualTemperature") ?? 0) / 100
        if b.tempC == 0 {   // newer macOS reports it only in a child record of the battery
            let text = sh("/usr/sbin/ioreg", ["-r", "-n", "AppleSmartBattery", "-l"])
            if let r = text.range(of: #""Temperature"=(\d+)"#, options: .regularExpression),
               let v = Double(text[r].filter(\.isNumber)) { b.tempC = v / 100 }
        }
        b.charging = d["IsCharging"] as? Bool ?? false
        b.plugged = d["ExternalConnected"] as? Bool ?? false
        let cur = d["CurrentCapacity"] as? Int ?? 0, mx = d["MaxCapacity"] as? Int ?? 100
        b.percent = mx > 0 ? Int(Double(cur) / Double(mx) * 100) : cur
        return b
    }

    /// Apps using the most energy right now (from `top`'s power column; takes about a second).
    static func energyHogs() -> [EnergyUse] {
        let out = sh("/usr/bin/top", ["-l", "2", "-n", "8", "-o", "power", "-stats", "command,power"])
        guard let r = out.range(of: "COMMAND", options: .backwards) else { return [] }
        return out[r.upperBound...].split(separator: "\n").compactMap { line in
            let t = line.trimmingCharacters(in: .whitespaces)
            guard let sp = t.lastIndex(of: " "), let p = Double(t[t.index(after: sp)...]) else { return nil }
            let name = t[..<sp].trimmingCharacters(in: .whitespaces)
            return p >= 1 && name != "top" ? EnergyUse(name: name, power: p) : nil
        }
    }

    static func thermal() -> (label: String, hot: Bool) {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: ("Normal", false)
        case .fair: ("Warm", false)
        case .serious: ("Hot — the Mac is slowing itself down", true)
        case .critical: ("Very hot — heavily slowed down", true)
        @unknown default: ("Unknown", false)
        }
    }
}
