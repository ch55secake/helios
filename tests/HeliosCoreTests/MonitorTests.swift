import Foundation
import Testing

@testable import HeliosCore

// Synthetic Mach ticks: each frame spans 100 ticks so one tick is 1% CPU.
private func frame(
  _ time: UInt64, root: String, children: UInt64, driverStart: UInt64 = 1,
  compiler: UInt64? = nil, nested: UInt64 = 0, compilerRoot: String? = nil
) -> [Int32: Sample] {
  var samples: [Int32: Sample] = [
    10: Sample(
      pid: 10, parent: 1, start: driverStart, name: "cargo", directory: root, ticks: time / 10,
      childTicks: children, timestamp: time, footprint: 0)
  ]
  if let compiler {
    samples[11] = Sample(
      pid: 11, parent: 10, start: 110, name: "rustc", directory: compilerRoot,
      ticks: compiler, childTicks: nested, timestamp: time, footprint: 0)
  }
  return samples
}

private func withCheckout(_ run: (String) throws -> Void) throws {
  let fm = FileManager.default
  let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer { try? fm.removeItem(at: root) }
  try fm.createDirectory(at: root.appendingPathComponent(".git"), withIntermediateDirectories: true)
  try run(root.path)
}

@Test func liveCompilerAndNestedReapsAreCreditedOnlyOnce() throws {
  try withCheckout { root in
    var monitor = Monitor()
    _ = monitor.observe(frame(100, root: root, children: 40), finishedAt: 100)
    let live = monitor.observe(
      frame(200, root: root, children: 60, compiler: 80, nested: 10), finishedAt: 200)
    #expect(live[10]?.cpu == 10)
    #expect(live[11]?.cpu == 80)
    #expect(live[11]?.recoveredCPU == 0)
    #expect(live[10]?.recoveredCPU == 30)
    let group = try #require(WorktreeSummary.group(live).first)
    #expect(group.workloads.count == 1)
    #expect(group.workloads.first?.usage.estimatedCPU == 30)
    #expect(group.workloads.first?.usage.cpu == 120)
    #expect(group.usage.cpu == 120)

    // rustc has disappeared, but Cargo hasn't collected its counters yet.
    let gap = monitor.observe(frame(300, root: root, children: 60), finishedAt: 300)
    #expect(gap[10]?.recoveredCPU == 0)
    // Cargo reaps 115 ticks. We've already reported 80 live and 10 nested.
    let reaped = monitor.observe(frame(400, root: root, children: 175), finishedAt: 400)
    #expect(reaped[10]?.recoveredCPU == 25)
    let stable = monitor.observe(frame(500, root: root, children: 175), finishedAt: 500)
    #expect(stable[10]?.recoveredCPU == 0)
  }
}

@Test func conflictingWorktreeAndReusedDriverDoNotInheritCredit() throws {
  try withCheckout { root in
    try withCheckout { other in
      var monitor = Monitor()
      _ = monitor.observe(frame(100, root: root, children: 0), finishedAt: 100)
      let mixed = monitor.observe(
        frame(200, root: root, children: 30, compiler: 80, compilerRoot: other), finishedAt: 200)
      #expect(mixed[11]?.association.root == other)
      #expect(mixed[10]?.recoveredCPU == 0)
      let later = monitor.observe(frame(300, root: root, children: 130), finishedAt: 300)
      #expect(later[10]?.recoveredCPU == 0)
      let reused = monitor.observe(
        frame(400, root: root, children: 500, driverStart: 350), finishedAt: 400)
      #expect(reused[10]?.recoveredCPU == 0)
      let next = monitor.observe(
        frame(500, root: root, children: 530, driverStart: 350), finishedAt: 500)
      #expect(next[10]?.recoveredCPU == 30)
    }
  }
}

@Test func cadenceRespondsToActivityAndPressure() throws {
  try withCheckout { root in
    var monitor = Monitor()
    _ = monitor.observe([:], finishedAt: 100)
    #expect(monitor.activity.interval(visible: false, pressure: false) == 5)
    #expect(monitor.activity.interval(visible: true, pressure: false) == 1)
    #expect(monitor.activity.interval(visible: false, pressure: true) == 0.5)
    let editor = Sample(
      pid: 100, parent: 1, start: 120, name: "editor", directory: root, ticks: 15,
      childTicks: 0, timestamp: 200, footprint: 0)
    _ = monitor.observe([100: editor], finishedAt: 200)
    #expect(monitor.activity.interval(visible: false, pressure: false) == 2)
    _ = monitor.observe(frame(300, root: root, children: 0), finishedAt: 300)
    #expect(monitor.activity.interval(visible: true, pressure: false) == 0.5)
    for time in [400, 500] {
      let launcher = Sample(
        pid: 10, parent: 1, start: 1, name: "cargo", directory: root, ticks: 30,
        childTicks: 0, timestamp: UInt64(time), footprint: 0)
      _ = monitor.observe([10: launcher], finishedAt: UInt64(time))
    }
    #expect(monitor.activity.interval(visible: false, pressure: false) == 5)
    _ = monitor.observe(frame(600, root: root, children: 80), finishedAt: 600)
    #expect(monitor.activity.interval(visible: false, pressure: false) == 0.5)
  }
}
