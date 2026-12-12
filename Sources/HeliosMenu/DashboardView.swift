import HeliosCore
import SwiftUI

struct DashboardView: View {
  let dashboard: Dashboard

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 8) {
        Image(nsImage: solarCore(dashboard.level))
          .renderingMode(.template).foregroundStyle(.orange)
        Text("Helios").font(.title3.weight(.semibold))
        Spacer()
        if let battery = dashboard.system?.battery {
          Label(
            "\(battery.percent)%",
            systemImage: battery.pluggedIn ? "powerplug.fill" : battery.symbol
          )
          .font(.callout).foregroundStyle(.secondary)
          .help(battery.pluggedIn ? "Connected to power" : "On battery")
        }
      }
      .padding(.bottom, 14)
      if let system = dashboard.system {
        SystemOverview(system: system)
        Divider().padding(.vertical, 12)
        if dashboard.failed {
          ContentUnavailableView(
            "Processes unavailable", systemImage: "exclamationmark.circle",
            description: Text("Helios will retry on the next sample."))
        } else {
          ProjectList(projects: dashboard.projects)
        }
      } else {
        ProgressView("Sampling workloads…").frame(maxHeight: .infinity)
      }
      Divider().padding(.vertical, 10)
      HStack {
        Text("Projects: 100% CPU = one core").font(.caption).foregroundStyle(.secondary)
        Spacer()
        Button("Quit Helios") { NSApp.terminate(nil) }
          .keyboardShortcut("q").controlSize(.small)
      }
    }
    .monospacedDigit()
    .padding(16)
    .frame(width: 400, height: 510)
    .background(MenuVisibility(dashboard: dashboard))
    .onDisappear { dashboard.show(false) }
  }
}

extension Battery {
  fileprivate var symbol: String {
    let rounded = ((percent + 12) / 25) * 25
    return "battery.\(rounded)percent"
  }
}

// A MenuBarExtra window can be hidden without removing its SwiftUI content.
private struct MenuVisibility: NSViewRepresentable {
  let dashboard: Dashboard

  func makeNSView(context: Context) -> Observer { Observer() }

  func updateNSView(_ view: Observer, context: Context) {
    view.dashboard = dashboard
  }

  final class Observer: NSView {
    weak var dashboard: Dashboard?

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      let center = NotificationCenter.default
      center.removeObserver(self)
      if let window {
        center.addObserver(
          self, selector: #selector(refresh), name: NSWindow.didChangeOcclusionStateNotification,
          object: window)
      }
      refresh()
    }

    @objc private func refresh(_ notification: Notification? = nil) {
      Task { @MainActor [weak self] in
        guard let self else { return }
        dashboard?.show(window?.occlusionState.contains(.visible) == true)
      }
    }
  }
}

private struct SystemOverview: View {
  let system: SystemMetrics

  var body: some View {
    VStack(spacing: 12) {
      HStack(spacing: 16) {
        gauge(
          "System CPU", value: system.cpu.map { String(format: "%.0f%%", $0) } ?? "—",
          progress: (system.cpu ?? 0) / 100, tint: .orange)
        Divider().frame(height: 30)
        gauge(
          "Memory",
          value: system.memoryUsed.map {
            let gib = 1_073_741_824.0
            return String(
              format: "%.1f / %.0f GiB", Double($0) / gib, Double(system.memoryTotal) / gib)
          } ?? "—",
          progress: Double(system.memoryUsed ?? 0) / Double(system.memoryTotal), tint: .blue
        )
        .help("Estimated memory in use: non-purgeable internal, wired and compressed pages")
      }
      HStack {
        Label("Pressure: \(pressure)", systemImage: "memorychip")
          .foregroundStyle(
            tint(critical: system.pressure == .critical, warning: system.pressure == .warning))
        Spacer()
        Label("Thermal: \(thermal)", systemImage: "thermometer.medium")
          .foregroundStyle(
            tint(critical: system.thermal == .critical, warning: system.thermal == .serious))
      }
      .font(.callout)
    }
    .padding(12)
    .background(.quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 14))
  }

  private func tint(critical: Bool, warning: Bool) -> Color {
    critical ? .red : warning ? .orange : .secondary
  }

  private func gauge(_ title: String, value: String, progress: Double, tint: Color) -> some View {
    HStack(spacing: 10) {
      ZStack {
        Circle().stroke(tint.opacity(0.18), lineWidth: 4)
        Circle().trim(from: 0, to: min(progress, 1))
          .stroke(tint, style: StrokeStyle(lineWidth: 4, lineCap: .round))
          .rotationEffect(.degrees(-90))
      }
      .frame(width: 32, height: 32).accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 2) {
        Text(title).font(.caption).foregroundStyle(.secondary)
        Text(value).font(.headline).lineLimit(1).minimumScaleFactor(0.85)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityElement(children: .combine)
  }

  private var pressure: String {
    switch system.pressure {
    case .normal: "Normal"
    case .warning: "Warning"
    case .critical: "Critical"
    case nil: "Unknown"
    }
  }

  private var thermal: String {
    switch system.thermal {
    case .nominal: "Nominal"
    case .fair: "Fair"
    case .serious: "Serious"
    case .critical: "Critical"
    @unknown default: "Unknown"
    }
  }
}
