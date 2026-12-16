import SwiftUI

/// Squarified treemap layout: rectangles close to square, biggest first.
func squarify(_ values: [Double], in rect: CGRect) -> [CGRect] {
    var result = [CGRect](repeating: .zero, count: values.count)
    let total = values.reduce(0, +)
    guard total > 0, rect.width > 1, rect.height > 1 else { return result }
    let scale = Double(rect.width * rect.height) / total
    let areas = values.map { max($0 * scale, 0.0001) }
    var r = rect
    var i = 0
    while i < areas.count {
        let short = Double(min(r.width, r.height))
        func worst(_ row: ArraySlice<Double>) -> Double {
            let s = row.reduce(0, +), mx = row.max() ?? 1, mn = row.min() ?? 1
            return max(short * short * mx / (s * s), (s * s) / (short * short * mn))
        }
        var j = i + 1
        while j < areas.count && worst(areas[i...j]) <= worst(areas[i..<j]) { j += 1 }
        let row = areas[i..<j]
        let s = row.reduce(0, +)
        if r.width >= r.height {
            let w = CGFloat(s / Double(r.height)); var y = r.minY
            for (k, a) in row.enumerated() { let h = CGFloat(a) / w; result[i + k] = CGRect(x: r.minX, y: y, width: w, height: h); y += h }
            r = CGRect(x: r.minX + w, y: r.minY, width: max(0, r.width - w), height: r.height)
        } else {
            let h = CGFloat(s / Double(r.width)); var x = r.minX
            for (k, a) in row.enumerated() { let w = CGFloat(a) / h; result[i + k] = CGRect(x: x, y: r.minY, width: w, height: h); x += w }
            r = CGRect(x: r.minX, y: r.minY + h, width: r.width, height: max(0, r.height - h))
        }
        i = j
    }
    return result
}

struct SpaceMapView: View {
    @EnvironmentObject var s: AppState
    @State private var path: [String] = [home]
    @State private var loading = false
    @State private var trashTarget: SpaceNode?
    @State private var hover: String?
    private let palette: [Color] = [.orange, .pink, .purple, .cyan, .mint, .yellow, .blue, .teal, .indigo, .red]

    var current: String { path.last ?? home }
    var nodes: [SpaceNode] { s.spaceCache[current] ?? [] }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Header(module: .space, subtitle: "Every folder by size. Click a block or a row to go inside.")
            HStack(spacing: 4) {
                ForEach(Array(path.enumerated()), id: \.offset) { i, p in
                    if i > 0 { Image(systemName: "chevron.right").font(.caption).foregroundStyle(Theme.dim) }
                    Button(i == 0 ? (p == "/" ? "Disk" : p == home ? "Home" : (p as NSString).lastPathComponent) : (p as NSString).lastPathComponent) {
                        path = Array(path.prefix(i + 1)); load()
                    }
                    .buttonStyle(.plain).foregroundStyle(i == path.count - 1 ? .primary : Theme.dim)
                }
                Spacer()
                Button { load(force: true) } label: { Image(systemName: "arrow.clockwise") }.buttonStyle(.plain).help("Measure again")
                Menu("Go to") {
                    Button("Home") { path = [home]; load() }
                    Button("Library") { path = [home, home + "/Library"]; load() }
                    Button("Applications") { path = ["/Applications"]; load() }
                    Button("Whole disk") { path = ["/"]; load() }
                }.frame(width: 90)
            }.padding(.horizontal, 28).padding(.bottom, 10)

