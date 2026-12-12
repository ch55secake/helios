import Foundation
import SQLite3

struct NovaHistory: Sendable {
  let jobs: Int
  let worktreeBusy: Bool
  let timing: NovaTiming?

  // Accept only the literal registration written by `nova builders add aegis`.
  // History can outlive a registration, and telemetry alone can't enrol a host.
  static func jobLimit(home: String) -> Int? {
    let path = home + "/Library/Application Support/nova/config.toml"
    let fd = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
    guard fd >= 0 else { return nil }
    defer { close(fd) }
    var info = stat()
    guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
      info.st_size > 0, info.st_size <= 65_536
    else { return nil }
    var bytes = [UInt8](repeating: 0, count: Int(info.st_size))
    guard read(fd, &bytes, bytes.count) == bytes.count,
      let config = String(bytes: bytes, encoding: .utf8)
    else { return nil }
    let lines = config.split(whereSeparator: \.isNewline).map {
      $0.trimmingCharacters(in: .whitespaces)
    }
    guard let start = lines.firstIndex(of: "[builders.aegis]"),
      start == lines.lastIndex(of: "[builders.aegis]")
    else { return nil }
    let fields = lines.dropFirst(start + 1).prefix { !$0.hasPrefix("[") }
    guard fields.count == 2,
      fields.contains("host = 'aegis'") || fields.contains("host = \"aegis\""),
      let jobs = fields.first(where: { $0.hasPrefix("max_jobs = ") }),
      let limit = Int(jobs.dropFirst("max_jobs = ".count)), limit > 0
    else { return nil }
    return limit
  }

  static func load(home: String, root: String) -> Self? {
    let path = home + "/.nova/history.db"
    // A plain read-only open of a dormant WAL database can create sidecars.
    // Use the live WAL only when Nova has already opened it.
    let fm = FileManager.default
    let live = fm.fileExists(atPath: path + "-wal")
    guard live == fm.fileExists(atPath: path + "-shm") else { return nil }
    let uri = URL(filePath: path).absoluteString + (live ? "" : "?immutable=1")
    var db: OpaquePointer?
    defer { sqlite3_close(db) }
    let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_NOFOLLOW
    guard sqlite3_open_v2(uri, &db, flags, nil) == SQLITE_OK else { return nil }

    // One snapshot of this client's reservations and the exact checkout's
    // latest completed run. Never select command arguments or output.
    let query = """
      WITH active AS (
        SELECT count(*) AS jobs, coalesce(max(root = ?1), 0) AS busy
        FROM builds WHERE builder = 'aegis' AND pid IS NOT NULL
      ), latest AS (
        SELECT started_ns, status, platform, exit_code, total_ns, queue_ns, execution_ns
        FROM builds WHERE builder = 'aegis' AND root = ?1 AND pid IS NULL
        ORDER BY id DESC LIMIT 1
      )
      SELECT jobs, busy, started_ns, total_ns, queue_ns, execution_ns
      FROM active LEFT JOIN latest ON status = 'succeeded'
        AND platform = 'darwin/arm64' AND exit_code = 0
      """
    var statement: OpaquePointer?
    defer { sqlite3_finalize(statement) }
    let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    guard sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK,
      sqlite3_bind_text(statement, 1, root, -1, transient) == SQLITE_OK,
      sqlite3_step(statement) == SQLITE_ROW,
      live || !fm.fileExists(atPath: path + "-wal")
    else { return nil }
    func seconds(_ index: Int32) -> Double {
      Double(sqlite3_column_int64(statement, index)) / 1_000_000_000
    }
    let timing: NovaTiming?
    let start = seconds(2)
    let total = seconds(3)
    let queue = seconds(4)
    let execution = seconds(5)
    if (2...5).allSatisfy({ sqlite3_column_type(statement, $0) == SQLITE_INTEGER }),
      start > 0, total > 0, queue >= 0, execution > 0, execution + queue <= total
    {
      timing = NovaTiming(
        date: Date(timeIntervalSince1970: start), total: total, queue: queue, execution: execution)
    } else {
      timing = nil
    }
    return Self(
      jobs: Int(sqlite3_column_int64(statement, 0)),
      worktreeBusy: sqlite3_column_int(statement, 1) != 0,
      timing: timing)
  }
}

package struct NovaTiming: Sendable {
  package let date: Date
  package let total: Double
  package let queue: Double
  package let execution: Double
}
