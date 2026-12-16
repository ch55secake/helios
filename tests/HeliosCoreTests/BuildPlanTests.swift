import Foundation
import SQLite3
import Testing

@testable import HeliosCore

private let now = Date(timeIntervalSince1970: 1_800_000_000)

private func system(
  _ thermal: ProcessInfo.ThermalState = .nominal, pressure: MemoryPressure? = .normal,
  battery: Battery? = nil
) -> SystemMetrics {
  SystemMetrics(
    cpu: 50, memoryUsed: nil, memoryTotal: 1, pressure: pressure, thermal: thermal, battery: battery
  )
}

private func plan(
  jobs: Int = 0, busy: Bool = false, age: Double = 10, cpu: Double = 12, memory: Double = 40,
  timingAge: Double = 100
) -> BuildPlan {
  let timing = NovaTiming(
    date: now.addingTimeInterval(-timingAge), total: 10, queue: 0.2, execution: 8)
  return BuildPlan(
    checked: now, limit: 2, history: NovaHistory(jobs: jobs, worktreeBusy: busy, timing: timing),
    capacity: AegisCapacity(date: now.addingTimeInterval(-age), cpu: cpu, memory: memory))
}

@Test func storageAdviceScopesProjectBudgetsAndHonorsCapacity() {
  let budget = StorageBudget()
  let targets = ["/repo", "/linked"].map { root in
    StorageItem(
      kind: .cargo(project: .gitDirectory("/repo/.git"), checkout: root), path: root + "/target",
      bytes: 26_000_000_000, latestChange: now, partial: false, timing: nil)
  }
  #expect(budget.warning(targets, free: 50, root: "/other") == nil)
  #expect(budget.warning(targets, free: 15, root: "/other") != nil)
  let warning = budget.warning(targets, free: 50, root: "/linked")
  #expect(plan().advice(system: system(), now: now, storageWarning: warning).0 == .considerAegis)
  #expect(plan(busy: true).advice(system: system(), now: now, storageWarning: warning).0 == .wait)
  #expect(plan(age: 31).advice(system: system(), now: now, storageWarning: warning).0 == .wait)
}

@Test func nextBuildWeighsPowerAndLocalPressure() {
  let ready = plan(jobs: 1)
  #expect(ready.advice(system: system(), now: now).0 == .local)
  #expect(ready.advice(system: system(.serious), now: now).0 == .considerAegis)
  #expect(ready.advice(system: system(pressure: .warning), now: now).0 == .considerAegis)
  #expect(ready.advice(system: system(pressure: nil), now: now).0 == .unknown)
  let low = system(battery: Battery(percent: 20, pluggedIn: false))
  let charging = system(battery: Battery(percent: 20, pluggedIn: true))
  #expect(ready.advice(system: low, now: now).0 == .considerAegis)
  #expect(ready.advice(system: charging, now: now).0 == .local)
  #expect(ready.advice(system: low, now: now.addingTimeInterval(21)).0 == .wait)
}

@Test func capacityAloneNeverMakesABuilderEligible() {
  let missing = BuildPlan(checked: now, limit: nil, history: nil, capacity: plan().capacity)
  let offline = BuildPlan(checked: now, limit: 1, history: plan().history, capacity: nil)
  let untested = BuildPlan(
    checked: now, limit: 1, history: NovaHistory(jobs: 0, worktreeBusy: false, timing: nil),
    capacity: plan().capacity)
  for blocked in [
    missing, offline, untested, plan(jobs: 2), plan(jobs: 1, busy: true), plan(cpu: 75),
    plan(memory: 85), plan(age: 31), plan(age: -60), plan(timingAge: 8 * 86_400),
  ] {
    #expect(blocked.advice(system: system(.critical), now: now).0 == .wait)
    #expect(blocked.remoteBlocker(now: now) != nil)
  }
}

