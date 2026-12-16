import SwiftUI
import UserNotifications
import ServiceManagement

enum Module: String, CaseIterable, Identifiable {
    case smart = "Smart Scan", junk = "Cleanup", dev = "Developer", space = "Space Map", large = "Large Files",
         dupes = "Duplicates", apps = "Uninstaller", speed = "Speed", startup = "Startup Items", history = "History"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .smart: "sparkles"
        case .junk: "wind"
        case .dev: "hammer"
        case .space: "square.grid.3x3.square"
        case .large: "doc.on.doc"
        case .dupes: "square.on.square"
        case .apps: "xmark.app"
        case .speed: "gauge.with.dots.needle.67percent"
        case .startup: "power"
        case .history: "clock.arrow.circlepath"
        }
    }
    var tint: Color {
        switch self {
        case .smart: Theme.accent
        case .junk: .mint
        case .dev: .indigo
        case .space: .orange
        case .large: .yellow
        case .dupes: .teal
        case .apps: .pink
        case .speed: .cyan
        case .startup: .purple
        case .history: .green
        }
    }
}

struct Sample: Identifiable {
    var id: Date { t }
    let t: Date
    let cpu: Double
    let mem: Double
    let swapGB: Double
}

struct Runaway: Identifiable, Hashable {
    var id: String { name }
    let name: String
    let cpu: Double
    let since: Date
    let restartable: Bool
}

enum Health { case good, warn, bad }

@MainActor
final class AppState: ObservableObject {
    @Published var module: Module = .smart
    @Published var snap = Snapshot()
    @Published var procs: [ProcInfo] = []
    @Published var samples: [Sample] = []
    @Published var runaways: [Runaway] = []
    @Published var battery: BatteryInfo?
    @Published var energy: [EnergyUse] = []
    @Published var log: [LogEntry] = CleanLog.load()
    @Published var spaceCache: [String: [SpaceNode]] = [:]
    @Published var banner: String?
    @Published var dupes: [DupGroup] = []
    @Published var dupesScanned = false

    // Cleanup
    @Published var junk: [JunkCategory] = []
    @Published var junkScanning = false
    @Published var junkStep = ""
    @Published var lastResult: CleanResult?
    @Published var cleaning = false
    @Published var autoCleaning = false
    @Published var snapshotting = false

    let monitor = SystemMonitor()
    @AppStorage("lastAutoScan") var lastAutoScan: Double = 0
    @AppStorage("lastAutoClean") var lastAutoClean: Double = 0
    @AppStorage("lastGrowth") var lastGrowth: Double = 0
    @AppStorage("alerts") var alertsOn = true
    @AppStorage("weeklyScan") var weeklyScan = true
    @AppStorage("autoFixRunaways") var autoFixRunaways = false
    @AppStorage("autoWeekly") var autoWeekly = true
    @AppStorage("autoLowSpace") var autoLowSpace = true
    @AppStorage("lowSpaceGB") var lowSpaceGB = 8.0
    private var lastAlert: [String: Date] = [:]
    private var hot: [String: Date] = [:]
    private var ticks = 0

    /// Background services that restart by themselves and are known to get stuck in loops.
    static let restartable: Set<String> = ["siriactionsd", "BackgroundShortcutRunner", "duetexpertd", "siriknowledged",
                                           "ecosystemd", "ecosystemanalyticsd", "siriinferenced", "suggestd",
                                           "photoanalysisd", "mediaanalysisd", "corespotlightd"]

