import Foundation
import Testing

@testable import HeliosCore

private final class Workspace {
  private let fm = FileManager.default
  let home: String

  init() throws {
    let url = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: url, withIntermediateDirectories: true)
    home = try #require(GitCheckout.canonical(url.path))
  }

  deinit { try? fm.removeItem(atPath: home) }

  @discardableResult
  func write(_ name: String, _ text: String = "file", modified: Date? = nil) throws -> UInt64 {
    let url = URL(filePath: home + "/" + name)
    try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try text.write(to: url, atomically: true, encoding: .utf8)
    if let modified {
      try fm.setAttributes([.modificationDate: modified], ofItemAtPath: url.path)
    }
    var info = stat()
    try #require(lstat(url.path, &info) == 0)
    return UInt64(info.st_blocks) * 512
  }

  @MainActor
  func scan(_ names: String...) async throws -> [StorageItem] {
    var items: [StorageItem] = []
    try await StorageScan.run(roots: Set(names.map { home + "/" + $0 }), home: home) {
      items.append($0)
    }
    return items
  }
}

@MainActor @Test func storageDiscoversLinkedTargetsAndKeepsGoCachesShared() async throws {
  let workspace = try Workspace()
  let main = workspace.home + "/main"
  let linked = workspace.home + "/linked checkout"
  try workspace.write("main/.git/worktrees/feature/commondir", "../..\n")
  try workspace.write("main/.git/worktrees/feature/gitdir", "../../../../linked checkout/.git\n")
  try workspace.write("linked checkout/.git", "gitdir: ../main/.git/worktrees/feature\n")
  try workspace.write("main/Cargo.toml")
  try workspace.write("linked checkout/Cargo.toml")
  let old = Date(timeIntervalSince1970: 1_700_000_000)
  let rust = try workspace.write("main/target/release/app", modified: old)
  let debug = try workspace.write("linked checkout/target/debug/app")
  let build = try workspace.write("Library/Caches/go-build/1f/1f-test-a", modified: old)
  let trim = try workspace.write("Library/Caches/go-build/trim.txt")
  let modules = try workspace.write("go/pkg/mod/example.org/module/file.go", modified: old)

  try FileManager.default.createSymbolicLink(
    atPath: workspace.home + "/alias", withDestinationPath: linked)
  let items = try await workspace.scan("alias")
  let groups = StorageGroup.group(items)
  #expect(items.count == 4)
  #expect(groups.count == 2)
  let project = try #require(groups.first { $0.project == .gitDirectory(main + "/.git") })
  #expect(project.bytes == rust + debug)
  #expect(Set(project.items.map(\.path)) == [main + "/target", linked + "/target"])
  let shared = try #require(groups.first { $0.project == nil })
  #expect(shared.bytes == build + trim + modules)
  #expect(shared.items.allSatisfy { $0.latestChange == old })
  let now = old.addingTimeInterval(30 * 86_400)
  let candidates = items.filter { $0.reviewCandidate(active: [linked], now: now) }
  #expect(candidates.map(\.path) == [main + "/target"])
  let target = try #require(candidates.first)
  #expect(!target.reviewCandidate(active: [main], now: now))
  #expect(!target.reviewCandidate(active: nil, now: now))
  #expect(!target.reviewCandidate(active: [], now: now.addingTimeInterval(-1)))

  let both = try await workspace.scan("main", "linked checkout")
  #expect(both.count == 4)
  try workspace.write("main/.git/worktrees/feature/gitdir", "\(main)/.git\n")
  let stale = try await workspace.scan("main")
  #expect(!stale.contains { $0.path == linked + "/target" })
}

@MainActor @Test func storageSkipsSymlinksAndCountsHardLinkedAllocationsOnce() async throws {
  let workspace = try Workspace()
  let base = workspace.home
  let fm = FileManager.default
  try workspace.write("project/Cargo.toml")
  let old = Date(timeIntervalSince1970: 1_700_000_000)
  let bytes = try workspace.write("project/target/debug/app", modified: old)
  try fm.linkItem(atPath: base + "/project/target/debug/app", toPath: base + "/project/target/app")
  try workspace.write("other/target/large-file", String(repeating: "x", count: 32_768))
  try fm.createSymbolicLink(
    atPath: base + "/project/target/external", withDestinationPath: base + "/other")
  try workspace.write("alias/Cargo.toml")
  try fm.createSymbolicLink(
    atPath: base + "/alias/target", withDestinationPath: base + "/project/target")

  let items = try await workspace.scan("project", "alias", "other")
  #expect(items.count == 1)
  let item = try #require(items.first)
  #expect(item.path == base + "/project/target")
  #expect(item.bytes == bytes)
  #expect(item.latestChange == old)
  #expect(!item.partial)
  #expect(!item.reviewCandidate(active: [], now: old.addingTimeInterval(60 * 86_400)))
}

@MainActor @Test func nestedTargetsAreChargedToTheNearestProject() async throws {
  let workspace = try Workspace()
  try workspace.write("main/Cargo.toml")
  try workspace.write("main/target/tools/Cargo.toml")
  let tool = try workspace.write("main/target/tools/target/release/utility")
  let items = try await workspace.scan("main", "main/target/tools")
  let nested = try #require(items.first { $0.path.hasSuffix("/tools/target") })
  #expect(nested.bytes == tool)
  let parent = try #require(items.first { $0.path == workspace.home + "/main/target" })
  let parentOnly = try await workspace.scan("main")
  #expect(parent.bytes + nested.bytes == parentOnly.first?.bytes)
}

@MainActor @Test func rebuildEvidenceRequiresAllUnitsToBeRebuilt() async throws {
  let workspace = try Workspace()
  try workspace.write("project/Cargo.toml")
  let path = "project/target/cargo-timings/cargo-timing"
  let date = Date(timeIntervalSince1970: 1_700_000_000)
  func report(fresh: Int, time: String) -> String {
    """
    <tr><td>Fresh units:</td><td>\(fresh)</td></tr>
    <tr><td>Dirty units:</td><td>\(12 - fresh)</td></tr>
    <tr><td>Total units:</td><td>12</td></tr>
    <tr><td>Total time:</td><td>\(time)</td></tr>
    """
  }
  try workspace.write(path + ".html", report(fresh: 11, time: "0.1s"))
  try workspace.write(path + "-invalid.html", report(fresh: 0, time: "1e300s"))
  let incremental = try await workspace.scan("project")
  #expect(try #require(incremental.first).timing == nil)
  try workspace.write(
    path + "-a.html", report(fresh: 0, time: "35.0s"), modified: date.addingTimeInterval(-1))
  try workspace.write(path + "-b.html", report(fresh: 0, time: "186.5s (3m 6.5s)"), modified: date)
  let complete = try await workspace.scan("project")
  let timing = try #require(complete.first?.timing)
  #expect(timing.seconds == 186.5)
  #expect(timing.date == date)
}

@MainActor @Test func cancellingStorageStopsBeforeTheNextFolder() async throws {
  let workspace = try Workspace()
  try workspace.write("Library/Caches/go-build/00/output")
  try workspace.write("go/pkg/mod/example.org/module/file.go")
  let task = Task {
    var count = 0
    do {
      try await StorageScan.run(roots: [], home: workspace.home) { _ in
        count += 1
        withUnsafeCurrentTask { $0?.cancel() }
      }
      Issue.record("Expected the scan to stop")
    } catch is CancellationError {
      #expect(count == 1)
    }
  }
  try await task.value
}
