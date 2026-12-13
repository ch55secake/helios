import Foundation

// Authorizations belong to one checkout, not every future occupant of its path.
package struct CacheScope: Codable, Hashable, Sendable {
  package let root: String
  let git: String
  let device: dev_t
  let inode: ino_t

  package init?(_ item: StorageItem) {
    guard case .cargo(.gitDirectory(let git), let root) = item.kind,
      item.path == root + "/target", !item.partial,
      let info = try? Self.info(root, S_IFDIR)
    else { return nil }
    self.root = root
    self.git = git
    device = info.st_dev
    inode = info.st_ino
  }

  private static func info(_ path: String, _ type: mode_t) throws -> stat {
    var s = stat()
    guard lstat(path, &s) == 0, s.st_uid == getuid(), s.st_mode & S_IFMT == type
    else { throw CleanupError.unsafe }
    return s
  }

  private func output(_ executable: String, _ arguments: [String]) throws -> Data {
    let task = Process()
    task.executableURL = URL(filePath: executable)
    task.arguments = arguments
    task.environment = ["PATH": "/usr/bin:/usr/sbin:/bin", "GIT_OPTIONAL_LOCKS": "0"]
    let pipe = Pipe()
    task.standardOutput = pipe
    task.standardError = FileHandle.nullDevice
    try task.run()
    let data = try pipe.fileHandleForReading.readToEnd() ?? Data()
    task.waitUntilExit()
    guard task.terminationStatus == 0 else { throw CleanupError.unsafe }
    return data
  }

  private func verify() throws {
    let s = try Self.info(root, S_IFDIR)
    guard s.st_dev == device, s.st_ino == inode, GitCheckout.canonical(root) == root,
      GitCheckout.find(at: root)?.project == .gitDirectory(git),
      try Self.info(root + "/Cargo.toml", S_IFREG).st_dev == device
    else { throw CleanupError.unsafe }
    let gitArgs = ["-c", "core.fsmonitor=false", "-C", root]
    guard try output("/usr/bin/git", gitArgs + ["ls-files", "--", "target"]).isEmpty else {
      throw CleanupError.unsafe
    }
    _ = try output("/usr/bin/git", gitArgs + ["check-ignore", "-q", "target/"])
    guard try !Caelum.protects(root, home: NSHomeDirectory()) else { throw CleanupError.busy }
    let snapshot = try Snapshot()
    guard
      !snapshot.samples.values.contains(where: {
        $0.directory == root || $0.directory?.hasPrefix(root + "/") == true
          || ($0.directory == nil && ["rustc", "cargo", "nova"].contains($0.name))
      })
    else { throw CleanupError.busy }
    let files = try output("/usr/sbin/lsof", ["-nP", "-u", String(getuid()), "-F0n"])
    let prefix = Array(("n" + root + "/").utf8)
    guard !files.isEmpty,
      !files.split(separator: 0).contains(where: {
        $0.starts(with: prefix) || $0.elementsEqual(prefix.dropLast())
      })
    else { throw CleanupError.busy }
  }

  // Serialize with Cargo. Keep descriptors open from inventory through removal.
  private func locked<T>(_ body: () throws -> T) throws -> T {
    let debug = root + "/target/debug"
    var locks = [Int32]()
    defer { for fd in locks { close(fd) } }
    for name in [".cargo-lock", ".cargo-build-lock", ".cargo-artifact-lock"] {
      let path = debug + "/" + name
      if name != ".cargo-lock", access(path, F_OK) != 0, errno == ENOENT { continue }
      let fd = open(path, O_RDWR | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW_ANY)
      guard fd >= 0 else { throw CleanupError.unsafe }
      locks.append(fd)
      var s = stat()
      guard fstat(fd, &s) == 0, s.st_mode & S_IFMT == S_IFREG, s.st_size == 0,
        s.st_uid == getuid(), s.st_dev == device, flock(fd, LOCK_EX | LOCK_NB) == 0
      else { throw CleanupError.busy }
    }
    return try body()
  }

  @concurrent
  package func preview(days: Int) async throws -> CachePreview {
    try verify()
    return try locked { try inventory(days: days) }
  }

  @concurrent
  package func clean(_ preview: CachePreview) async throws {
    guard preview.scope == self else { throw CleanupError.unsafe }
    try verify()
    try locked {
      guard try inventory(days: preview.days) == preview else { throw CleanupError.changed }
      try Task.checkCancellation()
      for session in preview.sessions {
        try Task.checkCancellation()
        try session.remove()
      }
    }
  }

  func inventory(days: Int) throws -> CachePreview {
    guard days >= 1 && days <= 365 else { throw CleanupError.unsafe }
    let cutoff = Int(Date.now.timeIntervalSince1970) - days * 86400
    let base = root + "/target/debug/incremental"
    var sessions = [CacheSession]()
    var bytes: UInt64 = 0
    var counted = Set<ino_t>()
    func contents(_ path: String) throws -> [String] {
      let info = try Self.info(path, S_IFDIR)
      guard info.st_dev == device, GitCheckout.canonical(path) == path else {
        throw CleanupError.unsafe
      }
      guard info.st_mtimespec.tv_sec < cutoff else { throw CleanupError.recent }
      return try FileManager.default.contentsOfDirectory(atPath: path).sorted()
    }
    for crate in try contents(base) {
      try Task.checkCancellation()
      guard crate.wholeMatch(of: /[a-zA-Z0-9_]+-[a-z0-9]{13}/) != nil else {
        throw CleanupError.unsafe
      }
      let parent = base + "/" + crate
      for name in try contents(parent) {
        let path = parent + "/" + name
        if name.wholeMatch(of: /s-[a-z0-9]+-[a-z0-9]+\.lock/) != nil {
          guard try Self.info(path, S_IFREG).st_size == 0 else { throw CleanupError.unsafe }
          continue
        }
        guard name.wholeMatch(of: /s-[a-z0-9]+-[a-z0-9]+-[a-z0-9]{25}/) != nil else {
          throw CleanupError.unsafe
        }
        let names = try contents(path)
        guard names.contains("dep-graph.bin") else { throw CleanupError.unsafe }
        var files = [CacheSession.File]()
        for file in names {
          guard
            [
              "dep-graph.bin", "query-cache.bin", "work-products.bin", "metadata.rmeta",
              "thin-lto-past-keys.bin",
            ].contains(file)
              || file.wholeMatch(of: /[a-z0-9]{25}\.(o|pre-lto\.bc)/) != nil
          else { throw CleanupError.unsafe }
          let s = try Self.info(path + "/" + file, S_IFREG)
          guard s.st_dev == device, s.st_mtimespec.tv_sec < cutoff else {
            throw CleanupError.recent
          }
          if counted.insert(s.st_ino).inserted { bytes += UInt64(s.st_blocks) * 512 }
          files.append(
            .init(
              name: file, inode: s.st_ino, seconds: s.st_mtimespec.tv_sec,
              nanos: s.st_mtimespec.tv_nsec))
        }
        sessions.append(
          CacheSession(
            path: path, device: device, inode: try Self.info(path, S_IFDIR).st_ino, files: files))
      }
    }
    guard bytes > 0 else { throw CleanupError.unsafe }
    return CachePreview(scope: self, days: days, bytes: bytes, sessions: sessions)
  }
}

