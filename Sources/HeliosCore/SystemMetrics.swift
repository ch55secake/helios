import Foundation
import IOKit.ps

package enum MemoryPressure: Int32, Sendable {
  case normal = 1
  case warning = 2
  case critical = 4

  // Dispatch pressure notifications do not supply the initial value.
  static func current() -> Self? {
    var value: Int32 = 0
    var size = MemoryLayout.size(ofValue: value)
    guard sysctlbyname("kern.memorystatus_vm_pressure_level", &value, &size, nil, 0) == 0
    else { return nil }
    return Self(rawValue: value)
  }
}

package struct Battery: Sendable {
  package let percent: Int
  package let pluggedIn: Bool
  package var remaining: Duration? = nil

  static func runtime(_ data: [String: Any]) -> Duration? {
    // IOKit reports minutes, or -1 while it calculates a new estimate.
    guard data[kIOPSPowerSourceStateKey] as? String == kIOPSBatteryPowerValue,
      data[kIOPSIsChargingKey] as? Bool == false,
      let minutes = data[kIOPSTimeToEmptyKey] as? Int, minutes > 0
    else { return nil }
    return .seconds(minutes * 60)
  }

  static func current() -> Self? {
    guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
      let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
    else { return nil }
    for source in sources {
      guard
        let data = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue()
          as? [String: Any],
        data[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
        let current = data[kIOPSCurrentCapacityKey] as? Int,
        let maximum = data[kIOPSMaxCapacityKey] as? Int,
        maximum > 0, (0...maximum).contains(current)
      else { continue }
      return Self(
        percent: current * 100 / maximum,
        pluggedIn: data[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue,
        remaining: runtime(data))
    }
    return nil
  }
}

package struct SystemMetrics: Sendable {
  package let cpu: Double?
  package let memoryUsed: UInt64?
  package let memoryTotal: UInt64
  package let pressure: MemoryPressure?
  package let thermal: ProcessInfo.ThermalState
  package let battery: Battery?

  package var elevated: Bool {
    pressure == .warning || pressure == .critical || thermal == .serious || thermal == .critical
  }
}

struct CPUTicks {
  let user, system, idle, nice: UInt32

  func percent(since old: Self) -> Double? {
    // The kernel exposes wrapping 32-bit counters, aggregated across cores.
    let busy = UInt64(user &- old.user) + UInt64(system &- old.system) + UInt64(nice &- old.nice)
    let total = busy + UInt64(idle &- old.idle)
    return total > 0 ? 100 * Double(busy) / Double(total) : nil
  }
}

package struct SystemSampler {
  private var previous: CPUTicks?
  private var battery: Battery?
  private var lastBatteryRead: ContinuousClock.Instant?

  package init() {}

  package mutating func sample() -> SystemMetrics {
    let host = mach_host_self()
    defer { mach_port_deallocate(mach_task_self_, host) }
    let current = cpuTicks(host)
    let cpu = previous.flatMap { old in current?.percent(since: old) }
    previous = current
    if lastBatteryRead.map({ $0.duration(to: .now) >= .seconds(30) }) ?? true {
      battery = Battery.current()
      lastBatteryRead = .now
    }
    return SystemMetrics(
      cpu: cpu, memoryUsed: usedMemory(host), memoryTotal: ProcessInfo.processInfo.physicalMemory,
      pressure: .current(), thermal: ProcessInfo.processInfo.thermalState, battery: battery)
  }

  private func cpuTicks(_ host: host_t) -> CPUTicks? {
    var info = host_cpu_load_info_data_t()
    let words = MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.size
    var count = mach_msg_type_number_t(words)
    let result = withUnsafeMutablePointer(to: &info) {
      $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
        host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
      }
    }
    guard result == KERN_SUCCESS else { return nil }
    let (user, system, idle, nice) = info.cpu_ticks
    return CPUTicks(user: user, system: system, idle: idle, nice: nice)
  }

  private func usedMemory(_ host: host_t) -> UInt64? {
    var info = vm_statistics64_data_t()
    let words = MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.size
    var count = mach_msg_type_number_t(words)
    let result = withUnsafeMutablePointer(to: &info) {
      $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
        host_statistics64(host, HOST_VM_INFO64, $0, &count)
      }
    }
    guard result == KERN_SUCCESS else { return nil }
    let purgeable = min(info.internal_page_count, info.purgeable_count)
    let internalPages = info.internal_page_count - purgeable
    let pages = UInt64(internalPages) + UInt64(info.wire_count) + UInt64(info.compressor_page_count)
    return pages * UInt64(getpagesize())
  }
}
