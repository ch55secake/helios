import Foundation

package struct Sample {
  package let pid: Int32
  let parent: Int32
  package let start: UInt64
  package let name: String
  let directory: String?
  let ticks: UInt64
  let childTicks: UInt64
  let timestamp: UInt64
  package let footprint: UInt64
  var processGroup: Int32 = 0
  var startedMS: UInt64 = 0

  var isBuildTool: Bool { BuildTool(name) != nil }

  func delta(since previous: Sample?, after boundary: UInt64?) -> (ticks: UInt64, elapsed: UInt64)?
  {
    if let previous, pid == previous.pid, start == previous.start {
      guard ticks >= previous.ticks, timestamp > previous.timestamp else { return nil }
      return (ticks - previous.ticks, timestamp - previous.timestamp)
    }
    // A process born entirely within this interval had zero ticks at its start.
    guard let boundary, start > boundary, timestamp >= start else { return nil }
    return (ticks, timestamp - boundary)
  }
}

package struct Association {
  let checkout: GitCheckout?
  package var root: String? { checkout?.root }
  package let reason: String
}

package struct Attribution {
  private var roots: [String: GitCheckout] = [:]
  private var misses: Set<String> = []

  package init() {}

  // One cache per snapshot: a directory can become a worktree between ticks.
  mutating func worktree(_ path: String) -> GitCheckout? {
    if let hit = roots[path] { return hit }
    if path == "/" || misses.contains(path) { return nil }
    if let checkout = GitCheckout.find(at: path) {
      roots[path] = checkout
      return checkout
    }
    let parent = (path as NSString).deletingLastPathComponent
    guard !parent.isEmpty, let root = worktree(parent) else {
      misses.insert(path)
      return nil
    }
    roots[path] = root
    return root
  }

  package mutating func resolve(_ sample: Sample, in table: [Int32: Sample]) -> Association {
    var current = sample
    var seen = Set<Int32>()
    while seen.insert(current.pid).inserted {
      if let directory = current.directory, let checkout = worktree(directory) {
        let reason = current.pid == sample.pid ? "cwd" : "ancestor \(current.pid)"
        return Association(checkout: checkout, reason: reason)
      }
      // A shell or editor can launch unrelated work outside its own checkout.
      guard let parent = table[current.parent], parent.start <= current.start,
        parent.isBuildTool
      else { break }
      current = parent
    }
    return Association(
      checkout: nil, reason: sample.directory == nil ? "cwd unavailable" : "no Git root")
  }
}
