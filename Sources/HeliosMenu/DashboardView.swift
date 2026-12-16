import HeliosCore
import SwiftUI

struct DashboardView: View {
  let dashboard: Dashboard

  var body: some View {
    ZStack {
      switch dashboard.page {
      case .projects: overview
      case .agents: AgentView { dashboard.page = .projects }
      case .storage: StorageView(dashboard: dashboard)
      }
    }
    .monospacedDigit()
    .padding(14)
    .frame(width: 400, height: 510)
    .background(MenuVisibility(dashboard: dashboard))
    .onDisappear { dashboard.show(false) }
  }

  private var overview: some View {
    GlassEffectContainer(spacing: 0) {
      VStack(spacing: 12) {
        header
        if let system = dashboard.system {
          SystemOverview(system: system)
          if dashboard.failed {
            ContentUnavailableView(
              "Processes unavailable", systemImage: "exclamationmark.circle",
              description: Text("Helios will retry on the next sample."))
          } else {
            ProjectList(projects: dashboard.projects, system: system)
          }
        } else {
          ProgressView("Sampling workloads…").frame(maxHeight: .infinity)
        }
        HStack {
          Text("Projects: 100% CPU = one core").font(.caption).foregroundStyle(.secondary)
          Spacer()
          Button("Quit Helios", systemImage: "power") { NSApp.terminate(nil) }
            .buttonStyle(.glass)
            .buttonBorderShape(.capsule)
            .keyboardShortcut("q")
        }
        .padding(.leading, 6)
      }
    }
  }

  private var header: some View {
    HStack(spacing: 8) {
      Image(nsImage: solarCore(dashboard.level))
        .renderingMode(.template).foregroundStyle(.orange.gradient)
      Text("Helios").font(.title3.weight(.semibold))
      Spacer()
      Group {
        Button("Agents", systemImage: "person.2") { dashboard.page = .agents }
          .help("Review Caelum sessions and process groups")
        Button(
          "Storage",
          systemImage: dashboard.storage.warning ? "exclamationmark.triangle.fill" : "internaldrive"
        ) { dashboard.page = .storage }
        .help(
          dashboard.storage.warning
            ? "Build storage exceeds 100 GB" : "Review Rust targets and shared Go caches"
        )
        .disabled(dashboard.system == nil)
      }
      .buttonStyle(.glass).buttonBorderShape(.capsule).controlSize(.small)
      if let battery = dashboard.system?.battery {
        VStack(alignment: .trailing, spacing: 1) {
          Label(
            "\(battery.percent)%",
            systemImage: battery.pluggedIn ? "powerplug.fill" : battery.symbol
          )
          .font(.callout)
          if let remaining = battery.remaining {
            let time = remaining.formatted(.units(allowed: [.hours, .minutes], width: .narrow))
            Text("≈\(time)").font(.caption).accessibilityLabel("About \(time) remaining")
          }
        }
        .foregroundStyle(.secondary).fixedSize()
        .accessibilityElement(children: .combine)
        .help(battery.helpText)
      }
    }
    .padding(.horizontal, 6)
  }
}

extension Battery {
  fileprivate var helpText: String {
    if pluggedIn { return "Connected to power" }
    guard let remaining else { return "On battery · Time estimate unavailable" }
    let time = remaining.formatted(.units(allowed: [.hours, .minutes], width: .wide))
    return "About \(time) remaining at recent power usage, estimated by macOS"
  }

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
    HStack(spacing: 14) {
      VStack(alignment: .leading, spacing: 10) {
        gauge(
          "System CPU", symbol: "cpu",
          value: system.cpu.map { String(format: "%.0f%%", $0) } ?? "—",
          progress: (system.cpu ?? 0) / 100, tint: .orange)
        status(
          "Thermal: \(thermal)", symbol: "thermometer.medium",
          critical: system.thermal == .critical, warning: system.thermal == .serious)
      }
      Divider().frame(height: 46)
      VStack(alignment: .leading, spacing: 10) {
        gauge(
          "Memory", symbol: "memorychip",
          value: system.memoryUsed.map {
            let gib = 1_073_741_824.0
            return String(
              format: "%.1f / %.0f GiB", Double($0) / gib, Double(system.memoryTotal) / gib)
          } ?? "—",
          progress: Double(system.memoryUsed ?? 0) / Double(system.memoryTotal), tint: .blue
        )
        .help("Estimated memory in use: non-purgeable internal, wired and compressed pages")
        status(
          "Pressure: \(pressure)", symbol: "gauge.with.dots.needle.50percent",
          critical: system.pressure == .critical, warning: system.pressure == .warning)
      }
    }
    .font(.callout)
    .padding(.vertical, 14)
    .padding(.horizontal, 16)
    .glassEffect(.regular, in: .rect(cornerRadius: 20))
  }

  private func status(_ title: String, symbol: String, critical: Bool, warning: Bool) -> some View {
    Label {
      Text(title).fontWeight(critical || warning ? .semibold : .regular)
    } icon: {
      Image(systemName: symbol)
        .foregroundStyle(critical ? .red : warning ? .orange : Color.secondary)
    }
  }

  private func gauge(
    _ title: String, symbol: String, value: String, progress: Double, tint: Color
  ) -> some View {
    HStack(spacing: 10) {
      ZStack {
        Circle().stroke(tint.opacity(0.18), lineWidth: 4)
        Circle().trim(from: 0, to: min(progress, 1))
          .stroke(tint.gradient, style: StrokeStyle(lineWidth: 4, lineCap: .round))
          .rotationEffect(.degrees(-90))
        Image(systemName: symbol).font(.body.weight(.medium)).foregroundStyle(tint)
      }
      .frame(width: 36, height: 36).accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 2) {
        Text(title).font(.caption).foregroundStyle(.secondary)
        Text(value).font(.title3.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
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
