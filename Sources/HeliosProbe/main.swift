import Foundation
import HeliosCore

let iterations = CommandLine.arguments.dropFirst().first.flatMap(Int.init) ?? 5
var previous = try Snapshot()
for _ in 0..<max(1, iterations) {
  Thread.sleep(forTimeInterval: 1)
  let start = ContinuousClock.now
  let snapshot = try Snapshot()
  var attribution = Attribution()
  var groups: [String: [(Sample, Double?, String)]] = [:]
  for sample in snapshot.samples.values {
    let association = attribution.resolve(sample, in: snapshot.samples)
    let cpu = sample.cpu(since: previous.samples[sample.pid])
    groups[association.root ?? "Unattributed", default: []].append(
      (sample, cpu, association.reason))
  }
  print(
    "Sampled \(snapshot.samples.count), unreadable/exited \(snapshot.unreadable), missing cwd \(snapshot.missingDirectory), elapsed \(start.duration(to: .now))"
  )
  for root in groups.keys.sorted() {
    let rows = groups[root] ?? []
    let cpu = rows.compactMap { $0.1 }.reduce(0, +)
    let mib = rows.reduce(UInt64(0)) { $0 + $1.0.footprint } / 1_048_576
    let unknown = rows.filter { $0.1 == nil }.count
    print(
      "\(root)  \(String(format: "%.1f", cpu))% CPU (+\(unknown) without baseline)  \(mib) MiB footprint"
    )
    for (sample, percent, reason) in rows.sorted(by: { $0.0.pid < $1.0.pid }) {
      let value = percent.map { String(format: "%.1f%%", $0) } ?? "—"
      print(
        "  \(sample.pid) \(sample.name) \(value) \(sample.footprint / 1_048_576) MiB [\(reason)]")
    }
  }
  previous = snapshot
}
