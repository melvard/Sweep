import SwiftUI
import Charts

// MARK: - Uninstaller

struct UninstallerView: View {
    @EnvironmentObject var s: AppState
    @State private var apps: [AppEntry] = []
    @State private var loading = false
    @State private var sizing = false
    @State private var pick: AppEntry?
    @State private var leftovers: [Leftover] = []
    @State private var query = ""
    @State private var message: String?
    @State private var confirm = false

    var filtered: [AppEntry] { apps.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) } }
    func unused(_ a: AppEntry) -> Bool { !a.isApple && (a.lastUsed.map { Date().timeIntervalSince($0) > 180 * 86400 } ?? false) }

    var body: some View {
        VStack(spacing: 0) {
            Header(module: .apps, subtitle: "Remove an app together with the files it left in your Library.")
            HStack(alignment: .top, spacing: 16) {
                VStack(spacing: 8) {
                    HStack {
                        TextField("Search apps", text: $query).textFieldStyle(.roundedBorder)
                        if sizing { ProgressView().controlSize(.small).help("Measuring app sizes…") }
                    }
                    if loading { ProgressView().padding() }
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 3) {
                            let old = filtered.filter(unused)
                            if !old.isEmpty {
                                Text("NOT OPENED IN 6+ MONTHS · \(fmt(old.reduce(0) { $0 + $1.size }))").font(.caption2.weight(.bold)).foregroundStyle(.pink).padding(.top, 4)
                                ForEach(old) { appRow($0) }
                                Text("ALL APPS").font(.caption2.weight(.bold)).foregroundStyle(Theme.dim).padding(.top, 10)
                            }
                            ForEach(filtered.filter { !unused($0) }) { appRow($0) }
                        }
                    }
                }.frame(width: 360)

                detail.frame(maxWidth: .infinity, alignment: .top)
            }.padding(.horizontal, 28).padding(.bottom, 20)
        }
        .onAppear { if apps.isEmpty { load() } }
        .confirmationDialog("Uninstall \(pick?.name ?? "")?", isPresented: $confirm) {
            Button("Move to Trash", role: .destructive) { uninstall() }
        } message: { Text("The app and the selected files go to the Trash, so you can put them back from History.") }
    }

    func appRow(_ a: AppEntry) -> some View {
        Button { select(a) } label: {
            HStack(spacing: 10) {
                Image(nsImage: a.icon).resizable().frame(width: 26, height: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text(a.name).lineLimit(1)
                    Text(a.lastUsed.map { "Opened " + $0.ago } ?? "Never opened").font(.caption2).foregroundStyle(Theme.dim)
                }
                Spacer()
                Text(a.size == 0 ? "…" : fmt(a.size)).monospacedDigit().foregroundStyle(Theme.dim)
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 8).fill(pick?.id == a.id ? Color.pink.opacity(0.3) : Theme.card))
        }.buttonStyle(.plain)
    }

    @ViewBuilder var detail: some View {
        if let a = pick {
            Card {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 14) {
                        Image(nsImage: a.icon).resizable().frame(width: 56, height: 56)
                        VStack(alignment: .leading) {
                            Text(a.name).font(.title2.bold())
                            Text(a.bundleID).font(.caption).foregroundStyle(Theme.dim)
                            Text(a.lastUsed.map { "Last opened \($0.ago)" } ?? "No record of it being opened").font(.caption).foregroundStyle(Theme.dim)
                        }
                    }
                    if let m = message { Text(m).foregroundStyle(.orange) }
                    Text("App \(fmt(a.size)) + leftovers \(fmt(leftovers.filter(\.selected).reduce(0) { $0 + $1.size }))").font(.headline)
                    ForEach($leftovers) { $l in
                        HStack {
                            Toggle("", isOn: $l.selected).toggleStyle(.checkbox).labelsHidden()
                            Text(l.path.replacingOccurrences(of: home, with: "~")).font(.caption).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Text(fmt(l.size)).font(.caption).monospacedDigit()
                        }
                    }
                    if leftovers.isEmpty { Text("No leftover files found.").foregroundStyle(Theme.dim) }
                    HStack {
                        Spacer()
                        PrimaryButton(title: "Uninstall", icon: "trash", tint: .pink, disabled: blocked(a) != nil) { confirm = true }
                    }
                    if let b = blocked(a) { Text(b).font(.caption).foregroundStyle(Theme.dim) }
                }
            }
        } else {
            VStack { Spacer(); Text("Pick an app on the left.").foregroundStyle(Theme.dim); Spacer() }
        }
    }

    func blocked(_ a: AppEntry) -> String? {
        if a.isApple { return "Apple's own apps are part of macOS and can't be removed." }
        if !Safety.canRemove(a.path) { return "This app is protected." }
        if Apps.isRunning(a) { return "Quit the app first." }
        return nil
    }

    func select(_ a: AppEntry) {
        pick = a; message = nil; leftovers = []
        Task { leftovers = await Task.detached { Apps.leftovers(for: a) }.value }
    }

    func uninstall() {
        guard let a = pick else { return }
        let items = [CleanItem(path: a.path, method: .trash, size: a.size)] + leftovers.filter(\.selected).map { CleanItem(path: $0.path, method: .trash, size: $0.size) }
        let r = Cleaner.remove(items, source: "Uninstall \(a.name)")
        s.log = CleanLog.load()
        if r.failed.contains(a.path) {
            message = "macOS didn't allow removing the app itself (it may belong to the system). Drag it to the Trash in Finder."
        } else {
            apps.removeAll { $0.id == a.id }; pick = nil
        }
    }

    /// Shows the list at once, then fills in sizes in the background.
    func load() {
        loading = true
        Task {
            let raw = await Task.detached { Apps.listUnsized() }.value
            apps = raw.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            loading = false; sizing = true
            let sized = await Task.detached { Apps.withSizes(raw) }.value
            apps = sized; sizing = false
            if let p = pick { pick = sized.first { $0.id == p.id } ?? p }
        }
    }
}

