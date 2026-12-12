package struct Usage {
  package private(set) var cpu = 0.0
  package private(set) var estimatedCPU = 0.0
  package private(set) var missingBaselines = 0
  package private(set) var footprint: UInt64 = 0

  init(_ rows: [Reading]) {
    for row in rows {
      if let live = row.cpu {
        cpu += live
      } else {
        missingBaselines += 1
      }
      estimatedCPU += row.recoveredCPU
      footprint += row.sample.footprint
    }
    cpu += estimatedCPU
  }

  init(worktrees: [WorktreeSummary]) {
    for tree in worktrees {
      // Worktree CPU already includes the estimated portion.
      cpu += tree.usage.cpu
      estimatedCPU += tree.usage.estimatedCPU
      missingBaselines += tree.usage.missingBaselines
      footprint += tree.usage.footprint
    }
  }
}

package struct Workload {
  // A nil leader denotes the catch-all bucket, never a single invocation.
  package let leader: Sample?
  package let label: WorkloadLabel
  package let processes: [Reading]
  package let usage: Usage

  init(leader: Sample?, label: WorkloadLabel, processes: [Reading]) {
    self.leader = leader
    self.label = label
    self.processes = processes.sorted { $0.sample.pid < $1.sample.pid }
    usage = Usage(processes)
  }
}

package struct WorktreeSummary {
  let checkout: GitCheckout?
  package var root: String? { checkout?.root }
  package let workloads: [Workload]
  package let usage: Usage

  package static func group(_ readings: [Int32: Reading]) -> [WorktreeSummary] {
    let worktrees = Dictionary(grouping: readings.values, by: \.association.checkout)
    return worktrees.map { checkout, rows in
      var workloads: [Workload] = []
      var other: [Reading] = []
      let invocations = Dictionary(grouping: rows) { leader(of: $0, in: readings) }
      for (pid, members) in invocations {
        guard let driver = readings[pid]?.sample else { continue }
        let label = WorkloadLabel.identify(driver.name, members: members)
        if label == .other {
          other.append(contentsOf: members)
        } else {
          workloads.append(Workload(leader: driver, label: label, processes: members))
        }
      }
      workloads.sort { ($0.leader?.pid ?? 0) < ($1.leader?.pid ?? 0) }
      if !other.isEmpty {
        workloads.append(Workload(leader: nil, label: .other, processes: other))
      }
      return WorktreeSummary(checkout: checkout, workloads: workloads, usage: Usage(rows))
    }.sorted { ($0.root ?? "Unattributed") < ($1.root ?? "Unattributed") }
  }

  // Only fold known helpers into their actual driver. A shared directory
  // alone never joins two invocations, even for identical executable names.
  private static func leader(of row: Reading, in readings: [Int32: Reading]) -> Int32 {
    var current = row.sample
    var seen = Set<Int32>()
    while let parent = readings[current.parent], parent.sample.start <= current.start,
      parent.association.checkout == row.association.checkout,
      BuildTool(parent.sample.name)?.ownsWorker(current.name) == true,
      seen.insert(current.pid).inserted
    {
      current = parent.sample
    }
    return current.pid
  }
}

package struct ProjectSummary {
  package let id: ProjectID?
  package let worktrees: [WorktreeSummary]
  package let usage: Usage

  package static func group(_ readings: [Int32: Reading]) -> [ProjectSummary] {
    let worktrees = WorktreeSummary.group(readings)
    let projects = Dictionary(grouping: worktrees, by: \.checkout?.project)
    return projects.map { id, trees in
      ProjectSummary(id: id, worktrees: trees, usage: Usage(worktrees: trees))
    }.sorted { ($0.id?.path ?? "Unattributed") < ($1.id?.path ?? "Unattributed") }
  }
}
