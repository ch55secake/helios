import Foundation

package struct Sample {
  package let pid: Int32
  let parent: Int32
  let start: UInt64
  package let name: String
  let directory: String?
  let ticks: UInt64
  let childTicks: UInt64
  let timestamp: UInt64
  package let footprint: UInt64

  var isBuildTool: Bool {
    switch name {
    case "cargo", ".cargo-wrapped", "rustc", "go", "swift-build", "swiftc", "xcodebuild", "make",
      "gnumake":
      true
    default:
      false
    }
  }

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
  package let root: String?
  package let reason: String
}

package struct Attribution {
  private var roots: [String: String] = [:]
  private var misses: Set<String> = []

  package init() {}

  // One cache per snapshot: a directory can become a worktree between ticks.
  private mutating func worktree(_ path: String) -> String? {
    if let hit = roots[path] { return hit }
    if path == "/" || misses.contains(path) { return nil }
    let marker = path + "/.git"
    var isDirectory: ObjCBool = false
    if FileManager.default.fileExists(atPath: marker, isDirectory: &isDirectory) {
      if isDirectory.boolValue || isGitFile(marker) {
        roots[path] = path
        return path
      }
    }
    let parent = (path as NSString).deletingLastPathComponent
    guard !parent.isEmpty, let root = worktree(parent) else {
      misses.insert(path)
      return nil
    }
    roots[path] = root
    return root
  }

  private func isGitFile(_ path: String) -> Bool {
    guard let attributes = try? FileManager.default.attributesOfItem(atPath: path),
      attributes[.type] as? FileAttributeType == .typeRegular,
      let file = FileHandle(forReadingAtPath: path)
    else { return false }
    defer { try? file.close() }
    return (try? file.read(upToCount: 8)) == Data("gitdir: ".utf8)
  }

  package mutating func resolve(_ sample: Sample, in table: [Int32: Sample]) -> Association {
    var current = sample
    var seen = Set<Int32>()
    while seen.insert(current.pid).inserted {
      if let directory = current.directory, let root = worktree(directory) {
        let reason = current.pid == sample.pid ? "cwd" : "ancestor \(current.pid)"
        return Association(root: root, reason: reason)
      }
      // A shell or editor can launch unrelated work outside its own checkout.
      guard let parent = table[current.parent], parent.start <= current.start,
        parent.isBuildTool
      else { break }
      current = parent
    }
    return Association(
      root: nil, reason: sample.directory == nil ? "cwd unavailable" : "no Git root")
  }
}