// MARK: - Speed

struct SpeedView: View {
    @EnvironmentObject var s: AppState
    @State private var killTarget: ProcInfo?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Header(module: .speed, subtitle: "What slows the Mac down right now, updated every 3 seconds.")
                Card {
                    HStack {
                        Ring(value: s.snap.cpu / 100, label: "CPU", detail: String(format: "load %.0f on %d cores", s.snap.load, s.snap.cores), color: levelColor(s.snap.cpu / 100))
                        Ring(value: s.snap.memPressure, label: "Memory", detail: "\(fmt(s.snap.memUsed)) of \(fmt(s.snap.memTotal))", color: levelColor(s.snap.memPressure))
                        Ring(value: s.snap.swapRatio, label: "Swap", detail: "\(fmt(s.snap.swapUsed)) on disk", color: levelColor(s.snap.swapRatio))
                        Ring(value: s.snap.diskTotal == 0 ? 0 : 1 - Double(s.snap.diskFree) / Double(s.snap.diskTotal), label: "Disk",
                             detail: "\(fmt(s.snap.diskFree)) free", color: levelColor(1 - Double(s.snap.diskFree) / Double(max(1, s.snap.diskTotal))))
                    }
                }
                HistoryChart()
                if !s.runaways.isEmpty { RunawayCard() }
                MemoryDoctor(compact: false)
                if !s.snap.problems.isEmpty {
                    Card {
                        VStack(alignment: .leading, spacing: 6) {
                            Label("Why it may feel slow", systemImage: "tortoise.fill").font(.headline).foregroundStyle(.orange)
                            ForEach(s.snap.problems, id: \.self) { Text("• " + $0) }
                        }
                    }
                }
                BatteryCard()
                Card {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Quick fixes").font(.headline)
                        fix("Restart Siri & Shortcuts background services",
                            "Stops runaway siriactionsd / BackgroundShortcutRunner loops. They start again by themselves.", "arrow.clockwise") {
                            s.restartSiri()
                        }
                        fix("Thin Time Machine local snapshots", "Frees space macOS reserves for local backups.", "clock.arrow.circlepath") {
                            let out = sh("/usr/bin/tmutil", ["thinlocalsnapshots", "/", "999999999999", "4"])
                            s.banner = out.isEmpty ? "Asked macOS to thin local snapshots." : out
                        }
                        fix("Restart Finder and Dock", "Helps when the desktop or Dock feels stuck.", "dock.rectangle") {
                            sh("/usr/bin/killall", ["Finder", "Dock"]); s.banner = "Finder and Dock restarted."
                        }
                        if let note = s.banner { Text(note).font(.caption).foregroundStyle(Theme.accent2) }
                    }
                }
                HStack(alignment: .top, spacing: 16) {
                    Card {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Using the most CPU").font(.headline)
                            ForEach(s.procs.prefix(10)) { p in
                                HStack {
                                    Text(p.name).lineLimit(1)
                                    Spacer()
                                    Text(String(format: "%.0f%%", p.cpu)).monospacedDigit().foregroundStyle(p.cpu > 50 ? .orange : Theme.dim)
                                    Button { killTarget = p } label: { Image(systemName: "xmark.circle") }.buttonStyle(.plain)
                                        .foregroundStyle(p.mine ? Theme.dim : .clear).disabled(!p.mine).help("Quit this process")
                                }.font(.callout)
                            }
                        }
                    }
                    Card {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Using the most memory").font(.headline)
                            ForEach(s.appMemory.prefix(10)) { m in
                                HStack {
                                    Text(m.name).lineLimit(1)
                                    if m.count > 1 { Text("×\(m.count)").font(.caption2).foregroundStyle(Theme.dim) }
                                    Spacer()
                                    Text(fmt(m.bytes)).monospacedDigit().foregroundStyle(Theme.dim)
                                }.font(.callout)
                            }
                        }
                    }
                }
            }.padding(.horizontal, 28).padding(.bottom, 24)
        }
        .confirmationDialog("Quit \(killTarget?.name ?? "")?", isPresented: Binding(get: { killTarget != nil }, set: { if !$0 { killTarget = nil } })) {
            Button("Quit", role: .destructive) { if let p = killTarget { kill(p.pid, SIGTERM) }; killTarget = nil }
        } message: { Text("Unsaved work in it may be lost.") }
    }

    func fix(_ title: String, _ detail: String, _ icon: String, run: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).frame(width: 22).foregroundStyle(.cyan)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                Text(detail).font(.caption).foregroundStyle(Theme.dim)
            }
            Spacer()
            Button("Run", action: run)
        }
    }
}

