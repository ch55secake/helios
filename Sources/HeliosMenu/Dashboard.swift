import Foundation
import HeliosCore
import Observation

private struct Report: Sendable {
  let system: SystemMetrics
  let projects: [ProjectSummary]?
  let activeRoots: Set<String>?
  let level: PressureIndicator.Level
  let activity: Activity
}

// All process inspection, Git discovery and aggregation run off the main actor.
private actor Collector {
  private var monitor = Monitor()
  private var system = SystemSampler()
  private var indicator = PressureIndicator()

  func sample(visible: Bool, reviewingStorage: Bool) -> Report {
    let metrics = system.sample()
    indicator.update(.init(memory: metrics.pressure, thermal: metrics.thermal))
    var projects: [ProjectSummary]?
    var activeRoots: Set<String>?
    if let snapshot = try? Snapshot() {
      let readings = monitor.observe(snapshot)
      if visible { projects = ProjectSummary.group(readings) }
      if visible || reviewingStorage {
        activeRoots = Set(readings.values.compactMap(\.association.root))
      }
    }
    return Report(
      system: metrics, projects: projects, activeRoots: activeRoots, level: indicator.level,
      activity: monitor.activity)
  }
}

@MainActor @Observable
final class Dashboard {
  private let collector = Collector()
  @ObservationIgnored private var timer: Task<Void, Never>?
  @ObservationIgnored var reviewingStorage = false
  private var visible = false
  private(set) var activeRoots: Set<String>?
  private(set) var level = PressureIndicator.Level.nominal
  private(set) var system: SystemMetrics?
  private(set) var projects: [ProjectSummary] = []
  private(set) var failed = false
  var showingAgents = false

  init() {
    schedule(after: 0)
  }

  func show(_ open: Bool) {
    guard visible != open else { return }
    visible = open
    if open {
      timer?.cancel()
      schedule(after: 0)
    } else {
      showingAgents = false
      projects = []
      system = nil
    }
  }

  private func schedule(after seconds: Double) {
    timer = Task { [weak self] in
      do {
        try await Task.sleep(for: .seconds(seconds), tolerance: .milliseconds(50))
      } catch {
        return
      }
      guard let self else { return }
      let report = await collector.sample(visible: visible, reviewingStorage: reviewingStorage)
      guard !Task.isCancelled else { return }
      if level != report.level { level = report.level }
      if activeRoots != report.activeRoots { activeRoots = report.activeRoots }
      if visible {
        system = report.system
        failed = report.projects == nil
        // Rank on opening, then keep existing rows under the pointer.
        let order = Dictionary(uniqueKeysWithValues: projects.enumerated().map { ($1.id, $0) })
        projects = (report.projects ?? []).sorted { lhs, rhs in
          if lhs.id == nil || rhs.id == nil { return rhs.id == nil && lhs.id != nil }
          let a = order[lhs.id] ?? .max
          let b = order[rhs.id] ?? .max
          if a != b { return a < b }
          if lhs.usage.cpu != rhs.usage.cpu { return lhs.usage.cpu > rhs.usage.cpu }
          return lhs.usage.footprint > rhs.usage.footprint
        }
      }
      schedule(after: report.activity.interval(visible: visible, pressure: report.system.elevated))
    }
  }
}
