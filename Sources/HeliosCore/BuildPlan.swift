import Foundation

package struct BuildPlan: Sendable {
  package enum Advice {
    case local, wait, considerAegis, unknown
  }

  let checked: Date
  package let limit: Int?
  let history: NovaHistory?
  let capacity: AegisCapacity?

  package var timing: NovaTiming? { history?.timing }
  package var activeJobs: Int? { history?.jobs }

  @concurrent
  package static func check(root: String) async -> Self {
    let home = NSHomeDirectory()
    let checked = Date.now
    let limit = NovaHistory.jobLimit(home: home)
    let capacity = limit == nil ? nil : await AegisCapacity.fetch()
    return Self(
      checked: checked, limit: limit,
      history: limit == nil ? nil : NovaHistory.load(home: home, root: root), capacity: capacity)
  }

  package func remoteBlocker(now: Date) -> String? {
    guard let limit else { return "Aegis registration unavailable in Nova." }
    guard isFresh(now) else { return "Capacity expired. Refresh to check again." }
    guard let history else { return "Nova history unavailable." }
    if history.worktreeBusy { return "Nova is already using this worktree." }
    if history.jobs >= limit { return "Nova’s job limit is reached on this Mac." }
    guard let capacity else { return "Stardust unavailable on 127.0.0.1:28787." }
    guard capacity.available else { return "Aegis has high CPU or memory use." }
    guard let timing else { return "No successful last run for this worktree." }
    guard (0...604_800).contains(now.timeIntervalSince(timing.date)) else {
      return "No Nova success in the last seven days."
    }
    return nil
  }

  package func isFresh(_ now: Date) -> Bool {
    (0...30).contains(now.timeIntervalSince(checked))
      && (capacity.map { (0...30).contains(now.timeIntervalSince($0.date)) } ?? true)
  }

  package func advice(system: SystemMetrics, now: Date, storageWarning: String? = nil) -> (
    Advice, String
  ) {
    let reason: String
    if system.thermal == .serious || system.thermal == .critical {
      reason = "This Mac is under thermal pressure."
    } else if system.pressure == .warning || system.pressure == .critical {
      reason = "Memory pressure is elevated."
    } else if let battery = system.battery, !battery.pluggedIn, battery.percent <= 20 {
      reason = "Battery is low and power is disconnected."
    } else if let storageWarning {
      reason = "Storage: \(storageWarning). A remote build can limit local cache growth."
    } else if system.pressure == nil {
      return (.unknown, "Local memory pressure is unavailable.")
    } else {
      return (.local, "Thermals and memory pressure look healthy.")
    }
    return (remoteBlocker(now: now) == nil ? .considerAegis : .wait, reason)
  }

  package var remoteCPU: Double? { capacity?.cpu }
  package var remoteMemory: Double? { capacity?.memory }
}
