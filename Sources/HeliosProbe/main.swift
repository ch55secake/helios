import Foundation
import HeliosCore
import Synchronization

let arguments = CommandLine.arguments.dropFirst()
let iterations = arguments.compactMap(Int.init).first ?? 5
let visible = arguments.contains("--visible")
let showProcesses = arguments.contains("--processes")
let memoryPressure = Mutex(false)
let pressureEvents = DispatchSource.makeMemoryPressureSource(
  eventMask: [.normal, .warning, .critical], queue: .global(qos: .utility))
pressureEvents.setEventHandler {
  let elevated = !pressureEvents.data.intersection([.warning, .critical]).isEmpty
  memoryPressure.withLock { $0 = elevated }
}
pressureEvents.resume()

func describe(_ usage: Usage) -> String {
  let cpu = String(format: "%.1f%% CPU", usage.cpu)
  let estimate =
    usage.estimatedCPU > 0
    ? String(format: " (includes %.1f%% estimated)", usage.estimatedCPU) : ""
  let missing = usage.missingBaselines > 0 ? " (+\(usage.missingBaselines) without baseline)" : ""
  return "\(cpu)\(estimate)\(missing)  \(usage.footprint / 1_048_576) MiB footprint"
}

var monitor = Monitor()
_ = monitor.observe(try Snapshot())
for _ in 0..<max(1, iterations) {
  let thermal = ProcessInfo.processInfo.thermalState
  let elevated = memoryPressure.withLock { $0 } || thermal == .serious || thermal == .critical
  let interval = monitor.activity.interval(visible: visible, pressure: elevated)
  Thread.sleep(forTimeInterval: interval)
  let start = ContinuousClock.now
  let snapshot = try Snapshot()
  let readings = monitor.observe(snapshot)
  let groups = WorktreeSummary.group(readings)
  print(
    "Sampled \(snapshot.samples.count), delay \(interval)s, unreadable/exited \(snapshot.unreadable), missing cwd \(snapshot.missingDirectory), elapsed \(start.duration(to: .now))"
  )
  for group in groups {
    print("\(group.root ?? "Unattributed")  \(describe(group.usage))")
    for workload in group.workloads {
      let count = workload.processes.count
      let driver = workload.leader.map { " [\($0.pid)]" } ?? ""
      let title = workload.label.title + driver
      let size = "\(count) \(count == 1 ? "process" : "processes")"
      print("  \(title) · \(size)  \(describe(workload.usage))")
      guard showProcesses else { continue }
      for row in workload.processes {
        let sample = row.sample
        let value = row.cpu.map { String(format: "%.1f%%", $0) } ?? "—"
        let recovered =
          row.recoveredCPU > 0
          ? String(format: "; +%.1f%% estimated exited children", row.recoveredCPU) : ""
        print(
          "    \(sample.pid) \(sample.name) \(value) \(sample.footprint / 1_048_576) MiB [\(row.association.reason)\(recovered)]"
        )
      }
    }
  }
}
