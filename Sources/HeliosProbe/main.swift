import Foundation
import HeliosCore
import Synchronization

let arguments = CommandLine.arguments.dropFirst()
let iterations = arguments.compactMap(Int.init).first ?? 5
let visible = arguments.contains("--visible")
let memoryPressure = Mutex(false)
let pressureEvents = DispatchSource.makeMemoryPressureSource(
  eventMask: [.normal, .warning, .critical], queue: .global(qos: .utility))
pressureEvents.setEventHandler {
  let elevated = !pressureEvents.data.intersection([.warning, .critical]).isEmpty
  memoryPressure.withLock { $0 = elevated }
}
pressureEvents.resume()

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
  let groups = Dictionary(grouping: readings.values) { $0.association.root ?? "Unattributed" }
  print(
    "Sampled \(snapshot.samples.count), delay \(interval)s, unreadable/exited \(snapshot.unreadable), missing cwd \(snapshot.missingDirectory), elapsed \(start.duration(to: .now))"
  )
  for root in groups.keys.sorted() {
    let rows = groups[root] ?? []
    let cpu = rows.reduce(0.0) { $0 + ($1.cpu ?? 0) + $1.recoveredCPU }
    let mib = rows.reduce(UInt64(0)) { $0 + $1.sample.footprint } / 1_048_576
    let unknown = rows.filter { $0.cpu == nil }.count
    print(
      "\(root)  \(String(format: "%.1f", cpu))% CPU (+\(unknown) without baseline)  \(mib) MiB footprint"
    )
    for row in rows.sorted(by: { $0.sample.pid < $1.sample.pid }) {
      let sample = row.sample
      let value = row.cpu.map { String(format: "%.1f%%", $0) } ?? "—"
      let recovered =
        row.recoveredCPU > 0
        ? String(format: "; +%.1f%% estimated exited children", row.recoveredCPU) : ""
      print(
        "  \(sample.pid) \(sample.name) \(value) \(sample.footprint / 1_048_576) MiB [\(row.association.reason)\(recovered)]"
      )
    }
  }
}
