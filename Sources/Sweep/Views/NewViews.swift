import SwiftUI

// MARK: - Developer

struct DeveloperView: View {
    @EnvironmentObject var s: AppState
    @State private var groups: [DevGroup] = []
    @State private var loading = false
    @State private var sim: (size: Int64, unavailable: Int) = (0, 0)
    @State private var open: Set<String> = ["xcode", "unity", "vscode", "claude"]
    @State private var confirm = false
    @State private var result: CleanResult?
    @State private var note: String?

    var selected: [DevItem] { groups.flatMap(\.items).filter { $0.selected && !$0.locked } }

    var body: some View {
        VStack(spacing: 0) {
            Header(module: .dev, subtitle: "Xcode, Unity, VS Code and Claude leftovers — your biggest wins in past cleanups.")
            if loading && groups.isEmpty {
                Spacer(); ProgressView("Measuring developer folders…"); Spacer()
            } else {
                ScrollView {
                    VStack(spacing: 10) {
                        if let r = result { ResultBanner(r: r) }
                        Card {
                            HStack(spacing: 12) {
                                Image(systemName: "iphone").foregroundStyle(.indigo).frame(width: 22)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("iOS simulators").font(.headline)
                                    Text("\(fmt(sim.size)) in simulator devices · \(sim.unavailable) unavailable (for iOS versions you no longer have)")
                                        .font(.caption).foregroundStyle(Theme.dim)
                                    if let note { Text(note).font(.caption).foregroundStyle(Theme.accent2) }
                                }
                                Spacer()
                                Button("Delete unavailable") {
                                    Task {
                                        await Task.detached { DevScanner.deleteUnavailableSimulators() }.value
                                        note = "Deleted unavailable simulators."; load()
                                    }
                                }.disabled(sim.unavailable == 0)
                            }
                        }
                        ForEach($groups) { $g in group($g) }
                    }.padding(.horizontal, 28).padding(.bottom, 16)
                }
                HStack {
                    Button { load() } label: { Label("Rescan", systemImage: "arrow.clockwise") }.buttonStyle(.link)
                    Spacer()
                    Text("\(fmt(selected.reduce(0) { $0 + $1.size })) selected").foregroundStyle(Theme.dim)
                    PrimaryButton(title: "Clean", icon: "sparkles", tint: .indigo, disabled: selected.isEmpty) { confirm = true }
                }.padding(.horizontal, 28).padding(.vertical, 14).background(.bar).overlay(alignment: .top) { Divider() }
            }
        }
        .onAppear { if groups.isEmpty { load() } }
        .confirmationDialog("Remove \(selected.count) items (\(fmt(selected.reduce(0) { $0 + $1.size })))?", isPresented: $confirm) {
            Button("Clean", role: .destructive) {
                let items = selected.map { CleanItem(path: $0.path, method: $0.method, size: $0.size) }
                Task {
                    result = await Task.detached { Cleaner.remove(items, source: "Developer") }.value
                    s.log = CleanLog.load(); load()
                }
            }
        } message: { Text("Build data and caches are deleted (they're rebuilt). Unity editors and archives go to the Trash.") }
    }

    func group(_ g: Binding<DevGroup>) -> some View {
        let gv = g.wrappedValue
        return Card {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 12) {
                    Image(systemName: gv.icon).foregroundStyle(.indigo).frame(width: 22)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(gv.title).font(.headline)
                        Text(gv.blurb).font(.caption).foregroundStyle(Theme.dim)
                    }
                    Spacer()
                    Text(fmt(gv.size)).font(.system(.body, design: .rounded).weight(.semibold))
                    Button { if open.contains(gv.id) { open.remove(gv.id) } else { open.insert(gv.id) } } label: {
                        Image(systemName: open.contains(gv.id) ? "chevron.up" : "chevron.down")
                    }.buttonStyle(.plain)
                }
                if open.contains(gv.id) {
                    if gv.items.isEmpty { Text("Nothing to clean here.").font(.caption).foregroundStyle(Theme.dim).padding(.leading, 34) }
                    ForEach(g.items) { $i in
                        HStack(spacing: 10) {
                            if i.locked { Image(systemName: "lock.fill").foregroundStyle(Theme.dim).frame(width: 14) }
                            else { Toggle("", isOn: $i.selected).toggleStyle(.checkbox).labelsHidden() }
                            VStack(alignment: .leading, spacing: 1) {
                                Text(i.name).lineLimit(1)
                                Text(i.note).font(.caption2).foregroundStyle(Theme.dim).lineLimit(1)
                            }
                            Spacer()
                            Text(fmt(i.size)).monospacedDigit().frame(width: 80, alignment: .trailing)
                            Button { reveal(i.path) } label: { Image(systemName: "magnifyingglass") }.buttonStyle(.plain).foregroundStyle(Theme.dim)
                        }.padding(.leading, 34)
                    }
                }
            }
        }
    }

    func load() {
        loading = true
        Task {
            let (g, si) = await Task.detached { (DevScanner.scan(), DevScanner.simulatorInfo()) }.value
            groups = g; sim = si; loading = false
        }
    }
}

