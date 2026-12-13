import Foundation

package struct CargoTiming: Sendable {
  package let seconds: Double
  package let date: Date

  // Cargo's --timings HTML is optional. Only inspect the summary, never render the report.
  static func read(_ path: String, date: Date) -> Self? {
    let fd = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
    guard fd >= 0 else { return nil }
    defer { close(fd) }
    var info = stat()
    guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
    var bytes = [UInt8](repeating: 0, count: 32 * 1024)
    let count = bytes.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
    guard count > 0 else { return nil }
    let html = String(decoding: bytes.prefix(count), as: UTF8.self)
    func field(_ label: String) -> Substring? {
      guard let start = html.range(of: "<td>\(label):</td><td>")?.upperBound,
        let end = html[start...].range(of: "</td>")?.lowerBound
      else { return nil }
      return html[start..<end]
    }
    // A fast incremental build is misleading evidence for the cost of rebuilding.
    guard field("Fresh units") == "0", let total = field("Total units"),
      let units = Int(total), units > 0, field("Dirty units") == total,
      let time = field("Total time"), let end = time.firstIndex(of: "s"),
      let seconds = Double(time[..<end]), seconds > 0, seconds < Double(Int64.max)
    else { return nil }
    return Self(seconds: seconds, date: date)
  }
}