@Test func stardustChecksIdentityAndPartialMetrics() throws {
  let json = """
    {"api_version":"v1","timestamp":"2026-12-11T12:34:56.789Z","data":{
      "hostname":"Aegis.local","os":{"name":"darwin","kernel_arch":"arm64"},
      "cpu":{"logical_cores":10,"usage_percent":25.5},
      "memory":{"used_percent":61,"total_bytes":17179869184},
      "errors":[{"metric":"disk"}]}}
    """
  let capacity = try #require(AegisCapacity.decode(Data(json.utf8)))
  #expect(capacity.cpu == 25.5)
  #expect(capacity.memory == 61)
  for (field, replacement) in [
    ("Aegis.local", "another-host"), ("arm64", "amd64"), ("disk", "cpu"), ("disk", "memory"),
    ("25.5", "101"), ("v1", "v2"),
  ] {
    let invalid = json.replacingOccurrences(of: field, with: replacement)
    #expect(AegisCapacity.decode(Data(invalid.utf8)) == nil)
  }
}

@Test func novaMatchesTheExactCheckoutAndRespectsLiveReservations() throws {
  let fm = FileManager.default
  let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer { try? fm.removeItem(at: folder) }
  // SQLITE_OPEN_NOFOLLOW also rejects the /var symlink in the macOS temp path.
  try fm.createDirectory(at: folder, withIntermediateDirectories: true)
  let resolved = try #require(realpath(folder.path, nil))
  defer { free(resolved) }
  let home = String(cString: resolved)
  let directory = home + "/.nova"
  try fm.createDirectory(atPath: directory, withIntermediateDirectories: true)
  let config = home + "/Library/Application Support/nova"
  try fm.createDirectory(atPath: config, withIntermediateDirectories: true)
  for host in ["other", "aegis"] {
    try "[builders]\n[builders.aegis]\nhost = '\(host)'\nmax_jobs = 2\n"
      .write(toFile: config + "/config.toml", atomically: true, encoding: .utf8)
    #expect(NovaHistory.jobLimit(home: home) == (host == "aegis" ? 2 : nil))
  }
  let path = directory + "/history.db"
  let root = "/projects/atlas"
  #expect(NovaHistory.load(home: home, root: root) == nil)
  #expect(!fm.fileExists(atPath: path))
  var db: OpaquePointer?
  try #require(sqlite3_open(path, &db) == SQLITE_OK)
  defer { sqlite3_close(db) }
  let setup = """
    PRAGMA journal_mode=WAL;
    CREATE TABLE builds(id INTEGER PRIMARY KEY, builder, root, pid, status, platform, exit_code,
      started_ns, total_ns, queue_ns, execution_ns);
    INSERT INTO builds VALUES
      (1,'aegis','/projects/atlas',NULL,'succeeded','darwin/arm64',0,
       1799999900000000000,10500000000,500000000,8000000000),
      (2,'aegis','/other/atlas',NULL,'succeeded','darwin/arm64',0,1,10,1,1),
      (3,'aegis','/other/atlas',42,'running','darwin/arm64',NULL,1,0,0,0),
      (4,'other','/projects/atlas',88,'running','linux/amd64',NULL,1,0,0,0);
    """
  try #require(sqlite3_exec(db, setup, nil, nil, nil) == SQLITE_OK)
  let history = try #require(NovaHistory.load(home: home, root: root))
  #expect(history.jobs == 1)
  #expect(!history.worktreeBusy)
  #expect(history.timing?.total == 10.5)
  #expect(history.timing?.queue == 0.5)
  #expect(history.timing?.execution == 8)
  #expect(NovaHistory.load(home: home, root: "/other/atlas")?.worktreeBusy == true)
  let failed = "UPDATE builds SET root='/projects/atlas',status='failed' WHERE id=2"
  try #require(sqlite3_exec(db, failed, nil, nil, nil) == SQLITE_OK)
  let latest = try #require(NovaHistory.load(home: home, root: root))
  #expect(latest.timing == nil)
  sqlite3_close(db)
  db = nil
  // macOS can keep both sidecars after the last writer closes.
  let before = try fm.contentsOfDirectory(atPath: directory).sorted()
  #expect(NovaHistory.load(home: home, root: root)?.jobs == 1)
  let after = try fm.contentsOfDirectory(atPath: directory).sorted()
  #expect(after == before)
}
