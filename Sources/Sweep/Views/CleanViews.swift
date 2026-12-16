import SwiftUI

struct SmartScanView: View {
    @EnvironmentObject var s: AppState
    @State private var confirm = false
    @State private var grew: [GrowthRow] = []

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                Header(module: .smart, subtitle: "One scan for junk, memory, speed and disk health.")
                if s.junk.isEmpty && !s.junkScanning {
                    VStack(spacing: 18) {
                        OrbButton(title: "Scan", busy: false) { Task { await s.scanJunk() } }
                        Text("Checks caches, logs, developer junk, installers, the Trash,\nmemory pressure and what slows the Mac down. Nothing is deleted without your OK.")
                            .multilineTextAlignment(.center).foregroundStyle(Theme.dim)
                    }.padding(.top, 30)
                    healthCards.padding(.horizontal, 28)
                } else if s.junkScanning {
                    VStack(spacing: 18) {
                        OrbButton(title: "Scanning", busy: true) {}
                        Text(s.junkStep).foregroundStyle(Theme.dim)
                    }.padding(.top, 40)
                } else {
                    results
                }
            }.padding(.bottom, 30)
        }
        .onAppear { grew = Array((Growth.deltas(days: 7)?.rows ?? []).filter { $0.delta > 0 }.prefix(3)) }
    }

    /// Memory doctor, runaway processes and what grew — shown before and after a scan.
    @ViewBuilder var healthCards: some View {
        VStack(spacing: 12) {
            if !s.runaways.isEmpty { RunawayCard() }
            if s.snap.swapUsed > 3_000_000_000 || s.snap.memPressure > 0.85 { MemoryDoctor(compact: true) }
            if !grew.isEmpty {
                Card {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Label("Grew this week", systemImage: "chart.line.uptrend.xyaxis").font(.headline).foregroundStyle(.green)
                            Spacer()
                            Button("Details") { s.module = .history }.buttonStyle(.link)
                        }
                        ForEach(grew) { r in
                            HStack { Text(friendly(r.path)); Spacer(); Text("+" + fmt(r.delta)).foregroundStyle(.orange).monospacedDigit() }
                        }
                    }
                }
            }
        }
    }

    var results: some View {
        VStack(spacing: 16) {
            if let r = s.lastResult { ResultBanner(r: r) }
            HStack(alignment: .top, spacing: 14) {
                summaryCard(icon: "wind", tint: .mint, title: "Cleanup", value: fmt(s.junkSelected),
                            detail: "selected of \(fmt(s.junkTotal)) found") { s.module = .junk }
                summaryCard(icon: "memorychip", tint: .cyan, title: "Memory",
                            value: s.snap.swapUsed > 1_000_000_000 ? "\(fmt(s.snap.swapUsed)) swap" : "OK",
                            detail: topMemory) { s.module = .speed }
                summaryCard(icon: "internaldrive", tint: .orange, title: "Disk", value: "\(fmt(s.snap.diskFree)) free",
                            detail: "Space Map shows what fills it") { s.module = .space }
            }
            if !s.snap.problems.isEmpty {
                Card {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Needs attention", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.headline)
                        ForEach(s.snap.problems, id: \.self) { Text("• " + $0) }
                    }
                }
            }
            healthCards
            HStack {
                Button("Scan again") { Task { await s.scanJunk() } }.buttonStyle(.link)
                Spacer()
                PrimaryButton(title: s.cleaning ? "Cleaning…" : s.junkSelected == 0 ? "Nothing selected" : "Clean \(fmt(s.junkSelected))", icon: "sparkles",
                              disabled: s.cleaning || s.junkSelected == 0) { confirm = true }
            }
        }
        .padding(.horizontal, 28)
        .confirmationDialog("Remove \(fmt(s.junkSelected)) of junk?", isPresented: $confirm) {
            Button("Clean") { Task { await s.cleanSelected() } }
            Button("Review first") { s.module = .junk }
        } message: { Text("Caches and logs are deleted (apps rebuild them); installers go to the Trash.") }
    }

    var topMemory: String {
        guard let t = s.appMemory.first else { return "" }
        return "\(t.name) uses the most (\(fmt(t.bytes)))"
    }

    func summaryCard(icon: String, tint: Color, title: String, value: String, detail: String, go: @escaping () -> Void) -> some View {
        Button(action: go) {
            Card {
                VStack(alignment: .leading, spacing: 8) {
                    Image(systemName: icon).font(.title2).foregroundStyle(tint)
                    Text(title).foregroundStyle(Theme.dim)
                    Text(value).font(.system(size: 22, weight: .bold, design: .rounded))
                    Text(detail).font(.caption).foregroundStyle(Theme.dim).lineLimit(2)
                }
            }
        }.buttonStyle(.plain)
    }
}

