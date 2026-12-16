import SwiftUI

@main
struct SweepApp: App {
    @StateObject private var state = AppState()
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        Window("Sweep", id: "main") {
            RootView()
                .environmentObject(state)
                .frame(minWidth: 960, minHeight: 620)
        }
        .windowToolbarStyle(.unified)
        .defaultSize(width: 1140, height: 740)

        MenuBarExtra {
            MenuBarView().environmentObject(state)
        } label: {
            MenuBarLabel().environmentObject(state)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView().environmentObject(state)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    // Keep running in the menu bar when the window is closed.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

/// Sidebar sections, like System Settings.
private let sections: [(String, [Module])] = [
    ("", [.smart]),
    ("Clean", [.junk, .dev, .dupes, .large]),
    ("Space", [.space, .apps]),
    ("Performance", [.speed, .startup]),
    ("", [.history]),
]

struct RootView: View {
    @EnvironmentObject var s: AppState

    var body: some View {
        NavigationSplitView {
            List(selection: Binding<Module?>(get: { s.module }, set: { if let m = $0 { s.module = m } })) {
                ForEach(Array(sections.enumerated()), id: \.offset) { _, sec in
                    Section(sec.0) {
                        ForEach(sec.1) { m in
                            Label { Text(m.rawValue) } icon: { ModuleIcon(module: m, size: 22) }
                                .badge(badge(m))
                                .tag(m)
                        }
                    }
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 210, ideal: 230, max: 280)
            .safeAreaInset(edge: .bottom) { DiskMini().padding(12) }
        } detail: {
            Group {
                switch s.module {
                case .smart: SmartScanView()
                case .junk: CleanupView()
                case .dev: DeveloperView()
                case .space: SpaceMapView()
                case .large: LargeFilesView()
                case .dupes: DuplicatesView()
                case .apps: UninstallerView()
                case .speed: SpeedView()
                case .startup: StartupView()
                case .history: HistoryView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.bg)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    HStack(spacing: 6) {
                        Circle().fill(healthColor(s.health)).frame(width: 8, height: 8)
                        Text(healthText(s)).font(.callout).foregroundStyle(.secondary)
                    }.padding(.horizontal, 6)
                }
            }
        }
    }

    func badge(_ m: Module) -> Text? {
        switch m {
        case .junk where s.junkSelected > 0: Text(fmt(s.junkSelected))
        case .speed where !s.runaways.isEmpty: Text("\(s.runaways.count)")
        default: nil
        }
    }
}

/// The rounded, coloured icon tile used in the sidebar and headers (System Settings style).
struct ModuleIcon: View {
    let module: Module
    var size: CGFloat = 22
    var body: some View {
        Image(systemName: module.icon)
            .font(.system(size: size * 0.5, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: size * 0.27, style: .continuous).fill(module.tint.gradient))
    }
}

func healthColor(_ h: Health) -> Color { h == .good ? .green : h == .warn ? .yellow : .red }

@MainActor func healthText(_ s: AppState) -> String {
    if let r = s.runaways.first { return "\(r.name) is stuck" }
    if s.snap.diskFree > 0 && s.snap.diskFree < 5_000_000_000 { return "Disk almost full" }
    if s.snap.swapUsed > 3_000_000_000 { return "Memory is full" }
    if s.health == .warn { return "Needs attention" }
    return "Everything looks good"
}

struct DiskMini: View {
    @EnvironmentObject var s: AppState
    var body: some View {
        let used = s.snap.diskTotal == 0 ? 0 : 1 - Double(s.snap.diskFree) / Double(s.snap.diskTotal)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "internaldrive.fill").foregroundStyle(.secondary)
                Text("Macintosh HD").font(.caption.weight(.semibold))
                Spacer()
                Text("\(Int(used * 100))%").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
            }
            ProgressView(value: used).tint(used > 0.95 ? .red : used > 0.85 ? .orange : Theme.accent2)
            Text("\(fmt(s.snap.diskFree)) available of \(fmt(s.snap.diskTotal))").font(.caption2).foregroundStyle(.secondary)
        }
        .padding(10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}