// MARK: - Duplicates

struct DuplicatesView: View {
    @EnvironmentObject var s: AppState
    @State private var scanning = false
    @State private var step = ""
    @State private var confirm = false
    @State private var result: CleanResult?

    var selected: [DupFile] { s.dupes.flatMap(\.files).filter(\.selected) }
    var selectedSize: Int64 { s.dupes.reduce(0) { $0 + $1.size * Int64($1.files.filter(\.selected).count) } }

    var body: some View {
        VStack(spacing: 0) {
            Header(module: .dupes, subtitle: "Exact copies in Downloads, Desktop and Documents. The newest copy is always kept.")
            if !s.dupesScanned || scanning {
                Spacer()
                OrbButton(title: scanning ? "Scanning" : "Find", busy: scanning) { scan() }
                Text(scanning ? step : "Compares file contents, not just names. Copies inside projects are never pre-selected.")
                    .foregroundStyle(Theme.dim).padding(.top, 12)
                Spacer()
            } else {
                ScrollView {
                    VStack(spacing: 8) {
                        if let r = result { ResultBanner(r: r) }
                        if s.dupes.isEmpty { Text("No duplicates found.").foregroundStyle(Theme.dim).padding(30) }
                        ForEach($s.dupes) { $g in
                            Card {
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack {
                                        Text("\(g.files.count) copies · \(fmt(g.size)) each").font(.headline)
                                        Spacer()
                                        Text("\(fmt(g.wasted)) wasted").foregroundStyle(.teal)
                                    }
                                    ForEach($g.files) { $f in
                                        HStack(spacing: 10) {
                                            Toggle("", isOn: $f.selected).toggleStyle(.checkbox).labelsHidden()
                                            Image(nsImage: NSWorkspace.shared.icon(forFile: f.path)).resizable().frame(width: 18, height: 18)
                                            Text(f.path.replacingOccurrences(of: home, with: "~")).font(.callout).lineLimit(1).truncationMode(.middle)
                                            Spacer()
                                            if f.id == g.files.first?.id { Text("newest").font(.caption2).padding(.horizontal, 6).padding(.vertical, 1).background(Capsule().fill(.teal.opacity(0.3))) }
                                            Text(f.modified.ago).font(.caption).foregroundStyle(Theme.dim)
                                            Button { reveal(f.path) } label: { Image(systemName: "magnifyingglass") }.buttonStyle(.plain).foregroundStyle(Theme.dim)
                                        }
                                    }
                                }
                            }
                        }
                    }.padding(.horizontal, 28).padding(.bottom, 16)
                }
                HStack {
                    Button { scan() } label: { Label("Scan again", systemImage: "arrow.clockwise") }.buttonStyle(.link)
                    Spacer()
                    Text("\(s.dupes.count) s.dupes · \(fmt(s.dupes.reduce(0) { $0 + $1.wasted })) wasted").foregroundStyle(Theme.dim)
                    PrimaryButton(title: "Move \(selected.count) to Trash", icon: "trash", tint: .teal, disabled: selected.isEmpty) { confirm = true }
                }.padding(.horizontal, 28).padding(.vertical, 14).background(.bar).overlay(alignment: .top) { Divider() }
            }
        }
        .confirmationDialog("Move \(selected.count) copies (\(fmt(selectedSize))) to the Trash?", isPresented: $confirm) {
            Button("Move to Trash", role: .destructive) {
                let items = selected.map { CleanItem(path: $0.path, method: .trash) }
                Task {
                    result = await Task.detached { Cleaner.remove(items, source: "Duplicates") }.value
                    s.log = CleanLog.load()
                    for gi in s.dupes.indices { s.dupes[gi].files.removeAll { !exists($0.path) } }
                    s.dupes.removeAll { $0.files.count < 2 }
                }
            }
        } message: { Text("You can put them back from History or the Trash.") }
    }

    func scan() {
        scanning = true; result = nil
        Task {
            s.dupes = await Task.detached { Dupes.scan { st in Task { @MainActor in step = st } } }.value
            scanning = false; s.dupesScanned = true
        }
    }
}

