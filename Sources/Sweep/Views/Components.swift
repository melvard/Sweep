import SwiftUI

struct Header: View {
    let module: Module
    let subtitle: String
    var body: some View {
        HStack(spacing: 14) {
            ModuleIcon(module: module, size: 44)
                .shadow(color: module.tint.opacity(0.35), radius: 8, y: 3)
            VStack(alignment: .leading, spacing: 2) {
                Text(module.rawValue).font(.system(size: 22, weight: .bold))
                Text(subtitle).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.horizontal, 28).padding(.top, 20).padding(.bottom, 14)
        .navigationTitle(module.rawValue)
    }
}

/// A grouped container like the ones in System Settings.
struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        content.padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.line.opacity(0.6), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.05), radius: 2, y: 1)
    }
}

/// The big round scan button: a glowing sphere with a soft halo.
struct OrbButton: View {
    let title: String
    let busy: Bool
    let action: () -> Void
    @State private var spin = false
    @State private var pulse = false
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().fill(Theme.accent.opacity(0.18)).frame(width: 190, height: 190)
                    .scaleEffect(pulse ? 1.06 : 0.94).opacity(pulse ? 0.55 : 1)
                Circle().fill(Theme.accent2.opacity(0.14)).frame(width: 158, height: 158)
                Circle().fill(Theme.brand)
                    .overlay(Circle().fill(LinearGradient(colors: [.white.opacity(0.45), .clear], startPoint: .top, endPoint: .center)).padding(6))
                    .overlay(Circle().strokeBorder(.white.opacity(0.35), lineWidth: 1))
                    .shadow(color: Theme.accent.opacity(0.45), radius: hover ? 26 : 18, y: 8)
                    .frame(width: 128, height: 128)
                    .scaleEffect(hover && !busy ? 1.04 : 1)
                if busy {
                    Circle().trim(from: 0, to: 0.28).stroke(.white, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .frame(width: 112, height: 112).rotationEffect(.degrees(spin ? 360 : 0))
                        .onAppear { withAnimation(.linear(duration: 1).repeatForever(autoreverses: false)) { spin = true } }
                }
                VStack(spacing: 4) {
                    Image(systemName: busy ? "hourglass" : "sparkles").font(.system(size: 22, weight: .semibold))
                    Text(title).font(.system(size: 16, weight: .semibold))
                }.foregroundStyle(.white)
            }
        }
        .buttonStyle(.plain).disabled(busy)
        .onHover { h in withAnimation(.spring(duration: 0.3)) { hover = h } }
        .onAppear { withAnimation(.easeInOut(duration: 2.2).repeatForever()) { pulse = true } }
    }
}

struct Ring: View {
    let value: Double
    let label: String
    let detail: String
    let color: Color
    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                Circle().stroke(color.opacity(0.15), lineWidth: 10)
                Circle().trim(from: 0, to: min(1, max(0.001, value)))
                    .stroke(AngularGradient(colors: [color.opacity(0.6), color], center: .center, startAngle: .degrees(0), endAngle: .degrees(360 * max(0.01, value))),
                            style: StrokeStyle(lineWidth: 10, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.smooth(duration: 0.6), value: value)
                VStack(spacing: 0) {
                    Text("\(Int(value * 100))").font(.system(size: 24, weight: .semibold, design: .rounded)).contentTransition(.numericText())
                    Text("%").font(.caption2).foregroundStyle(.secondary)
                }
            }.frame(width: 96, height: 96)
            Text(label).font(.callout.weight(.semibold))
            Text(detail).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }.frame(maxWidth: .infinity)
    }
}

func levelColor(_ v: Double) -> Color { v > 0.9 ? .red : v > 0.75 ? .orange : Theme.accent2 }

struct SizeBar: View {
    let fraction: Double
    let color: Color
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(color.opacity(0.15))
                Capsule().fill(color.gradient).frame(width: max(4, g.size.width * min(1, fraction)))
            }
        }.frame(height: 6)
    }
}

/// The standard macOS prominent button.
struct PrimaryButton: View {
    let title: String
    var icon: String? = nil
    var tint: Color = Theme.accent
    var disabled = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            if let icon { Label(title, systemImage: icon).padding(.horizontal, 6) } else { Text(title).padding(.horizontal, 6) }
        }
        .buttonStyle(.borderedProminent).controlSize(.large).tint(tint)
        .disabled(disabled)
    }
}

struct ResultBanner: View {
    let r: CleanResult
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.seal.fill").foregroundStyle(Theme.accent2).font(.title2)
            VStack(alignment: .leading) {
                Text(r.trashed > 0 ? "Freed \(fmt(r.freed)) · \(fmt(r.trashed)) moved to the Trash" : "Freed \(fmt(r.freed))").font(.headline)
                Text("\(r.removed) items removed" + (r.failed.isEmpty ? "" : " · \(r.failed.count) skipped (in use or no permission)")
                     + " · undo in History")
                    .font(.caption).foregroundStyle(Theme.dim)
            }
            Spacer()
        }
        .padding(14).background(Theme.accent2.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

extension Date {
    var ago: String {
        let d = Date().timeIntervalSince(self) / 86400
        if d < 1 { return "today" }
        if d < 60 { return "\(Int(d)) days ago" }
        if d < 730 { return "\(Int(d / 30)) months ago" }
        return "\(Int(d / 365)) years ago"
    }
}
