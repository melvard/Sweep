import Foundation
import AppKit
import Darwin

struct ProcInfo: Identifiable, Hashable {
    var id: Int32 { pid }
    let pid: Int32
    let cpu: Double
    let memMB: Double
    let name: String
    let path: String
    let mine: Bool
}

struct Snapshot {
    var cpu: Double = 0            // 0…100, whole machine
    var memUsed: Int64 = 0
    var memTotal: Int64 = 0
    var compressed: Int64 = 0
    var swapUsed: Int64 = 0
    var swapTotal: Int64 = 0
    var diskFree: Int64 = 0
    var diskTotal: Int64 = 0
    var load: Double = 0
    var cores = 1
    var uptime: TimeInterval = 0
    var memPressure: Double { memTotal == 0 ? 0 : Double(memUsed) / Double(memTotal) }
    var swapRatio: Double { swapTotal == 0 ? 0 : Double(swapUsed) / Double(swapTotal) }

    /// Plain-language health verdict used by Smart Scan and the menu bar.
    var problems: [String] {
        var p: [String] = []
        if diskFree < 5_000_000_000 { p.append("Only \(fmt(diskFree)) free on disk") }
        if swapUsed > 4_000_000_000 { p.append("\(fmt(swapUsed)) of swap in use — memory is full") }
        if load > Double(cores) * 3 { p.append(String(format: "Load %.0f on %d cores — the Mac is overloaded", load, cores)) }
        if uptime > 5 * 86400 { p.append("Not restarted for \(Int(uptime / 86400)) days") }
        return p
    }
}

/// Reads CPU, memory, swap and disk numbers straight from the kernel.
final class SystemMonitor {
    private var lastTicks: (busy: UInt64, total: UInt64)?

    func snapshot() -> Snapshot {
        var s = Snapshot()
        s.cores = ProcessInfo.processInfo.activeProcessorCount
        s.memTotal = Int64(ProcessInfo.processInfo.physicalMemory)
        s.uptime = ProcessInfo.processInfo.systemUptime
        s.cpu = cpuUsage()

        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count) }
        }
        if kr == KERN_SUCCESS {
            let page = Int64(vm_kernel_page_size)
            let app = Int64(stats.internal_page_count) - Int64(stats.purgeable_count)
            s.memUsed = (app + Int64(stats.wire_count) + Int64(stats.compressor_page_count)) * page
            s.compressed = Int64(stats.compressor_page_count) * page
        }

        var sw = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        if sysctlbyname("vm.swapusage", &sw, &size, nil, 0) == 0 {
            s.swapUsed = Int64(sw.xsu_used); s.swapTotal = Int64(sw.xsu_total)
        }
        var loads = [Double](repeating: 0, count: 3)
        if getloadavg(&loads, 3) > 0 { s.load = loads[0] }
        let d = diskSpace(); s.diskFree = d.free; s.diskTotal = d.total
        return s
    }

    private func cpuUsage() -> Double {
        var cpuInfo: processor_info_array_t?
        var numInfo: mach_msg_type_number_t = 0
        var numCPUs: natural_t = 0
        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &numCPUs, &cpuInfo, &numInfo) == KERN_SUCCESS,
              let info = cpuInfo else { return 0 }
        var busy: UInt64 = 0, total: UInt64 = 0
        for i in 0..<Int(numCPUs) {
            let b = Int(CPU_STATE_MAX) * i
            let user = UInt64(info[b + Int(CPU_STATE_USER)]), sys = UInt64(info[b + Int(CPU_STATE_SYSTEM)])
            let nice = UInt64(info[b + Int(CPU_STATE_NICE)]), idle = UInt64(info[b + Int(CPU_STATE_IDLE)])
            busy += user + sys + nice; total += user + sys + nice + idle
        }
        vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), vm_size_t(Int(numInfo) * MemoryLayout<integer_t>.stride))
        defer { lastTicks = (busy, total) }
        guard let last = lastTicks, total > last.total else { return 0 }
        return Double(busy - last.busy) / Double(total - last.total) * 100
    }

    /// Processes sorted by CPU, from `ps`.
    static func processes() -> [ProcInfo] {
        let me = NSUserName()
        let out = sh("/bin/ps", ["-axco", "pid=,pcpu=,rss=,user=,comm="])
        let paths = sh("/bin/ps", ["-axo", "pid=,comm="])
        var pathByPid: [Int32: String] = [:]
        for line in paths.split(separator: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            guard let sp = t.firstIndex(of: " "), let pid = Int32(t[..<sp]) else { continue }
            pathByPid[pid] = t[sp...].trimmingCharacters(in: .whitespaces)
        }
        return out.split(separator: "\n").compactMap { line in
            let f = line.split(separator: " ", maxSplits: 4, omittingEmptySubsequences: true)
            guard f.count == 5, let pid = Int32(f[0]), let cpu = Double(f[1]), let rss = Double(f[2]) else { return nil }
            return ProcInfo(pid: pid, cpu: cpu, memMB: rss / 1024, name: f[4].trimmingCharacters(in: .whitespaces),
                            path: pathByPid[pid] ?? "", mine: f[3] == me)
        }.sorted { $0.cpu > $1.cpu }
    }

    /// Memory per app, summing helper processes into their app (e.g. all "Brave Browser Helper" into Brave).
    static func memoryByApp(_ procs: [ProcInfo]) -> [AppMem] {
        var m: [String: AppMem] = [:]
        for p in procs {
            var key = p.name
            var appPath: String?
            if let r = p.path.range(of: ".app/") {
                appPath = String(p.path[..<r.lowerBound]) + ".app"
                key = ((String(p.path[..<r.lowerBound]) as NSString).lastPathComponent)
            }
            let v = m[key] ?? AppMem(name: key, mb: 0, cpu: 0, count: 0, tabs: 0, appPath: appPath, mine: p.mine)
            m[key] = AppMem(name: key, mb: v.mb + p.memMB, cpu: v.cpu + p.cpu, count: v.count + 1,
                            tabs: v.tabs + (p.name.contains("Renderer") ? 1 : 0), appPath: v.appPath ?? appPath, mine: v.mine || p.mine)
        }
        return m.values.sorted { $0.mb > $1.mb }
    }

    /// Asks an app to quit normally (it can still ask to save documents).
    @discardableResult
    static func quit(appPath: String) -> Bool {
        for a in NSWorkspace.shared.runningApplications where a.bundleURL?.path == appPath { return a.terminate() }
        return false
    }
}

struct AppMem: Identifiable, Hashable {
    var id: String { name }
    let name: String
    let mb: Double
    let cpu: Double
    let count: Int
    let tabs: Int
    let appPath: String?
    let mine: Bool
    var bytes: Int64 { Int64(mb * 1_048_576) }
    var isBrowser: Bool { ["Brave Browser", "Google Chrome", "Microsoft Edge", "Arc", "Safari", "Firefox"].contains(name) }
}
