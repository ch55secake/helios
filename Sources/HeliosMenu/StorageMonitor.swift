import Foundation
import HeliosCore
import Observation
import UserNotifications

// One scan at a time, independent of the menu's lifetime. Keep the previous
// complete snapshot visible until its replacement is ready.
@MainActor @Observable
final class StorageMonitor {
  private(set) var items: [StorageItem] = []
  private(set) var started = Date.distantPast
  private(set) var observed: Set<String> = []
  private(set) var progress: String?
  private(set) var warningText: String?
  var warning: Bool { warningText != nil }
  private var free: Double?
  func buildWarning(root: String, now: Date) -> String? {
    guard warning, (0...21600).contains(now.timeIntervalSince(started)) else { return nil }
    return budget.warning(items, free: free, root: root)
  }
  var budget = load("storageBudget", StorageBudget()) {
    didSet {
      save("storageBudget", budget)
      warningText = budget.warning(items, free: free)
    }
  }
  private(set) var rule = load("cacheRule", CacheRule(scopes: [], days: 7))
  private(set) var history = load("cacheHistory", [String]())
  var notify = load("storageNotifications", false) {
    didSet { save("storageNotifications", notify) }
  }
  private static func load<T: Decodable>(_ key: String, _ fallback: T) -> T {
    guard let data = UserDefaults.standard.data(forKey: key) else { return fallback }
    return (try? JSONDecoder().decode(T.self, from: data)) ?? fallback
  }
  private func save<T: Encodable>(_ key: String, _ value: T) {
    UserDefaults.standard.set(try? JSONEncoder().encode(value), forKey: key)
  }
  func configure(_ scopes: [CacheScope], days: Int) {
    rule = CacheRule(scopes: scopes, days: days)
    save("cacheRule", rule)
  }
  func notifications(_ enabled: Bool) {
    guard enabled else {
      notify = false
      return
    }
    Task {
      notify =
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert]))
        == true
    }
  }
  private func announce(_ text: String) {
    guard notify else { return }
    let content = UNMutableNotificationContent()
    content.title = "Helios Storage"
    content.body = text
    UNUserNotificationCenter.current().add(
      UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil),
      withCompletionHandler: nil)
  }
  var message: String?
  @ObservationIgnored private var scan: Task<Void, Never>?
  @ObservationIgnored private var roots: Set<String> = []
  @ObservationIgnored private var lastAttempt = Date.distantPast
  @ObservationIgnored private var duringScan: Set<String> = []
  @ObservationIgnored private var current: Set<String>?
  private(set) var cleaning = false

  func sample(_ active: Set<String>?) {
    current = active
    guard let active else { return }
    if !active.isSubset(of: observed) { observed.formUnion(active) }
    if scan != nil { duringScan.formUnion(active) }
    if Date.now.timeIntervalSince(lastAttempt) >= 6 * 3600, scan == nil {
      refresh(active, scheduled: true)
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
    guard !cleaning else { return }
    scan?.cancel()
    scan = nil
    progress = nil
    if started == .distantPast { items = [] }
    message = "Scan stopped"
  }

  func refresh(_ active: Set<String>, adding: [String] = [], scheduled: Bool = false) {
    guard !cleaning else { return }
    scan?.cancel()
    roots.formUnion(observed)
    roots.formUnion(active)
    roots.formUnion(adding)
    roots.formUnion(rule.scopes.map(\.root))
    duringScan = active
    let began = Date.now
    if scheduled { lastAttempt = began }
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
        }
        try Task.checkCancellation()
        started = began
        items = next
        let protected = observed.union(duringScan)
        observed = duringScan
        let old = warningText
        let disk = try? FileManager.default.attributesOfFileSystem(forPath: NSHomeDirectory())
        if let available = disk?[.systemFreeSize] as? NSNumber,
          let capacity = disk?[.systemSize] as? NSNumber, capacity.doubleValue > 0
        {
          free = available.doubleValue * 100 / capacity.doubleValue
        } else {
          free = nil
        }
        warningText = budget.warning(next, free: free)
        if let warningText, old != warningText { announce(warningText) }
        if scheduled, !rule.scopes.isEmpty, current != nil {
          let scopes = rule.candidates(items: next, protected: protected)
          if !scopes.isEmpty {
            scan = nil
            clean([], automatic: scopes)
            return
          }
        }
      } catch {
        guard !Task.isCancelled else { return }
        message = "Couldn’t finish the scan"
      }
      progress = nil
      scan = nil
    }
  }

  func clean(_ previews: [CachePreview], automatic: [CacheScope] = []) {
    guard scan == nil, !cleaning else { return }
    cleaning = true
    progress = "Cleaning…"
    message = nil
    Task(priority: .utility) {
      var count = 0
      var bytes: UInt64 = 0
      let scopes = automatic.isEmpty ? previews.map(\.scope) : automatic
      for scope in scopes {
        guard current?.contains(scope.root) == false else { continue }
        do {
          let preview: CachePreview
          if let manual = previews.first(where: { $0.scope == scope }) {
            preview = manual
          } else {
            guard rule.scopes.contains(scope), !observed.contains(scope.root) else { continue }
            preview = try await scope.preview(days: rule.days)
            guard !observed.contains(scope.root), current != nil else { continue }
          }
          try await preview.scope.clean(preview)
          bytes += preview.bytes
          count += 1
        } catch { continue }
      }
      cleaning = false
      progress = nil
      if count > 0 || automatic.isEmpty { refresh(current ?? []) }
      let result =
        "Cleaned \(count) of \(scopes.count) · \(bytes.formatted(.byteCount(style:.file))) allocated"
      message = result
      history = Array((["\(Date.now.formatted()) · \(result)"] + history).prefix(10))
      save("cacheHistory", history)
      if count > 0 { announce(result) }
    }
  }
}