/// CPU, memory and swap over the last hour.
struct HistoryChart: View {
    @EnvironmentObject var s: AppState
    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Last hour").font(.headline)
                    Spacer()
                    Text(s.samples.count < 3 ? "Collecting… (a point every 15 s)" : "since \(s.samples.first!.t.formatted(date: .omitted, time: .shortened))")
                        .font(.caption).foregroundStyle(Theme.dim)
                }
                HStack(spacing: 18) {
                    Chart(s.samples) { p in
                        LineMark(x: .value("Time", p.t), y: .value("%", p.cpu)).foregroundStyle(by: .value("Series", "CPU"))
                        LineMark(x: .value("Time", p.t), y: .value("%", p.mem)).foregroundStyle(by: .value("Series", "Memory"))
                    }
                    .chartForegroundStyleScale(["CPU": Color.cyan, "Memory": Color.purple])
                    .chartYScale(domain: 0...100)
                    .chartYAxis { AxisMarks(values: [0, 50, 100]) { v in AxisGridLine(); AxisValueLabel { Text("\(v.as(Int.self) ?? 0)%") } } }
                    .frame(height: 130)
                    Chart(s.samples) { p in
                        AreaMark(x: .value("Time", p.t), y: .value("GB", p.swapGB)).foregroundStyle(Color.orange.opacity(0.5).gradient)
                        LineMark(x: .value("Time", p.t), y: .value("GB", p.swapGB)).foregroundStyle(.orange)
                    }
                    .chartYAxis { AxisMarks { v in AxisGridLine(); AxisValueLabel { Text(String(format: "%.0f GB", v.as(Double.self) ?? 0)) } } }
                    .frame(width: 260, height: 130)
                    .overlay(alignment: .topLeading) { Text("Swap").font(.caption2).foregroundStyle(.orange).padding(4) }
                }
            }
        }
    }
}

/// Explains why memory is full and offers fixes.
struct MemoryDoctor: View {
    @EnvironmentObject var s: AppState
    let compact: Bool
    @State private var quitTarget: AppMem?

