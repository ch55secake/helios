import Foundation

package struct StorageItem: Sendable {
  package enum Kind: Sendable {
    case cargo(project: ProjectID, checkout: String)
    case goBuild, goModules
  }

  package let kind: Kind
  package let path: String
  package let bytes: UInt64
  package let latestChange: Date?
  package let partial: Bool
  package let timing: CargoTiming?

  package var project: ProjectID? {
    if case .cargo(let project, _) = kind { return project }
    return nil
  }

  // Old files alone are not evidence of an abandoned checkout.
  package func reviewCandidate(active: Set<String>?, now: Date) -> Bool {
    guard case .cargo(.gitDirectory, let root) = kind, let active, !active.contains(root),
      !partial, bytes > 0, let latestChange
    else { return false }
    return now.timeIntervalSince(latestChange) >= 30 * 86_400
  }
}

package struct StorageGroup {
  package let project: ProjectID?
  package let items: [StorageItem]
  package let bytes: UInt64

  package static func group(_ items: [StorageItem]) -> [Self] {
    Dictionary(grouping: items, by: \.project).map { project, items in
      Self(
        project: project, items: items.sorted { $0.bytes > $1.bytes },
        bytes: items.reduce(0) { $0 + $1.bytes })
    }.sorted { a, b in
      if a.project == nil || b.project == nil { return a.project != nil }
      if a.bytes != b.bytes { return a.bytes > b.bytes }
      return a.items[0].path < b.items[0].path
    }
  }
}

package struct StorageScan {
  // Only multi-link files need tracking. Cargo frequently hard-links build outputs.
  private struct FileID: Hashable {
    let device: dev_t
    let inode: ino_t

    init(_ info: stat) {
      device = info.st_dev
      inode = info.st_ino
    }
  }
  private var counted: Set<FileID> = []
  private var folderIDs: Set<FileID> = []

  @concurrent
  package static func run(
    roots: Set<String>, home: String = NSHomeDirectory(),
    receive: @MainActor @Sendable (StorageItem) -> Void
  ) async throws {
    var scan = StorageScan()
    var checkouts: Set<GitCheckout> = []
    for path in roots.sorted() {
      try Task.checkCancellation()
      // Match the picker's /var paths to Git's /private/var paths.
      guard let root = GitCheckout.canonical(path) else { continue }
      let checkout =
        GitCheckout.find(at: root)
        ?? GitCheckout(root: root, project: .isolatedCheckout(root))
      if !checkouts.contains(checkout) {
        checkouts.formUnion(try checkout.relatedCheckouts())
      }
    }

    var sources: [(String, StorageItem.Kind)] = [
      (home + "/Library/Caches/go-build", .goBuild),
      (home + "/go/pkg/mod", .goModules),
    ]
    for checkout in checkouts.sorted(by: { $0.root < $1.root }) {
      try Task.checkCancellation()
      let root = checkout.root
      guard metadata(root + "/Cargo.toml", type: S_IFREG) != nil else { continue }
      sources.append((root + "/target", .cargo(project: checkout.project, checkout: root)))
    }
    let folders = sources.filter { path, _ in
      guard let info = metadata(path, type: S_IFDIR) else { return false }
      return scan.folderIDs.insert(FileID(info)).inserted
    }
    for (path, kind) in folders {
      try Task.checkCancellation()
      let item = try scan.measure(path: path, kind: kind)
      try Task.checkCancellation()
      await receive(item)
    }
  }

  private static func metadata(_ path: String, type: mode_t) -> stat? {
    var info = stat()
    guard lstat(path, &info) == 0, info.st_mode & S_IFMT == type else { return nil }
    return info
  }

  private mutating func measure(path: String, kind: StorageItem.Kind) throws -> StorageItem {
    var bytes: UInt64 = 0
    var latestChange: Date?
    var timing: CargoTiming?
    var partial = false

    // A physical walk never follows symlinks, crosses mounts or changes the app's cwd.
    guard let root = strdup(path) else { throw POSIXError(.ENOMEM) }
    defer { free(root) }
    let paths = [root, nil]
    if let tree = fts_open(paths, FTS_PHYSICAL | FTS_XDEV | FTS_NOCHDIR, nil) {
      defer { fts_close(tree) }
      while true {
        try Task.checkCancellation()
        errno = 0
        guard let node = fts_read(tree) else {
          if errno != 0 { partial = true }
          break
        }
        let entry = node.pointee
        switch Int32(entry.fts_info) {
        case FTS_D where entry.fts_level > 0:
          let info = entry.fts_statp.pointee
          if info.st_dev != tree.pointee.fts_dev { partial = true }
          // A nested target gets its own row, including files with just one link.
          if folderIDs.contains(FileID(info)) { fts_set(tree, node, FTS_SKIP) }
        case FTS_F:
          let info = entry.fts_statp.pointee
          let modified = Date(timeIntervalSince1970: Double(info.st_mtimespec.tv_sec))
          if info.st_nlink == 1 || counted.insert(FileID(info)).inserted {
            bytes += UInt64(info.st_blocks) * 512
          }
          // Go also writes trim.txt during housekeeping, even without cache hits.
          if case .goBuild = kind, entry.fts_level == 1 { continue }
          latestChange = max(latestChange ?? modified, modified)
          if case .cargo = kind, entry.fts_level == 2, modified > (timing?.date ?? .distantPast),
            let file = String(validatingCString: entry.fts_path),
            file.hasPrefix(path + "/cargo-timings/cargo-timing"), file.hasSuffix(".html"),
            let report = CargoTiming.read(file, date: modified)
          {
            timing = report
          }
        case FTS_DNR, FTS_ERR, FTS_NS, FTS_DC:
          partial = true
        default:
          break
        }
      }
    } else {
      partial = true
    }
    return StorageItem(
      kind: kind, path: path, bytes: bytes, latestChange: latestChange,
      partial: partial, timing: timing)
  }
}
