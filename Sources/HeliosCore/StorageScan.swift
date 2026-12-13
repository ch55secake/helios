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
    init(device: dev_t, inode: ino_t) {
      self.device = device
      self.inode = inode
    }
  }
  private var counted: Set<FileID> = []
  private var folderIDs: Set<FileID> = []

  @concurrent
  package static func run(
    roots: Set<String>, home: String = NSHomeDirectory(),
    progress: @MainActor @Sendable (String, Int, Int) -> Void = { _, _, _ in },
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

    var sources: [(String, StorageItem.Kind)] = []
    for checkout in checkouts.sorted(by: { $0.root < $1.root }) {
      try Task.checkCancellation()
      let root = checkout.root
      guard metadata(root + "/Cargo.toml", type: S_IFREG) != nil else { continue }
      sources.append((root + "/target", .cargo(project: checkout.project, checkout: root)))
    }
    sources.append((home + "/Library/Caches/go-build", .goBuild))
    sources.append((home + "/go/pkg/mod", .goModules))
    let folders = sources.filter { path, _ in
      guard let info = metadata(path, type: S_IFDIR) else { return false }
      return scan.folderIDs.insert(FileID(info)).inserted
    }
    for (index, folder) in folders.enumerated() {
      let (path, kind) = folder
      try Task.checkCancellation()
      await progress(path, index + 1, folders.count)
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

    // APFS supplies names, dates, file identities and allocated sizes in one
    // batch. Decode only directory names and potential timing reports.
    var request = attrlist()
    request.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
    request.commonattr =
      UInt32(ATTR_CMN_RETURNED_ATTRS)
      | UInt32(
        ATTR_CMN_NAME | ATTR_CMN_DEVID | ATTR_CMN_OBJTYPE | ATTR_CMN_MODTIME | ATTR_CMN_FILEID)
    request.fileattr = UInt32(ATTR_FILE_LINKCOUNT | ATTR_FILE_ALLOCSIZE)
    let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: 128 * 1024, alignment: 8)
    defer { buffer.deallocate() }
    let device = Self.metadata(path, type: S_IFDIR)?.st_dev
    var pending = [path]
    while let directory = pending.popLast() {
      try Task.checkCancellation()
      let fd = open(directory, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
      guard fd >= 0 else {
        partial = true
        continue
      }
      defer { close(fd) }
      var parent = stat()
      guard fstat(fd, &parent) == 0, parent.st_dev == device else {
        partial = true
        continue
      }
      let timings = directory == path + "/cargo-timings" && kind.isCargo
      while true {
        try Task.checkCancellation()
        let count = getattrlistbulk(fd, &request, buffer.baseAddress, buffer.count, 0)
        if count < 0 {
          partial = true
          break
        }
        if count == 0 { break }
        var offset = 0
        for _ in 0..<count {
          let entry = UnsafeRawBufferPointer(rebasing: buffer[offset...])
          let length = Int(entry.loadUnaligned(as: UInt32.self))
          offset += length
          // Darwin packs fields in attribute order, with 4-byte alignment:
          // length, attribute_set_t, attrreference_t, dev, type, timespec, inode.
          guard length >= 64, length <= entry.count,
            entry.loadUnaligned(fromByteOffset: 4, as: UInt32.self) == request.commonattr,
            entry.loadUnaligned(fromByteOffset: 32, as: dev_t.self) == device
          else {
            partial = true
            continue
          }
          let type = entry.loadUnaligned(fromByteOffset: 36, as: UInt32.self)
          let id = FileID(
            device: parent.st_dev, inode: entry.loadUnaligned(fromByteOffset: 56, as: ino_t.self))
          if type == VREG.rawValue {
            guard length >= 76,
              entry.loadUnaligned(fromByteOffset: 16, as: UInt32.self) == request.fileattr
            else {
              partial = true
              continue
            }
            let links = entry.loadUnaligned(fromByteOffset: 64, as: UInt32.self)
            if links == 1 || counted.insert(id).inserted {
              bytes += entry.loadUnaligned(fromByteOffset: 68, as: UInt64.self)
            }
            if case .goBuild = kind, directory == path { continue }
            let seconds = entry.loadUnaligned(fromByteOffset: 40, as: Int64.self)
            let modified = Date(timeIntervalSince1970: Double(seconds))
            latestChange = max(latestChange ?? modified, modified)
            if timings, modified > (timing?.date ?? .distantPast),
              let name = Self.name(entry, length), name.hasPrefix("cargo-timing"),
              name.hasSuffix(".html"),
              let report = CargoTiming.read(directory + "/" + name, date: modified)
            {
              timing = report
            }
          } else if type == VDIR.rawValue, !folderIDs.contains(id) {
            guard let name = Self.name(entry, length) else {
              partial = true
              continue
            }
            pending.append(directory + "/" + name)
          }
        }
      }
    }
    return StorageItem(
      kind: kind, path: path, bytes: bytes, latestChange: latestChange,
      partial: partial, timing: timing)
  }

  private static func name(_ entry: UnsafeRawBufferPointer, _ length: Int) -> String? {
    let ref = entry.loadUnaligned(fromByteOffset: 24, as: attrreference_t.self)
    let start = 24 + Int(ref.attr_dataoffset)
    let end = start + Int(ref.attr_length)
    guard start >= 64, end > start + 1, end <= length, entry[end - 1] == 0 else { return nil }
    return String(validating: entry[start..<(end - 1)], as: UTF8.self)
  }
}

extension StorageItem.Kind {
  fileprivate var isCargo: Bool {
    if case .cargo = self { return true }
    return false
  }
}