// MARK: - History

struct HistoryView: View {
    @EnvironmentObject var s: AppState
    @State private var tab = 0
    @AppStorage("historyDays") private var days = 7
    @AppStorage("historyScope") private var scopePath = ""     // "" = whole Mac
    @State private var scopes: [GrowthScope] = []
    @State private var growth: Growth.Result?
    private let dayChoices = [1, 2, 3, 4, 5, 6, 7, 10, 15, 30]
    private var scope: String? { scopePath.isEmpty ? nil : scopePath }
    @State private var open: Set<Double> = []
    @State private var message: String?

    var body: some View {
        VStack(spacing: 0) {
            Header(module: .history, subtitle: "What grew on your disk, and everything Sweep removed.")
            Picker("", selection: $tab) { Text("What grew").tag(0); Text("Clean log").tag(1) }
                .pickerStyle(.segmented).labelsHidden().frame(width: 260).padding(.bottom, 12)
            if tab == 0 { grew } else { cleanLog }
        }
        .onAppear { scopes = Growth.scopes(); refresh(); s.log = CleanLog.load() }
    }

    func refresh() {
        if let sc = scope, !scopes.contains(where: { $0.path == sc }) { scopePath = "" }
        growth = Growth.deltas(days: days, scope: scope)
    }

    func addFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: home)
        panel.prompt = "Watch Folder"
        panel.message = "Sweep will measure what's inside this folder every day."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Growth.addFolder(url.path)
        scopes = Growth.scopes()
        scopePath = url.path
        Task { await s.takeSnapshot(); refresh() }
    }

    var controls: some View {
        HStack(spacing: 10) {
            Menu {
                ForEach(scopes) { sc in
                    Button { scopePath = sc.path ?? ""; refresh() } label: {
                        if sc.path == scope { Label(sc.title, systemImage: "checkmark") } else { Text(sc.title) }
                    }
                    if sc.path == nil { Divider() }
                }
                Divider()
                Button("Add Folder…") { addFolder() }
            } label: {
                Label(scopes.first { $0.path == scope }?.title ?? "Whole Mac", systemImage: scope == nil ? "desktopcomputer" : "folder")
            }
            .fixedSize()

            if let sc = scopes.first(where: { $0.path == scope && $0.custom }) {
                Button { Growth.removeFolder(sc.path!); scopes = Growth.scopes(); scopePath = ""; refresh() } label: {
                    Image(systemName: "minus.circle")
                }.buttonStyle(.borderless).help("Stop watching this folder")
            }

            Picker("Compared with", selection: $days) {
                ForEach(dayChoices, id: \.self) { d in Text(d == 1 ? "1 day ago" : "\(d) days ago").tag(d) }
            }
            .fixedSize()
            .onChange(of: days) { _, _ in refresh() }

            Spacer()
            if s.snapshotting { ProgressView().controlSize(.small); Text("Measuring…").foregroundStyle(.secondary) }
            Button("Measure Now") { Task { await s.takeSnapshot(); refresh() } }.disabled(s.snapshotting)
        }
    }

    var grew: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                controls
                if let g = growth {
                    let up = g.rows.filter { $0.delta > 0 }.reduce(0) { $0 + $1.delta }
                    let down = g.rows.filter { $0.delta < 0 }.reduce(0) { $0 - $1.delta }
                    HStack(alignment: .firstTextBaseline) {
                        Text("Since \(g.from.formatted(date: .abbreviated, time: .shortened))").font(.headline)
                        Text("+\(fmt(up)) grew").font(.headline).foregroundStyle(.orange)
                        Text("−\(fmt(down)) shrank").font(.headline).foregroundStyle(.green)
                    }.padding(.top, 8)
                    if g.short {
                        Label("Sweep has only measured \(scope == nil ? "your Mac" : "this folder") since \(g.from.formatted(date: .abbreviated, time: .omitted)), so this compares with that.",
                              systemImage: "info.circle").font(.caption).foregroundStyle(.secondary)
                    }
                    if g.rows.isEmpty {
                        Text("Nothing changed by more than \(scope == nil ? "20" : "5") MB.").foregroundStyle(.secondary).padding(.vertical, 8)
                    }
                    let maxD = Double(g.rows.map { abs($0.delta) }.max() ?? 1)
                    ForEach(g.rows) { r in
                        HStack(spacing: 12) {
                            Text(scope == nil ? friendly(r.path) : (r.path as NSString).lastPathComponent)
                                .lineLimit(1).truncationMode(.middle).frame(width: 300, alignment: .leading)
                            SizeBar(fraction: Double(abs(r.delta)) / maxD, color: r.delta > 0 ? .orange : .green)
                            Text((r.delta > 0 ? "+" : "−") + fmt(abs(r.delta))).monospacedDigit()
                                .foregroundStyle(r.delta > 0 ? .orange : .green).frame(width: 90, alignment: .trailing)
                            Text("now \(fmt(r.now))").font(.caption).foregroundStyle(.secondary).frame(width: 90, alignment: .trailing)
                            if scope == nil && Growth.folders.contains(r.path) {
                                Button { scopePath = r.path; refresh() } label: { Image(systemName: "chevron.right.circle") }
                                    .buttonStyle(.plain).foregroundStyle(.secondary).help("See what grew inside")
                            }
                            Button { reveal(r.path) } label: { Image(systemName: "magnifyingglass") }.buttonStyle(.plain).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 6).padding(.horizontal, 10)
                        .background(Theme.card, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) { if Growth.folders.contains(r.path) { scopePath = r.path; refresh() } }
                        .help(Growth.folders.contains(r.path) ? "Double-click to see what grew inside" : r.path.replacingOccurrences(of: home, with: "~"))
                    }
                } else {
                    Card {
                        Text(scope == nil
                             ? "Sweep measures your main folders once a day. After the second measurement you'll see here what grew — for example which cache or download filled the disk this week."
                             : "This folder has been measured fewer than two times. Click Measure Now today and again later, or wait for the daily measurement, to see what grew inside it.")
                            .foregroundStyle(.secondary)
                    }
                }
            }.padding(.horizontal, 28).padding(.bottom, 20)
        }
    }

    var cleanLog: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                if let m = message { Text(m).foregroundStyle(Theme.accent2) }
                if s.log.isEmpty { Text("Nothing cleaned yet.").foregroundStyle(Theme.dim) }
                ForEach(s.log) { e in
                    Card {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(e.source).font(.headline)
                                Text(e.date.formatted(date: .abbreviated, time: .shortened)).foregroundStyle(Theme.dim)
                                Spacer()
                                Text(e.trashed > 0 ? "\(fmt(e.freed)) deleted · \(fmt(e.trashed)) to Trash" : "\(fmt(e.freed)) freed")
                                    .font(.callout.weight(.semibold))
                                Button { if open.contains(e.id) { open.remove(e.id) } else { open.insert(e.id) } } label: {
                                    Image(systemName: open.contains(e.id) ? "chevron.up" : "chevron.down")
                                }.buttonStyle(.plain)
                            }
                            if open.contains(e.id) {
                                ForEach(e.items, id: \.self) { i in
                                    HStack {
                                        Image(systemName: i.trashed == nil ? "xmark.bin" : "trash").foregroundStyle(Theme.dim).frame(width: 16)
                                        Text(i.path.replacingOccurrences(of: home, with: "~")).font(.caption).lineLimit(1).truncationMode(.middle)
                                        Spacer()
                                        Text(fmt(i.size)).font(.caption).monospacedDigit()
                                        if CleanLog.canPutBack(i) {
                                            Button("Put back") {
                                                message = CleanLog.putBack(i) ? "Put back \((i.path as NSString).lastPathComponent)." : "Couldn't put it back."
                                            }.controlSize(.small)
                                        } else if i.trashed == nil {
                                            Text("deleted").font(.caption2).foregroundStyle(Theme.dim)
                                        } else {
                                            Text("Trash emptied").font(.caption2).foregroundStyle(Theme.dim)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }.padding(.horizontal, 28).padding(.bottom, 20)
        }
    }
}
