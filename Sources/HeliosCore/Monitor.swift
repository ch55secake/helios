import Darwin

package struct Reading {
  package let sample: Sample
  package let association: Association
  let delta: (ticks: UInt64, elapsed: UInt64)?
  package fileprivate(set) var recoveredCPU: Double = 0

  package var cpu: Double? {
    delta.map { 100 * Double($0.ticks) / Double($0.elapsed) }
  }
}

package struct Activity {
  package let building: Bool
  package let developing: Bool

  package func interval(visible: Bool, pressure: Bool) -> Double {
    if building || pressure { return 0.5 }
    if visible { return 1 }
    return developing ? 2 : 5
  }
}

package struct Monitor {
  private var previous: [Int32: Sample] = [:]
  private var boundary: UInt64?
  private var accounted: [Int32: (checkout: GitCheckout, ticks: UInt64)] = [:]
  private var recentBuildWork = false
  package private(set) var activity = Activity(building: false, developing: false)

  package init() {}

  package mutating func observe(_ snapshot: Snapshot) -> [Int32: Reading] {
    observe(snapshot.samples, finishedAt: snapshot.finishedAt)
  }

  mutating func observe(_ samples: [Int32: Sample], finishedAt: UInt64) -> [Int32: Reading] {
    var attribution = Attribution()
    var readings: [Int32: Reading] = [:]
    var trees: [Int32: [Int32]] = [:]
    let hasTools = samples.values.contains(where: \.isBuildTool)
    var buildWork = false
    var developing = false
    for sample in samples.values {
      let association = attribution.resolve(sample, in: samples)
      let prior = previous[sample.pid]
      let delta = sample.delta(since: prior, after: boundary)
      let reading = Reading(sample: sample, association: association, delta: delta)
      readings[sample.pid] = reading
      let started = prior?.start != sample.start
      let busy = (reading.cpu ?? 0) >= 1
      if association.root != nil, sample.pid != getpid(), busy || (boundary != nil && started) {
        developing = true
      }
      if hasTools, let driver = outerBuild(sample, in: samples) {
        trees[driver, default: []].append(sample.pid)
        if sample.isBuildTool && (started || busy || prior?.childTicks != sample.childTicks) {
          buildWork = true
        }
      }
    }

    var next: [Int32: (checkout: GitCheckout, ticks: UInt64)] = [:]
    builds: for (driver, members) in trees {
      guard let build = readings[driver], let checkout = build.association.checkout else {
        continue
      }
      let continuing = previous[driver]?.start == build.sample.start
      var total: UInt64 = 0
      var live: UInt64 = 0
      for pid in members {
        guard let row = readings[pid], row.association.checkout == checkout else { continue builds }
        // An outer driver eventually inherits the whole subtree, including
        // grandchildren. Count each live process and its reaped children once.
        total += row.sample.ticks + row.sample.childTicks
        if continuing {
          guard let delta = row.delta else { continue builds }
          live += delta.ticks
        }
      }
      if !continuing {
        next[driver] = (checkout, total)
        continue
      }
      // Don't restart recovery mid-build after a conflicting worktree or a
      // missing baseline. A delayed reap could otherwise replay observed CPU.
      guard let prior = accounted[driver], prior.checkout == checkout,
        let interval = build.delta?.elapsed
      else { continue }
      // Hold the high-water mark across the gap between child exit and wait().
      let alreadyCounted = prior.ticks + live
      next[driver] = (checkout, max(total, alreadyCounted))
      if total > alreadyCounted {
        readings[driver]?.recoveredCPU = 100 * Double(total - alreadyCounted) / Double(interval)
      }
    }
    // Bridge one quiet tick between jobs, then let sleeping launchers such
    // as `make run` fall back to the normal development/idle cadence.
    let building = buildWork || (hasTools && recentBuildWork)
    activity = Activity(building: building, developing: developing)
    recentBuildWork = buildWork
    previous = samples
    boundary = finishedAt
    accounted = next
    return readings
  }

  private func outerBuild(_ sample: Sample, in samples: [Int32: Sample]) -> Int32? {
    var current = sample
    var driver: Int32?
    var seen = Set<Int32>()
    while seen.insert(current.pid).inserted {
      if current.isBuildTool { driver = current.pid }
      guard let parent = samples[current.parent], parent.start <= current.start else { break }
      current = parent
    }
    return driver
  }
}