    var body: some View {
        let apps = Array(s.appMemory.filter { $0.name != "kernel_task" }.prefix(compact ? 3 : 5))
        let full = s.snap.swapUsed > 3_000_000_000 || s.snap.memPressure > 0.85
        Card {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("Memory doctor", systemImage: "stethoscope").font(.headline).foregroundStyle(full ? .orange : .cyan)
                    Spacer()
                    Text(full ? "\(fmt(s.snap.swapUsed)) swapped to disk — the Mac is out of memory" : "Memory is fine right now")
                        .font(.caption).foregroundStyle(Theme.dim)
                }
                ForEach(apps) { a in
                    HStack(spacing: 10) {
                        if let p = a.appPath { Image(nsImage: NSWorkspace.shared.icon(forFile: p)).resizable().frame(width: 18, height: 18) }
                        else { Image(systemName: "gearshape").frame(width: 18) }
                        Text(a.name).lineLimit(1)
                        if a.isBrowser && a.tabs > 0 { Text("\(a.tabs) tabs").font(.caption2).padding(.horizontal, 6).padding(.vertical, 1).background(Capsule().fill(Theme.line)) }
                        Spacer()
                        Text(fmt(a.bytes)).monospacedDigit().foregroundStyle(Theme.dim)
                        if a.name == "Brave Browser" && !compact {
                            Button("Memory Saver") { sh("/usr/bin/open", ["-a", "Brave Browser", "brave://settings/performance"]) }
                                .controlSize(.small).help("Opens Brave's setting that sleeps unused tabs")
                        }
                        if let p = a.appPath, a.mine, a.name != "Sweep",
                           NSWorkspace.shared.runningApplications.contains(where: { $0.bundleURL?.path == p }) {
                            Button("Quit") { quitTarget = a }.controlSize(.small)
                        }
                    }
                }
                if full {
                    VStack(alignment: .leading, spacing: 3) {
                        if let b = apps.first(where: { $0.isBrowser && $0.tabs > 15 }) {
                            Text("• \(b.name) has \(b.tabs) tabs open. Closing tabs you don't need frees the most memory.")
                        }
                        if s.snap.uptime > 5 * 86400 {
                            HStack {
                                Text("• The Mac hasn't restarted for \(Int(s.snap.uptime / 86400)) days. A restart clears all \(fmt(s.snap.swapUsed)) of swap.")
                                Spacer()
                                Button("Restart…") { askRestart() }.controlSize(.small)
                            }
                        }
                    }.font(.callout)
                }
            }
        }
        .confirmationDialog("Quit \(quitTarget?.name ?? "")?", isPresented: Binding(get: { quitTarget != nil }, set: { if !$0 { quitTarget = nil } })) {
            Button("Quit") { if let p = quitTarget?.appPath { SystemMonitor.quit(appPath: p) }; quitTarget = nil }
        } message: { Text("It quits normally and asks to save anything unsaved. Frees about \(fmt(quitTarget?.bytes ?? 0)).") }
    }
}

struct RunawayCard: View {
    @EnvironmentObject var s: AppState
    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                Label("Stuck in a loop", systemImage: "exclamationmark.octagon.fill").font(.headline).foregroundStyle(.red)
                ForEach(s.runaways) { r in
                    HStack {
                        Text(r.name).fontWeight(.semibold)
                        Text("\(Int(r.cpu))% CPU for \(Int(Date().timeIntervalSince(r.since) / 60)) min").foregroundStyle(Theme.dim)
                        Spacer()
                        if r.restartable { Button("Restart it") { s.restart(r.name) } }
                        else { Text("Quit it if you don't expect it to be busy").font(.caption).foregroundStyle(Theme.dim) }
                    }
                }
                if !s.autoFixRunaways {
                    Toggle("Restart stuck background services automatically", isOn: s.$autoFixRunaways).font(.caption)
                }
            }
        }
    }
}

struct BatteryCard: View {
    @EnvironmentObject var s: AppState
    var body: some View {
        let th = Battery.thermal()
        Card {
            HStack(alignment: .top, spacing: 24) {
                VStack(alignment: .leading, spacing: 6) {
                    Label("Battery & heat", systemImage: "battery.75percent").font(.headline).foregroundStyle(.green)
                    if let b = s.battery {
                        Text("\(b.percent)% · \(b.charging ? "charging" : b.plugged ? "plugged in" : "on battery")")
                        Text("Health \(Int(b.health * 100))% (\(b.maxMah) of \(b.designMah) mAh) · \(b.cycles) cycles")
                            .foregroundStyle(b.health < 0.8 ? .orange : .primary)
                        Text(String(format: "Battery %.0f °C", b.tempC)).foregroundStyle(Theme.dim)
                    } else {
                        Text("No battery found").foregroundStyle(Theme.dim)
                    }
                    Text("Temperature: \(th.label)").foregroundStyle(th.hot ? .orange : Theme.dim)
                }
                Spacer()
                VStack(alignment: .leading, spacing: 4) {
                    Text("Using the most energy").font(.caption.weight(.semibold)).foregroundStyle(Theme.dim)
                    if s.energy.isEmpty { Text("Measuring…").font(.caption).foregroundStyle(Theme.dim) }
                    ForEach(s.energy.prefix(5)) { e in
                        HStack { Text(e.name).lineLimit(1); Spacer(); Text(String(format: "%.0f", e.power)).monospacedDigit().foregroundStyle(Theme.dim) }
                            .font(.callout).frame(width: 260)
                    }
                }
            }
        }
    }
}

