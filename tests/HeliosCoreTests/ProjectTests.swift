import Foundation
import Testing

@testable import HeliosCore

private func withLinkedCheckout(_ run: (String) throws -> Void) throws {
  let fm = FileManager.default
  let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer { try? fm.removeItem(at: base) }
  let files = [
    "main/.git/worktrees/feature/commondir": "../..\n",
    "main/.git/worktrees/feature/gitdir": "../../../../feature checkout/.git\n",
    "feature checkout/.git": "gitdir: ../main/.git/worktrees/feature\n",
    "feature checkout/src/file": "",
  ]
  for (name, contents) in files {
    let url = base.appendingPathComponent(name)
    try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try contents.write(to: url, atomically: true, encoding: .utf8)
  }
  try run(base.path)
}

private func sample(
  _ pid: Int32, _ directory: String?, _ time: UInt64, ticks: UInt64 = 0, children: UInt64 = 0,
  parent: Int32 = 1
) -> Sample {
  Sample(
    pid: pid, parent: parent, start: 1, name: parent == 1 ? "cargo" : "rustc",
    directory: directory, ticks: ticks, childTicks: children, timestamp: time, footprint: 64)
}

@Test func projectTotalsIncludeEachWorktreeOnce() throws {
  try withLinkedCheckout { base in
    let main = base + "/main"
    let linked = base + "/feature checkout"
    var monitor = Monitor()
    _ = monitor.observe(
      [
        10: sample(10, main, 100), 20: sample(20, linked, 100),
        21: sample(21, nil, 100, parent: 20),
      ], finishedAt: 100)
    let readings = monitor.observe(
      [
        10: sample(10, main, 200, ticks: 50),
        20: sample(20, linked + "/src", 200, ticks: 10, children: 20),
        21: sample(21, nil, 200, ticks: 90, parent: 20),
        30: sample(30, main, 200),
        40: sample(40, nil, 200),
      ], finishedAt: 200)
    let projects = ProjectSummary.group(readings)
    #expect(projects.count == 2)
    let project = try #require(projects.first { $0.id != nil })
    #expect(project.id?.path.hasSuffix("/main") == true)
    #expect(project.worktrees.map(\.root) == [linked, main])
    #expect(project.worktrees.map(\.usage.cpu) == [120, 50])
    #expect(project.usage.cpu == 170)
    #expect(project.usage.estimatedCPU == 20)
    #expect(project.usage.missingBaselines == 1)
    #expect(project.usage.footprint == 256)
    #expect(projects.first { $0.id == nil }?.usage.footprint == 64)
  }
}

@Test func linkedCheckoutIdentifiesInactiveMainWithoutIncludingClonesOrSubmodules() throws {
  try withLinkedCheckout { base in
    let main = base + "/main"
    let clone = base + "/elsewhere/main"
    let submodule = main + "/library"
    let fm = FileManager.default
    for path in [clone + "/.git", submodule, main + "/.git/modules/library"] {
      try fm.createDirectory(atPath: path, withIntermediateDirectories: true)
    }
    try "gitdir: ../.git/modules/library\n".write(
      toFile: submodule + "/.git", atomically: true, encoding: .utf8)
    let linked = base + "/feature checkout"
    var monitor = Monitor()
    let readings = monitor.observe(
      [10: sample(10, linked, 100), 20: sample(20, clone, 100), 30: sample(30, submodule, 100)],
      finishedAt: 100)
    let projects = ProjectSummary.group(readings)
    #expect(projects.count == 3)
    let id = try #require(GitCheckout.find(at: main)?.project)
    #expect(projects.first { $0.id == id }?.worktrees.map(\.root) == [linked])
  }
}

@Test func staleBacklinkIsIsolatedAndRepairDoesNotReplayChildCPU() throws {
  try withLinkedCheckout { base in
    let linked = base + "/feature checkout"
    let admin = base + "/main/.git/worktrees/feature"
    let backlink = admin + "/gitdir"
    try "\(base)/main/.git\n".write(toFile: backlink, atomically: true, encoding: .utf8)
    var monitor = Monitor()
    let initial = monitor.observe([10: sample(10, linked, 100)], finishedAt: 100)
    #expect(initial[10]?.association.checkout?.project == .isolatedCheckout(linked))

    try "\(linked)/.git\n".write(toFile: backlink, atomically: true, encoding: .utf8)
    let repaired = monitor.observe(
      [10: sample(10, linked, 200, children: 80)], finishedAt: 200)
    let id = try #require(GitCheckout.find(at: base + "/main")?.project)
    #expect(repaired[10]?.association.checkout?.project == id)
    #expect(repaired[10]?.recoveredCPU == 0)

    try FileManager.default.removeItem(atPath: admin + "/commondir")
    #expect(GitCheckout.find(at: linked)?.project == .isolatedCheckout(linked))
  }
}
