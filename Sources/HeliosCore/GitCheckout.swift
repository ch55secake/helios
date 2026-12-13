import Foundation

package enum ProjectID: Hashable {
  case gitDirectory(String)
  case isolatedCheckout(String)

  package var path: String {
    switch self {
    case .gitDirectory(let directory):
      return directory.hasSuffix("/.git") ? String(directory.dropLast(5)) : directory
    case .isolatedCheckout(let root):
      return root
    }
  }
}

struct GitCheckout: Hashable {
  let root: String
  let project: ProjectID

  // Only the on-demand storage review needs checkouts without live processes.
  func relatedCheckouts() throws -> Set<Self> {
    var result: Set<Self> = [self]
    guard case .gitDirectory(let directory) = project else { return result }
    if let main = Self.find(at: project.path), main.project == project {
      result.insert(main)
    }
    let worktrees = directory + "/worktrees"
    guard Self.canonical(worktrees) == worktrees,
      let entries = try? FileManager.default.contentsOfDirectory(atPath: worktrees)
    else { return result }
    for entry in entries {
      try Task.checkCancellation()
      let admin = worktrees + "/" + entry
      guard Self.canonical(admin) == admin,
        let link = Self.metadata(admin + "/gitdir"),
        let marker = Self.canonical(link, relativeTo: admin), marker.hasSuffix("/.git"),
        let checkout = Self.find(at: String(marker.dropLast(5))), checkout.project == project
      else { continue }
      result.insert(checkout)
    }
    return result
  }

  static func find(at root: String) -> GitCheckout? {
    let marker = root + "/.git"
    var directory: ObjCBool = false
    guard FileManager.default.fileExists(atPath: marker, isDirectory: &directory) else {
      return nil
    }
    let isolated = GitCheckout(root: root, project: .isolatedCheckout(root))
    if directory.boolValue {
      guard let path = canonical(marker) else { return isolated }
      return GitCheckout(root: root, project: .gitDirectory(path))
    }

    let prefix = "gitdir: "
    guard let line = metadata(marker), line.hasPrefix(prefix) else { return nil }
    guard let admin = directoryPath(String(line.dropFirst(prefix.count)), relativeTo: root) else {
      return isolated
    }
    let commonFile = admin + "/commondir"
    if !FileManager.default.fileExists(atPath: commonFile) {
      if FileManager.default.fileExists(atPath: admin + "/gitdir") { return isolated }
      // Submodules and --separate-git-dir also use a .git file. Their own
      // Git directory is independent of any enclosing repository.
      return GitCheckout(root: root, project: .gitDirectory(admin))
    }

    // A copied or stale .git file must not charge another checkout's project.
    guard let backLink = metadata(admin + "/gitdir"),
      let target = canonical(backLink, relativeTo: admin), target == canonical(marker),
      let shared = metadata(commonFile), let common = directoryPath(shared, relativeTo: admin)
    else { return isolated }
    return GitCheckout(root: root, project: .gitDirectory(common))
  }

  static func canonical(_ path: String, relativeTo base: String = "") -> String? {
    guard !path.isEmpty else { return nil }
    let absolute = path.hasPrefix("/") ? path : base + "/" + path
    guard let resolved = realpath(absolute, nil) else { return nil }
    defer { free(resolved) }
    return String(validatingCString: resolved)
  }

  private static func directoryPath(_ path: String, relativeTo base: String) -> String? {
    var directory: ObjCBool = false
    guard let resolved = canonical(path, relativeTo: base),
      FileManager.default.fileExists(atPath: resolved, isDirectory: &directory), directory.boolValue
    else { return nil }
    return resolved
  }

  // Read only a single bounded path record, never a pipe or a symlink.
  private static func metadata(_ path: String) -> String? {
    let fd = open(path, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
    guard fd >= 0 else { return nil }
    defer { close(fd) }
    var info = stat()
    let limit = Int(PATH_MAX) + 16
    guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
      info.st_size > 0, info.st_size <= limit
    else { return nil }
    var bytes = [UInt8](repeating: 0, count: Int(info.st_size))
    guard read(fd, &bytes, Int(info.st_size)) == bytes.count else { return nil }
    if bytes.last == 10 { bytes.removeLast() }
    if bytes.last == 13 { bytes.removeLast() }
    guard !bytes.contains(0), !bytes.contains(10) else { return nil }
    return String(bytes: bytes, encoding: .utf8)
  }
}