struct CleanupView: View {
    @EnvironmentObject var s: AppState
    @State private var open: Set<String> = []
    @State private var confirm = false

    var body: some View {
        VStack(spacing: 0) {
            Header(module: .junk, subtitle: "Caches, logs, build leftovers, installers and the Trash.")
            if s.junk.isEmpty {
                Spacer()
                OrbButton(title: s.junkScanning ? "Scanning" : "Scan", busy: s.junkScanning) { Task { await s.scanJunk() } }
                Text(s.junkStep).foregroundStyle(Theme.dim).padding(.top, 12)
                Spacer()
            } else {
                ScrollView {
                    VStack(spacing: 10) {
                        if let r = s.lastResult { ResultBanner(r: r) }
                        lastCleanedLine
                        ForEach(s.junk) { cat in category(cat) }
                    }.padding(.horizontal, 28).padding(.bottom, 16)
                }
                footer
            }
        }
        .confirmationDialog("Remove \(fmt(s.junkSelected))?", isPresented: $confirm) {
            Button("Clean", role: .destructive) { Task { await s.cleanSelected() } }
        } message: { Text("Items marked “Delete” are removed for good (apps rebuild them). Items marked “Trash” can be put back from History.") }
    }

    @ViewBuilder var lastCleanedLine: some View {
        if let e = s.log.first(where: { $0.source == "Cleanup" || $0.source.contains("auto-clean") }) {
            HStack {
                Image(systemName: "clock").foregroundStyle(Theme.dim)
                Text("Last cleaned \(e.date.ago) (\(e.source), \(fmt(e.freed)))").foregroundStyle(Theme.dim)
                Spacer()
            }.font(.callout)
        }
    }

    var footer: some View {
        HStack {
            Button { Task { await s.scanJunk() } } label: { Label("Rescan", systemImage: "arrow.clockwise") }.buttonStyle(.link)
            Spacer()
            Text("\(fmt(s.junkSelected)) selected").foregroundStyle(Theme.dim)
            PrimaryButton(title: s.cleaning ? "Cleaning…" : "Clean", icon: "sparkles", disabled: s.cleaning || s.junkSelected == 0) { confirm = true }
        }
        .padding(.horizontal, 28).padding(.vertical, 14)
        .background(.bar).overlay(alignment: .top) { Divider() }
    }

    func category(_ c: JunkCategory) -> some View {
        let all = !c.items.isEmpty && c.items.allSatisfy(\.selected)
        return Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    Toggle("", isOn: Binding(get: { all }, set: { s.toggle(cat: c.id, to: $0) })).toggleStyle(.checkbox).labelsHidden()
                        .disabled(c.items.isEmpty)
                    Image(systemName: c.icon).foregroundStyle(.mint).frame(width: 22)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(c.title).font(.headline)
                        Text(c.blurb).font(.caption).foregroundStyle(Theme.dim)
                    }
                    Spacer()
                    Text(fmt(c.size)).font(.system(.body, design: .rounded).weight(.semibold))
                    if !c.items.isEmpty {
                        Button { if open.contains(c.id) { open.remove(c.id) } else { open.insert(c.id) } } label: {
                            Image(systemName: open.contains(c.id) ? "chevron.up" : "chevron.down")
                        }.buttonStyle(.plain)
                    }
                }
                if open.contains(c.id) {
                    Divider().overlay(Theme.line)
                    ForEach(c.items) { i in
                        let regrow = s.regrowth(i.path, size: i.size)
                        HStack(spacing: 10) {
                            Toggle("", isOn: Binding(get: { i.selected }, set: { s.toggle(cat: c.id, item: i.id, to: $0) }))
                                .toggleStyle(.checkbox).labelsHidden()
                            VStack(alignment: .leading, spacing: 1) {
                                Text(i.name).lineLimit(1)
                                Text(regrow ?? (i.note.isEmpty ? i.path.replacingOccurrences(of: home, with: "~") : i.note))
                                    .font(.caption2).foregroundStyle(regrow != nil ? Color.orange.opacity(0.85) : Theme.dim)
                                    .lineLimit(1).truncationMode(.middle)
                            }
                            Spacer()
                            Text(i.method == .trash ? "Trash" : "Delete").font(.caption2)
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(Capsule().fill(i.method == .trash ? Color.blue.opacity(0.3) : Theme.line))
                            Text(fmt(i.size)).monospacedDigit().frame(width: 80, alignment: .trailing)
                            Button { reveal(i.path) } label: { Image(systemName: "magnifyingglass") }.buttonStyle(.plain).foregroundStyle(Theme.dim)
                        }.padding(.leading, 30)
                    }
                }
            }
        }
    }
}
