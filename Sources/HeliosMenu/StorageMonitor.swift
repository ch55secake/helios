import Foundation
import HeliosCore
import Observation

// One scan at a time, independent of the menu's lifetime. Keep the previous
// complete snapshot visible until its replacement is ready.
@MainActor @Observable
final class StorageMonitor {
  private(set) var items: [StorageItem] = []
  private(set) var started = Date.distantPast
  private(set) var observed: Set<String> = []
  private(set) var progress: String?
  private(set) var warning = false
  var message: String?
  @ObservationIgnored private var scan: Task<Void, Never>?
  @ObservationIgnored private var roots: Set<String> = []
  @ObservationIgnored private var lastAttempt = Date.distantPast
  @ObservationIgnored private var duringScan: Set<String> = []

  func sample(_ active: Set<String>?) {
    guard let active else { return }
    if !active.isSubset(of: observed) { observed.formUnion(active) }
    if scan != nil { duringScan.formUnion(active) }
    if Date.now.timeIntervalSince(lastAttempt) >= 6 * 3600, scan == nil {
      refresh(active)
    }
  }

  func open(_ active: Set<String>?) {
    guard scan == nil else { return }
    let current = active ?? []
    if started == .distantPast || !current.isSubset(of: roots)
      || Date.now.timeIntervalSince(started) >= 300
    {
      refresh(current)
    }
  }

  func stop() {
    scan?.cancel()
    scan = nil
    progress = nil
    if started == .distantPast { items = [] }
    message = "Scan stopped"
  }

  func refresh(_ active: Set<String>, adding: [String] = []) {
    scan?.cancel()
    roots.formUnion(observed)
    roots.formUnion(active)
    roots.formUnion(adding)
    duringScan = active
    lastAttempt = .now
    message = nil
    progress = "Finding folders…"
    let streaming = started == .distantPast
    if streaming { items = [] }
    scan = Task(priority: .utility) { [roots] in
      var next: [StorageItem] = []
      do {
        try await StorageScan.run(
          roots: roots,
          progress: { path, index, count in
            guard !Task.isCancelled else { return }
            let url = URL(filePath: path, directoryHint: .isDirectory)
            let name =
              url.lastPathComponent == "target"
              ? url.deletingLastPathComponent().lastPathComponent : url.lastPathComponent
            self.progress = "\(index)/\(count) · \(name)"
          }
        ) { item in
          guard !Task.isCancelled else { return }
          next.append(item)
          if streaming { self.items.append(item) }
          if next.reduce(0, { $0 + $1.bytes }) >= 100_000_000_000 { self.warning = true }
        }
        try Task.checkCancellation()
        started = lastAttempt
        items = next
        observed = duringScan
        warning = next.reduce(0, { $0 + $1.bytes }) >= 100_000_000_000
      } catch {
        guard !Task.isCancelled else { return }
        message = "Couldn’t finish the scan"
      }
      progress = nil
      scan = nil
    }
  }
}