// MARK: - Startup items

struct StartupView: View {
    @State private var items: [StartupItem] = []
    @State private var target: StartupItem?

    var body: some View {
        VStack(spacing: 0) {
            Header(module: .startup, subtitle: "Background helpers that start with your Mac. Only your own (“You”) can be removed here.")
            ScrollView {
                VStack(spacing: 4) {
                    ForEach(items) { i in
                        HStack(spacing: 12) {
                            Circle().fill(i.loaded ? Theme.accent2 : Color.gray).frame(width: 8, height: 8).help(i.loaded ? "Running" : "Not loaded")
                            VStack(alignment: .leading, spacing: 1) {
                                Text(i.label).lineLimit(1)
                                Text(i.program.isEmpty ? i.path : i.program).font(.caption2).foregroundStyle(Theme.dim).lineLimit(1).truncationMode(.middle)
                            }
                            Spacer()
                            Text(i.scope).font(.caption).padding(.horizontal, 7).padding(.vertical, 2)
                                .background(Capsule().fill(i.editable ? Color.purple.opacity(0.35) : Theme.line))
                            Button { reveal(i.path) } label: { Image(systemName: "magnifyingglass") }.buttonStyle(.plain).foregroundStyle(Theme.dim)
                            Button { target = i } label: { Image(systemName: "trash") }.buttonStyle(.plain)
                                .foregroundStyle(i.editable ? Theme.dim : .clear).disabled(!i.editable)
                        }
                        .padding(.vertical, 7).padding(.horizontal, 10)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Theme.card))
                    }
                    Text("Login items you added yourself are in System Settings → General → Login Items.")
                        .font(.caption).foregroundStyle(Theme.dim).padding(.top, 10)
                }.padding(.horizontal, 28).padding(.bottom, 20)
            }
        }
        .onAppear { items = Startup.list() }
        .confirmationDialog("Remove \(target?.label ?? "")?", isPresented: Binding(get: { target != nil }, set: { if !$0 { target = nil } })) {
            Button("Stop and move to Trash", role: .destructive) {
                if let t = target { _ = Startup.remove(t); items = Startup.list() }
                target = nil
            }
        } message: { Text("The app that installed it may add it back the next time it runs.") }
    }
}

// MARK: - Settings

struct SettingsView: View {
    @EnvironmentObject var s: AppState
    var body: some View {
        Form {
            Section("General") {
                Toggle("Open Sweep at login", isOn: Binding(get: { s.openAtLogin }, set: { s.openAtLogin = $0 }))
                Toggle("Alert me when disk or memory runs low", isOn: s.$alertsOn)
                Toggle("Scan for junk once a week", isOn: s.$weeklyScan)
            }
            Section("Automatic cleaning (caches and update downloads only)") {
                Toggle("Clean safe caches once a week", isOn: s.$autoWeekly)
                Toggle("Clean safe caches when free space is low", isOn: s.$autoLowSpace)
                HStack {
                    Text("Low means under")
                    Slider(value: s.$lowSpaceGB, in: 3...30, step: 1).frame(width: 160)
                    Text("\(Int(s.lowSpaceGB)) GB").monospacedDigit()
                }.disabled(!s.autoLowSpace)
                Text("Safe set: browser caches, app update downloads, npm/Homebrew caches, Xcode build data, simulator caches. Never your files.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Runaway guard") {
                Toggle("Restart stuck Siri / Shortcuts / Spotlight services automatically", isOn: s.$autoFixRunaways)
                Text("A background service above 20% CPU for 5 minutes counts as stuck. Off: you only get a notification.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Permissions") {
                Button("Give Full Disk Access…") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
                }
                Text("Full Disk Access lets Sweep see the Trash, Mail downloads and other protected folders.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 520, height: 560)
    }
}
