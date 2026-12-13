import Foundation
import Testing

@testable import HeliosCore

@Test func cleanupRechecksFilesAndRestrictsDeletionToCompilerSessions() async throws {
  let fm = FileManager.default
  let temp = try #require(GitCheckout.canonical(fm.temporaryDirectory.path))
  let root = temp + "/" + UUID().uuidString
  let target = root + "/target"
  let base = target + "/debug/incremental"
  let crate = base + "/app-02su6a6org8m1"
  let session = crate + "/s-hnn9ndykwp-0mzv39b-7o7zq6jlero56sgm44l5htx0z"
  try fm.createDirectory(atPath: session, withIntermediateDirectories: true)
  defer { try? fm.removeItem(atPath: root) }
  let git = Process()
  git.executableURL = URL(filePath: "/usr/bin/git")
  git.arguments = ["init", "-q", root]
  try git.run()
  git.waitUntilExit()
  try #require(git.terminationStatus == 0)
  try "/target/\n".write(toFile: root + "/.gitignore", atomically: false, encoding: .utf8)
  let graph = session + "/dep-graph.bin"
  for path in [graph, root + "/Cargo.toml", target + "/debug/app", target + "/debug/.cargo-lock"] {
    try (path.hasSuffix("lock") ? "" : "payload").write(
      toFile: path, atomically: false, encoding: .utf8)
  }
  let item = StorageItem(
    kind: .cargo(project: .gitDirectory(root + "/.git"), checkout: root), path: target, bytes: 4096,
    latestChange: .now, partial: false, timing: nil)
  let scope = try #require(CacheScope(item))
  let rule = CacheRule(scopes: [scope], days: 1)
  #expect(CacheRule(scopes: [], days: 1).candidates(items: [item], protected: []).isEmpty)
  #expect(rule.candidates(items: [item], protected: nil).isEmpty)
  #expect(rule.candidates(items: [item], protected: [root]).isEmpty)
  #expect(rule.candidates(items: [item], protected: []) == [scope])
  #expect(throws: CleanupError.recent) { try scope.inventory(days: 1) }
  func age() throws {
    for path in [graph, session, crate, base] {
      try fm.setAttributes(
        [.modificationDate: Date.now.addingTimeInterval(-172800)], ofItemAtPath: path)
    }
  }
  try age()
  let preview = try await scope.preview(days: 1)
  try fm.createSymbolicLink(
    atPath: session + "/query-cache.bin", withDestinationPath: root + "/Cargo.toml")
  try age()
  await #expect(throws: CleanupError.unsafe) { try await scope.clean(preview) }
  #expect(fm.fileExists(atPath: graph))
  try fm.removeItem(atPath: session + "/query-cache.bin")
  try age()
  await #expect(throws: CleanupError.changed) { try await scope.clean(preview) }
  let updated = try await scope.preview(days: 1)
  try await scope.clean(updated)
  #expect(!fm.fileExists(atPath: session))
  #expect(fm.fileExists(atPath: root + "/Cargo.toml"))
  #expect(fm.fileExists(atPath: target + "/debug/app"))
  try fm.moveItem(atPath: root, toPath: root + ".old")
  defer { try? fm.removeItem(atPath: root + ".old") }
  try fm.createDirectory(atPath: root, withIntermediateDirectories: false)
  #expect(rule.candidates(items: [item], protected: []).isEmpty)
}