            if loading && nodes.isEmpty {
                Spacer(); HStack { Spacer(); ProgressView("Measuring \((current as NSString).lastPathComponent)…"); Spacer() }; Spacer()
            } else {
                let total = max(1, nodes.reduce(0) { $0 + $1.size })
                treemap.frame(height: 260).padding(.horizontal, 28).padding(.bottom, 12)
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(Array(nodes.prefix(200).enumerated()), id: \.element.id) { i, n in
                            row(n, color: i < 30 ? palette[i % palette.count] : .gray, frac: Double(n.size) / Double(total))
                        }
                    }.padding(.horizontal, 28).padding(.bottom, 20)
                }
            }
        }
        .onAppear { load() }
        .confirmationDialog("Move “\(trashTarget?.name ?? "")” to the Trash?", isPresented: Binding(get: { trashTarget != nil }, set: { if !$0 { trashTarget = nil } })) {
            Button("Move to Trash", role: .destructive) {
                if let t = trashTarget {
                    _ = Cleaner.remove([CleanItem(path: t.path, method: .trash, size: t.size)], source: "Space Map")
                    s.log = CleanLog.load()
                    invalidate(t.path); load(force: true)
                }
                trashTarget = nil
            }
        } message: { Text("\(fmt(trashTarget?.size ?? 0)). You can put it back from History.") }
    }

    var treemap: some View {
        GeometryReader { g in
            let shown = Array(nodes.filter { $0.size > 0 }.prefix(30))
            let rects = squarify(shown.map { Double($0.size) }, in: CGRect(origin: .zero, size: g.size))
            ZStack(alignment: .topLeading) {
                ForEach(Array(shown.enumerated()), id: \.element.id) { i, n in
                    let r = rects[i].insetBy(dx: 1.5, dy: 1.5)
                    RoundedRectangle(cornerRadius: 7)
                        .fill(palette[i % palette.count].gradient.opacity(hover == n.id ? 1 : 0.8))
                        .overlay(alignment: .topLeading) {
                            if r.width > 64 && r.height > 32 {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(n.name).font(.caption.weight(.semibold)).lineLimit(1)
                                    Text(fmt(n.size)).font(.caption2)
                                }.padding(6).foregroundStyle(.black.opacity(0.8))
                            }
                        }
                        .frame(width: max(1, r.width), height: max(1, r.height))
                        .offset(x: r.minX, y: r.minY)
                        .onHover { hover = $0 ? n.id : nil }
                        .onTapGesture { open(n) }
                        .help("\(n.name) — \(fmt(n.size))")
                }
            }
        }
    }

    func row(_ n: SpaceNode, color: Color, frac: Double) -> some View {
        HStack(spacing: 12) {
            Image(systemName: n.isDir ? "folder.fill" : "doc.fill").foregroundStyle(color).frame(width: 20)
            Text(n.name).lineLimit(1).frame(width: 260, alignment: .leading)
            SizeBar(fraction: frac, color: color)
            Text(fmt(n.size)).monospacedDigit().frame(width: 80, alignment: .trailing)
            Button { reveal(n.path) } label: { Image(systemName: "magnifyingglass") }.buttonStyle(.plain).foregroundStyle(Theme.dim)
            Button { trashTarget = n } label: { Image(systemName: "trash") }.buttonStyle(.plain)
                .foregroundStyle(Safety.canRemove(n.path) ? Theme.dim : .clear).disabled(!Safety.canRemove(n.path))
        }
        .padding(.vertical, 7).padding(.horizontal, 10)
        .background(RoundedRectangle(cornerRadius: 8).fill(hover == n.id ? Theme.line : Theme.card))
        .contentShape(Rectangle())
        .onTapGesture { open(n) }
    }

    func open(_ n: SpaceNode) { guard n.isDir else { return }; path.append(n.path); load() }

    /// Drops cached sizes for a path and every folder above it.
    func invalidate(_ p: String) {
        var q = (p as NSString).deletingLastPathComponent
        while true {
            s.spaceCache[q] = nil
            if q == "/" || q.isEmpty { break }
            q = (q as NSString).deletingLastPathComponent
        }
    }

    func load(force: Bool = false) {
        let dir = current
        if !force, s.spaceCache[dir] != nil { return }   // remembered: instant
        loading = true
        Task {
            let r = await Space.scan(dir)
            s.spaceCache[dir] = r
            loading = false
        }
    }
}

struct LargeFilesView: View {
    @EnvironmentObject var s: AppState
    enum Mode: String, CaseIterable { case big = "Big files", downloads = "Old downloads" }
    enum Kind: String, CaseIterable { case all = "All", video = "Videos", image = "Disk images", archive = "Archives", other = "Other" }
    static let ext: [Kind: Set<String>] = [
        .video: ["mp4", "mov", "mkv", "avi", "m4v", "webm", "wmv", "flv"],
        .image: ["dmg", "iso", "img", "pkg", "xip", "sparseimage", "sparsebundle", "vmdk", "qcow2", "vdi"],
        .archive: ["zip", "rar", "7z", "tar", "gz", "tgz", "bz2", "xz", "unitypackage"],
    ]

    @State private var mode: Mode = .big
    @State private var kind: Kind = .all
    @State private var files: [BigFile] = []
    @State private var loading = false
    @State private var minMB = 200.0
    @State private var onlyOld = false
    @State private var confirm = false

    func kindOf(_ f: BigFile) -> Kind {
        let e = (f.path as NSString).pathExtension.lowercased()
        return Self.ext.first { $0.value.contains(e) }?.key ?? .other
    }