package enum CleanupError: String, Error {
  case unsafe = "Unverified cache"
  case recent = "Recently modified"
  case busy = "In use or linked session"
  case changed = "Cache changed"
}

package struct CachePreview: Sendable, Equatable {
  package let scope: CacheScope
  package let days: Int
  package let bytes: UInt64
  fileprivate let sessions: [CacheSession]
}

private struct CacheSession: Sendable, Equatable {
  struct File: Sendable, Equatable {
    let name: String
    let inode: ino_t
    let seconds: Int
    let nanos: Int
  }
  let path: String
  let device: dev_t
  let inode: ino_t
  let files: [File]

  // Never recursively remove a directory. Unknown entries survive a race.
  func remove() throws {
    let url = URL(filePath: path)
    let parent = open(
      url.deletingLastPathComponent().path, O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
    guard parent >= 0 else { throw CleanupError.changed }
    defer { close(parent) }
    let fd = openat(parent, url.lastPathComponent, O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
    guard fd >= 0 else { throw CleanupError.changed }
    defer { close(fd) }
    var s = stat()
    guard fstat(fd, &s) == 0, s.st_dev == device, s.st_ino == inode else {
      throw CleanupError.changed
    }
    for file in files {
      guard fstatat(fd, file.name, &s, AT_SYMLINK_NOFOLLOW) == 0, s.st_ino == file.inode,
        s.st_mtimespec.tv_sec == file.seconds, s.st_mtimespec.tv_nsec == file.nanos,
        unlinkat(fd, file.name, 0) == 0
      else { throw CleanupError.changed }
    }
    guard unlinkat(parent, url.lastPathComponent, AT_REMOVEDIR) == 0 else {
      throw CleanupError.changed
    }
  }
}
