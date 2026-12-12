import Darwin

private func info<T>(_ pid: Int32, _ flavor: Int32, _ value: inout T) -> Bool {
  let size = Int32(MemoryLayout<T>.size)
  return withUnsafeMutablePointer(to: &value) {
    proc_pidinfo(pid, flavor, 0, $0, size) == size
  }
}

private func usage(_ pid: Int32) -> rusage_info_v2? {
  var result = rusage_info_v2()
  let status = withUnsafeMutablePointer(to: &result) {
    proc_pid_rusage(
      pid, RUSAGE_INFO_V2, UnsafeMutableRawPointer($0).assumingMemoryBound(to: rusage_info_t?.self))
  }
  return status == 0 ? result : nil
}

private func text<T>(_ buffer: T) -> String {
  withUnsafeBytes(of: buffer) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
}

package struct Snapshot {
  package private(set) var samples: [Int32: Sample] = [:]
  package private(set) var unreadable = 0
  package private(set) var missingDirectory = 0
  package let finishedAt: UInt64

  package init() throws {
    var pids = [Int32](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 256)
    let count = pids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) }
    guard count > 0 else { throw SamplingError.enumeration }
    let uid = getuid()
    var pending: [Int32: proc_bsdinfo] = [:]
    for pid in pids.prefix(Int(count)) where pid > 0 {
      var bsd = proc_bsdinfo()
      guard info(pid, PROC_PIDTBSDINFO, &bsd) else {
        unreadable += 1
        continue
      }
      if bsd.pbi_uid == uid { pending[pid] = bsd }
    }

    // Read parents first: otherwise a parent can reap a child between the two
    // reads, making the same CPU visible in both records in one snapshot.
    var ordered: [proc_bsdinfo] = []
    func appendFamily(_ pid: Int32) {
      guard let bsd = pending.removeValue(forKey: pid) else { return }
      appendFamily(Int32(bsd.pbi_ppid))
      ordered.append(bsd)
    }
    for pid in pids.prefix(Int(count)) { appendFamily(pid) }
    for bsd in ordered {
      let pid = Int32(bsd.pbi_pid)
      var paths = proc_vnodepathinfo()
      let cwd = info(pid, PROC_PIDVNODEPATHINFO, &paths) ? text(paths.pvi_cdir.vip_path) : ""
      guard let stats = usage(pid) else {
        unreadable += 1
        continue
      }
      let timestamp = mach_absolute_time()
      // Verify the PID still denotes the same process after reading its metrics.
      var check = proc_bsdinfo()
      guard info(pid, PROC_PIDTBSDINFO, &check),
        bsd.pbi_start_tvsec == check.pbi_start_tvsec,
        bsd.pbi_start_tvusec == check.pbi_start_tvusec
      else {
        unreadable += 1
        continue
      }
      if cwd.isEmpty { missingDirectory += 1 }
      let name = text(bsd.pbi_name)
      samples[pid] = Sample(
        pid: pid, parent: Int32(bsd.pbi_ppid), start: stats.ri_proc_start_abstime,
        name: name.isEmpty ? text(bsd.pbi_comm) : name, directory: cwd.isEmpty ? nil : cwd,
        ticks: stats.ri_user_time + stats.ri_system_time,
        childTicks: stats.ri_child_user_time + stats.ri_child_system_time, timestamp: timestamp,
        footprint: stats.ri_phys_footprint, processGroup: Int32(bitPattern: check.pbi_pgid),
        startedMS: check.pbi_start_tvsec * 1000 + check.pbi_start_tvusec / 1000)
    }
    finishedAt = mach_absolute_time()
  }
}

private enum SamplingError: Error { case enumeration }
