import Foundation
import Testing

@testable import HeliosCore

private func process(
  _ pid: Int32, _ start: UInt64, parent: Int32 = 0, cwd: String? = nil,
  ticks: UInt64 = 0, time: UInt64 = 1
) -> Sample {
  Sample(
    pid: pid, parent: parent, start: start, name: pid == 1 ? "zsh" : "cargo", directory: cwd,
    ticks: ticks, childTicks: 0, timestamp: time, footprint: 0)
}

@Test func cpuUsesIdentityAndOneCoreScale() {
  let initial = process(5, 1)
  var monitor = Monitor()
  _ = monitor.observe([5: initial], finishedAt: 1)
  let next = monitor.observe([5: process(5, 1, ticks: 30, time: 11)], finishedAt: 11)
  #expect(next[5]?.cpu == 300)
  let reused = monitor.observe([5: process(5, 2, ticks: 30, time: 21)], finishedAt: 21)
  #expect(reused[5]?.cpu == nil)
  #expect(initial.delta(since: initial, after: 1) == nil)
}

@Test func linkedWorktreeAndReusedParent() throws {
  let fm = FileManager.default
  let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer { try? fm.removeItem(at: root) }
  try fm.createDirectory(at: root.appendingPathComponent(".git"), withIntermediateDirectories: true)
  let linked = root.appendingPathComponent("linked")
  try fm.createDirectory(at: linked, withIntermediateDirectories: true)
  try "gitdir: ../.git/worktrees/linked\n".write(
    to: linked.appendingPathComponent(".git"), atomically: true, encoding: .utf8)
  var resolver = Attribution()
  let parent = process(1, 3, cwd: root.path)
  let child = process(2, 4, parent: 1, cwd: linked.path)
  let table: [Int32: Sample] = [1: parent, 2: child]
  #expect(resolver.resolve(parent, in: table).root == root.path)
  #expect(resolver.resolve(process(4, 5, parent: 1), in: table).root == nil)
  #expect(resolver.resolve(child, in: table).root == linked.path)
  #expect(resolver.resolve(process(3, 5, parent: 2), in: table).root == linked.path)
  #expect(resolver.resolve(process(3, 1, parent: 2), in: table).root == nil)
}