    var shown: [BigFile] {
        files.filter { f in
            (kind == .all || kindOf(f) == kind) &&
            (mode == .downloads || !onlyOld || (f.lastOpened.map { Date().timeIntervalSince($0) > 180 * 86400 } ?? true))
        }
    }
    var selected: [BigFile] { files.filter(\.selected) }

    var body: some View {
        VStack(spacing: 0) {
            Header(module: .large, subtitle: "Big and forgotten files. Nothing is selected for you — these are your files.")
            HStack(spacing: 14) {
                Picker("", selection: $mode) { ForEach(Mode.allCases, id: \.self) { Text($0.rawValue) } }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 230)
                    .onChange(of: mode) { _, _ in load() }
                Picker("", selection: $kind) { ForEach(Kind.allCases, id: \.self) { Text($0.rawValue) } }
                    .labelsHidden().frame(width: 130)
                if mode == .big {
                    Text("> \(Int(minMB)) MB").monospacedDigit().frame(width: 80)
                    Slider(value: $minMB, in: 50...4000, step: 50) { editing in if !editing { load() } }.frame(width: 140)
                    Toggle("Not opened 6+ months", isOn: $onlyOld)
                } else {
                    Text("Files in Downloads added more than 30 days ago").foregroundStyle(Theme.dim)
                }
                Spacer()
            }.padding(.horizontal, 28).padding(.bottom, 12)

            if loading { Spacer(); ProgressView("Searching…"); Spacer() }
            else {
                ScrollView {
                    VStack(spacing: 4) {
                        if shown.isEmpty { Text("Nothing here.").foregroundStyle(Theme.dim).padding(30) }
                        ForEach(shown) { f in
                            HStack(spacing: 12) {
                                Toggle("", isOn: Binding(get: { f.selected }, set: { v in
                                    if let i = files.firstIndex(where: { $0.id == f.id }) { files[i].selected = v } }))
                                    .toggleStyle(.checkbox).labelsHidden()
                                Image(nsImage: NSWorkspace.shared.icon(forFile: f.path)).resizable().frame(width: 22, height: 22)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text((f.path as NSString).lastPathComponent).lineLimit(1)
                                    Text(f.path.replacingOccurrences(of: home, with: "~")).font(.caption2).foregroundStyle(Theme.dim)
                                        .lineLimit(1).truncationMode(.middle)
                                }
                                Spacer()
                                Text(mode == .downloads ? "added " + (f.added?.ago ?? "?") : (f.lastOpened.map { "opened " + $0.ago } ?? "never opened"))
                                    .font(.caption).foregroundStyle(Theme.dim).frame(width: 130, alignment: .trailing)
                                Text(fmt(f.size)).monospacedDigit().frame(width: 80, alignment: .trailing)
                                Button { reveal(f.path) } label: { Image(systemName: "magnifyingglass") }.buttonStyle(.plain).foregroundStyle(Theme.dim)
                            }
                            .padding(.vertical, 6).padding(.horizontal, 10)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Theme.card))
                        }
                    }.padding(.horizontal, 28)
                }
                HStack {
                    Text("\(shown.count) files · \(fmt(shown.reduce(0) { $0 + $1.size }))").foregroundStyle(Theme.dim)
                    Button("Select all shown") { let ids = Set(shown.map(\.id)); for i in files.indices where ids.contains(files[i].id) { files[i].selected = true } }
                        .buttonStyle(.link).disabled(shown.isEmpty)
                    Spacer()
                    PrimaryButton(title: "Move \(selected.count) to Trash", icon: "trash", tint: .pink, disabled: selected.isEmpty) { confirm = true }
                }.padding(.horizontal, 28).padding(.vertical, 14).background(.bar).overlay(alignment: .top) { Divider() }
            }
        }
        .onAppear { if files.isEmpty { load() } }
        .confirmationDialog("Move \(selected.count) files (\(fmt(selected.reduce(0) { $0 + $1.size }))) to the Trash?", isPresented: $confirm) {
            Button("Move to Trash", role: .destructive) {
                _ = Cleaner.remove(selected.map { CleanItem(path: $0.path, method: .trash, size: $0.size) }, source: mode.rawValue)
                s.log = CleanLog.load(); load()
            }
        } message: { Text("You can put them back from History until you empty the Trash.") }
    }

    func load() {
        loading = true
        let min = Int64(minMB * 1_000_000), m = mode
        Task {
            let r = await Task.detached { m == .big ? Space.bigFiles(minBytes: min) : Space.oldDownloads(days: 30) }.value
            files = r; loading = false
        }
    }
}
