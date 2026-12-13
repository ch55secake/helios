import Foundation

struct CaelumSession: Sendable {
  let id: String
  let provider: String
  let directory: String
  let checkout: GitCheckout
  let lastActivity: UInt64?
  let pending: Bool
}

enum Caelum {
  // Decode only the fields needed for attribution. Queued prompts, drafts,
  // session titles and message contents never become part of the review.
  private struct Workspace: Decodable {
    struct Session: Decodable {
      struct Scope: Decodable {
        let project: String
        let provider: String
      }
      struct Present: Decodable {}
      let scope: Scope
      let remoteId: String?
      let archived: Bool
      let unbound: Bool?
      let vmLink: Present?
      let nativeHandoff: Present?
      let lastActivity: UInt64?
      let queue: [Present]
      let inbox: [Present]?
      let pendingSubmission: Present?
      let autoResume: Present?
    }
    let version: Int
    let sessions: [Session]
  }

  private static func workspace(home: String) throws -> Workspace {
    let file = home + "/.caelum/workspace-v1.json"
    let data = try localFile(file, limit: 16 * 1024 * 1024)
    let decoder = JSONDecoder()
    decoder.keyDecodingStrategy = .convertFromSnakeCase
    let workspace = try decoder.decode(Workspace.self, from: data)
    guard workspace.version == 1 else { throw CocoaError(.fileReadUnsupportedScheme) }
    return workspace
  }

  // Cleanup protects even unbound, pending and ambiguous sessions.
  static func protects(_ root: String, home: String) throws -> Bool {
    var info = stat()
    if lstat(home + "/.caelum", &info) != 0 { return errno != ENOENT }
    return try workspace(home: home).sessions.contains { row in
      guard !row.archived else { return false }
      let path = GitCheckout.canonical(row.scope.project) ?? row.scope.project
      return path == root || path.hasPrefix(root + "/")
    }
  }

  static func sessions(home: String) throws -> [CaelumSession] {
    let workspace = try workspace(home: home)
    var attribution = Attribution()
    var results: [CaelumSession] = []
    let saved = workspace.sessions.filter { !$0.archived && $0.remoteId != nil }
    // In a partially completed move, two records may claim the same identity.
    let identities = Dictionary(grouping: saved) { [$0.scope.provider, $0.remoteId ?? ""] }
    for records in identities.values {
      try Task.checkCancellation()
      guard records.count == 1, let row = records.first, let id = row.remoteId, !id.isEmpty,
        row.unbound != true, row.vmLink == nil, row.nativeHandoff == nil,
        row.scope.project.hasPrefix("/"), !row.scope.project.utf8.contains(0),
        let path = realpath(row.scope.project, nil)
      else { continue }
      defer { free(path) }
      guard let directory = String(validatingCString: path),
        let checkout = attribution.worktree(directory)
      else { continue }
      let pending =
        !row.queue.isEmpty || row.inbox?.isEmpty == false || row.pendingSubmission != nil
        || row.autoResume != nil
      results.append(
        CaelumSession(
          id: id, provider: row.scope.provider, directory: directory, checkout: checkout,
          lastActivity: row.lastActivity, pending: pending))
    }
    return results
  }
}

// The desktop replaces its snapshot atomically. Inspect and read the same descriptor.
func localFile(_ path: String, limit: Int, privateFile: Bool = false) throws -> Data {
  let fd = open(path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
  guard fd >= 0 else { throw CocoaError(.fileReadNoSuchFile) }
  defer { close(fd) }
  var info = stat()
  guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid(),
    !privateFile || info.st_mode & 0o077 == 0, info.st_size > 0, info.st_size <= limit
  else { throw CocoaError(.fileReadUnknown) }
  let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
  guard let bytes = try handle.read(upToCount: Int(info.st_size)), bytes.count == info.st_size
  else { throw CocoaError(.fileReadCorruptFile) }
  return bytes
}