    init() {
        _ = monitor.snapshot() // prime CPU ticks
        AppState.shared = self
        // First weekly auto-clean happens a week after install, not the moment Sweep opens.
        if lastAutoClean == 0 { lastAutoClean = Date().timeIntervalSince1970 }
        Task { await tick() }
        Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.tick() }
        }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    var junkSelected: Int64 { junk.reduce(0) { $0 + $1.selectedSize } }
    var junkTotal: Int64 { junk.reduce(0) { $0 + $1.size } }
    var appMemory: [AppMem] { SystemMonitor.memoryByApp(procs) }

    var health: Health {
        if snap.diskFree > 0 && snap.diskFree < 5_000_000_000 || snap.swapUsed > 5_000_000_000 || !runaways.isEmpty { return .bad }
        if !snap.problems.isEmpty || snap.swapUsed > 2_000_000_000 { return .warn }
        return .good
    }

    func tick() async {
        let m = monitor
        let (s, p) = await Task.detached { (m.snapshot(), SystemMonitor.processes()) }.value
        snap = s; procs = p
        ticks += 1
        if ticks % 5 == 1 {   // one sample every 15 s, one hour kept
            samples.append(Sample(t: Date(), cpu: s.cpu, mem: s.memPressure * 100, swapGB: Double(s.swapUsed) / 1e9))
            if samples.count > 240 { samples.removeFirst(samples.count - 240) }
        }
        if ticks % 10 == 1 {   // battery and energy every 30 s
            let (b, e) = await Task.detached { (Battery.read(), Battery.energyHogs()) }.value
            battery = b; energy = e
        }
        checkRunaways()
        checkAlerts()
        checkAutoClean()
        checkGrowth()
    }

    // MARK: cleanup

    func scanJunk() async {
        junkScanning = true; lastResult = nil
        let cats = await Task.detached {
            JunkScanner.scan { step in Task { @MainActor in AppState.shared?.junkStep = step } }
        }.value
        junk = cats; junkScanning = false; junkStep = ""
        lastAutoScan = Date().timeIntervalSince1970
    }

    func cleanSelected() async {
        cleaning = true
        var items: [CleanItem] = []
        var emptyTrash = false
        for c in junk { for i in c.items where i.selected {
            if c.id == "trash" { emptyTrash = true } else { items.append(CleanItem(path: i.path, method: i.method, size: i.size)) }
        } }
        let doTrash = emptyTrash
        let r = await Task.detached { () -> CleanResult in
            var r = Cleaner.remove(items, source: "Cleanup")
            if doTrash { let t = Cleaner.emptyTrash(); r.removed += t.removed; r.freed += t.freed; r.failed += t.failed }
            return r
        }.value
        log = CleanLog.load()
        cleaning = false
        await scanJunk()
        lastResult = r
    }

    func toggle(cat: String, item: UUID? = nil, to v: Bool) {
        guard let ci = junk.firstIndex(where: { $0.id == cat }) else { return }
        for ii in junk[ci].items.indices where item == nil || junk[ci].items[ii].id == item {
            junk[ci].items[ii].selected = v
        }
    }

    /// "Cleaned 3 days ago · regrew 1.2 GB (≈400 MB/day)" for a cache, from the clean log.
    func regrowth(_ path: String, size: Int64) -> String? {
        guard let d = CleanLog.lastCleaned(path, in: log) else { return nil }
        let days = Date().timeIntervalSince(d) / 86400
        if days < 0.5 { return "Cleaned today" }
        let rate = Double(size) / days
        return "Cleaned \(d.ago) · regrew \(fmt(size)) (≈\(fmt(Int64(rate)))/day)"
    }

    // MARK: auto-clean

    @discardableResult
    func runAutoClean(_ source: String) async -> CleanResult {
        autoCleaning = true
        lastAutoClean = Date().timeIntervalSince1970
        let r = await Task.detached { Cleaner.remove(AutoClean.safePaths().map { CleanItem(path: $0, method: .delete) }, source: source) }.value
        autoCleaning = false
        log = CleanLog.load()
        banner = "\(source): freed \(fmt(r.freed))"
        if source != "Quick clean" { notify("auto\(Date().timeIntervalSince1970)", source, "Freed \(fmt(r.freed)) of caches and update downloads.", every: 0) }
        return r
    }

    private func checkAutoClean() {
        guard !autoCleaning, !cleaning else { return }
        let since = Date().timeIntervalSince1970 - lastAutoClean
        if autoLowSpace, snap.diskFree > 0, Double(snap.diskFree) < lowSpaceGB * 1e9, since > 12 * 3600 {
            Task { await runAutoClean("Low-space auto-clean") }
        } else if autoWeekly, since > 7 * 86400 {
            Task { await runAutoClean("Weekly auto-clean") }
        }
    }

    // MARK: growth snapshots

    private func checkGrowth() {
        guard !snapshotting, Date().timeIntervalSince1970 - lastGrowth > 20 * 3600 else { return }
        Task { await takeSnapshot() }
    }

    func takeSnapshot() async {
        snapshotting = true
        lastGrowth = Date().timeIntervalSince1970
        await Task.detached(priority: .background) { Growth.record() }.value
        snapshotting = false
    }

    // MARK: runaway guard

    private func checkRunaways() {
        var cpuByName: [String: (cpu: Double, mine: Bool)] = [:]
        for p in procs {
            let v = cpuByName[p.name] ?? (0, false)
            cpuByName[p.name] = (v.cpu + p.cpu, v.mine || p.mine)
        }
        let now = Date()
        for (name, v) in cpuByName {
            let watch = Self.restartable.contains(name) ? v.cpu > 20 : (v.mine && v.cpu > 80 && name != "Sweep")
            if watch { if hot[name] == nil { hot[name] = now } } else { hot[name] = nil }
        }
        hot = hot.filter { cpuByName[$0.key] != nil }
        runaways = hot.compactMap { name, since in
            let r = Self.restartable.contains(name)
            guard now.timeIntervalSince(since) >= (r ? 300 : 600), let v = cpuByName[name] else { return nil }
            return Runaway(name: name, cpu: v.cpu, since: since, restartable: r)
        }.sorted { $0.cpu > $1.cpu }

        for r in runaways {
            let mins = Int(now.timeIntervalSince(r.since) / 60)
            if r.restartable && autoFixRunaways {
                restart(r.name)
                notify("fix-" + r.name, "Restarted \(r.name)", "It was using \(Int(r.cpu))% CPU for \(mins) minutes.", every: 600)
            } else if alertsOn {
                notify("run-" + r.name, "\(r.name) is using \(Int(r.cpu))% CPU",
                       r.restartable ? "For \(mins) minutes. Open Sweep → Speed to restart it." : "It has been busy for \(mins) minutes.", every: 3600)
            }
        }
    }

    func restart(_ name: String) {
        sh("/usr/bin/killall", [name])
        hot[name] = nil
        runaways.removeAll { $0.name == name }
    }

    func restartSiri() {
        sh("/usr/bin/killall", ["siriactionsd", "BackgroundShortcutRunner", "duetexpertd", "siriknowledged"])
        for n in ["siriactionsd", "BackgroundShortcutRunner", "duetexpertd", "siriknowledged"] { hot[n] = nil }
        runaways.removeAll { ["siriactionsd", "BackgroundShortcutRunner", "duetexpertd", "siriknowledged"].contains($0.name) }
        banner = "Restarted the Siri & Shortcuts services"
    }

    // MARK: alerts and weekly scan

    private func checkAlerts() {
        guard alertsOn else { return }
        if snap.diskFree > 0 && snap.diskFree < 5_000_000_000 {
            notify("low-disk", "Disk almost full", "Only \(fmt(snap.diskFree)) left. Open Sweep to clean up.", every: 6 * 3600)
        }
        if snap.swapUsed > 5_000_000_000 {
            let top = appMemory.first.map { " \($0.name) uses the most memory (\(fmt($0.bytes)))." } ?? ""
            notify("swap", "Memory is full", "\(fmt(snap.swapUsed)) of swap in use.\(top)", every: 3 * 3600)
        }
        if weeklyScan, Date().timeIntervalSince1970 - lastAutoScan > 7 * 86400, !junkScanning {
            lastAutoScan = Date().timeIntervalSince1970
            Task {
                await scanJunk()
                if junkSelected > 500_000_000 {
                    notify("weekly", "Weekly scan", "\(fmt(junkSelected)) of junk can be removed.", every: 0)
                }
            }
        }
    }

    func notify(_ key: String, _ title: String, _ body: String, every: TimeInterval) {
        if let last = lastAlert[key], Date().timeIntervalSince(last) < every { return }
        lastAlert[key] = Date()
        let c = UNMutableNotificationContent(); c.title = title; c.body = body
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: key + "\(Date().timeIntervalSince1970)", content: c, trigger: nil))
    }

    // MARK: open at login
    var openAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set { try? newValue ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister(); objectWillChange.send() }
    }

    static weak var shared: AppState?
}

/// Shows the system "Restart your computer?" dialog.
func askRestart() {
    sh("/usr/bin/osascript", ["-e", "tell application \"loginwindow\" to «event aevtrrst»"])
}

/// Native macOS colours, so the app follows light and dark mode like any Apple app.
enum Theme {
    static let accent = Color(red: 0.42, green: 0.45, blue: 1.0)
    static let accent2 = Color(red: 0.16, green: 0.72, blue: 0.62)
    static let brand = LinearGradient(colors: [accent, accent2], startPoint: .topLeading, endPoint: .bottomTrailing)
    static let bg = Color(nsColor: .windowBackgroundColor)
    static let card = Color(nsColor: .controlBackgroundColor)
    static let line = Color(nsColor: .separatorColor)
    static let dim = Color.secondary
}
