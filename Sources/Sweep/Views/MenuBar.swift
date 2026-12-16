import SwiftUI

/// The menu-bar icon: green / yellow / red by health.
struct MenuBarLabel: View {
    @EnvironmentObject var s: AppState
    var body: some View {
        let (sym, color): (String, NSColor) = switch s.health {
        case .good: ("wind", .systemGreen)
        case .warn: ("wind", .systemYellow)
        case .bad: ("exclamationmark.triangle.fill", .systemRed)
        }
        Image(nsImage: tinted(sym, color))
    }

    func tinted(_ name: String, _ color: NSColor) -> NSImage {
        let cfg = NSImage.SymbolConfiguration(pointSize: 14, weight: .semibold).applying(.init(paletteColors: [color]))
        let img = NSImage(systemSymbolName: name, accessibilityDescription: "Sweep")?.withSymbolConfiguration(cfg) ?? NSImage()
        img.isTemplate = false
        return img
    }
}

/// The panel under the menu-bar icon, laid out like Control Center.
struct MenuBarView: View {
    @EnvironmentObject var s: AppState
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            gauges
            if !s.runaways.isEmpty || !s.snap.problems.isEmpty { alerts }
            busiest
            actions
            if let b = s.banner {
                Label(b, systemImage: "checkmark.circle.fill").font(.caption).foregroundStyle(Theme.accent2)
                    .transition(.opacity)
            }
        }
        .padding(14)
        .frame(width: 330)
    }

    // MARK: parts

    var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "wind")
                .font(.system(size: 14, weight: .bold)).foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(Theme.brand, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text("Sweep").font(.system(size: 14, weight: .semibold))
                HStack(spacing: 5) {
                    Circle().fill(healthColor(s.health)).frame(width: 6, height: 6)
                    Text(healthText(s)).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Text(String(format: "Load %.1f", s.snap.load))
                .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                .padding(.horizontal, 7).padding(.vertical, 3)
                .background(.quaternary, in: Capsule())
            Menu {
                Button("Open Sweep") { openMain() }
                SettingsLink { Text("Settings…") }
                Divider()
                Button("Quit Sweep") { NSApp.terminate(nil) }
            } label: { Image(systemName: "ellipsis.circle").font(.system(size: 15)) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        }
    }

    var gauges: some View {
        HStack(spacing: 0) {
            gauge("CPU", s.snap.cpu / 100, String(format: "%.0f", s.snap.cpu), "cpu")
            gauge("Memory", s.snap.memPressure, "\(Int(s.snap.memPressure * 100))", "memorychip")
            gauge("Swap", s.snap.swapRatio, short(s.snap.swapUsed), "arrow.left.arrow.right")
            gauge("Disk", 1 - Double(s.snap.diskFree) / Double(max(1, s.snap.diskTotal)), short(s.snap.diskFree), "internaldrive")
        }
        .padding(.vertical, 12)
        .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    func gauge(_ label: String, _ v: Double, _ value: String, _ icon: String) -> some View {
        VStack(spacing: 6) {
            Gauge(value: min(1, max(0, v))) {
                Image(systemName: icon)
            } currentValueLabel: {
                Text(value).font(.system(size: 12, weight: .semibold, design: .rounded)).monospacedDigit()
            }
            .gaugeStyle(.accessoryCircularCapacity)
            .tint(levelColor(v))
            .animation(.smooth, value: v)
            Text(label).font(.caption2.weight(.medium)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .help(label == "Disk" ? "\(fmt(s.snap.diskFree)) free" : label == "Swap" ? "\(fmt(s.snap.swapUsed)) swapped to disk" : "\(Int(v * 100))%")
    }

    var alerts: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(s.runaways) { r in
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.octagon.fill").foregroundStyle(.red)
                    Text("\(r.name) stuck at \(Int(r.cpu))%").font(.caption).lineLimit(1)
                    Spacer()
                    if r.restartable { Button("Restart") { s.restart(r.name) }.controlSize(.small) }
                }
            }
            ForEach(s.snap.problems, id: \.self) { p in
                Label(p, systemImage: "exclamationmark.triangle.fill").font(.caption)
                    .foregroundStyle(.primary).symbolRenderingMode(.multicolor)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    var busiest: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Busiest now").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            ForEach(s.procs.prefix(4)) { p in
                HStack(spacing: 8) {
                    ProcIcon(path: p.path).frame(width: 18, height: 18)
                    Text(p.name).font(.callout).lineLimit(1)
                    Spacer(minLength: 8)
                    SizeBar(fraction: p.cpu / 100, color: p.cpu > 50 ? .orange : Theme.accent2).frame(width: 60)
                    Text(String(format: "%.0f%%", p.cpu)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        .frame(width: 34, alignment: .trailing)
                }
            }
        }
    }

    var actions: some View {
        HStack(spacing: 8) {
            Tile(title: s.autoCleaning ? "Cleaning…" : "Clean caches", icon: "sparkles", tint: Theme.accent2) {
                Task { await s.runAutoClean("Quick clean") }
            }.disabled(s.autoCleaning)
            Tile(title: "Restart Siri", icon: "arrow.clockwise", tint: .purple) { s.restartSiri() }
            Tile(title: "Open Sweep", icon: "macwindow", tint: Theme.accent) { openMain() }
        }
    }

    func openMain() {
        openWindow(id: "main")
        NSApp.activate(ignoringOtherApps: true)
    }

    func short(_ b: Int64) -> String {
        let gb = Double(b) / 1e9
        return gb >= 10 ? String(format: "%.0fG", gb) : String(format: "%.1fG", gb)
    }
}

/// A square action tile like Control Center's.
struct Tile: View {
    let title: String
    let icon: String
    let tint: Color
    let action: () -> Void
    @State private var hover = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 28, height: 28)
                    .background(tint.gradient, in: Circle())
                Text(title).font(.caption).foregroundStyle(.primary).lineLimit(1)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 9)
            .background(hover ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.quaternary.opacity(0.6)),
                        in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 11))
            .opacity(enabled ? 1 : 0.5)
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

/// The app icon for a process inside an .app bundle, or a generic gear.
struct ProcIcon: View {
    let path: String
    var body: some View {
        if let r = path.range(of: ".app/") {
            Image(nsImage: NSWorkspace.shared.icon(forFile: String(path[..<r.lowerBound]) + ".app")).resizable()
        } else {
            Image(systemName: "gearshape.fill").resizable().scaledToFit().padding(2).foregroundStyle(.secondary)
        }
    }
}
