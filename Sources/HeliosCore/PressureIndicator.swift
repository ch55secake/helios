import Foundation

package struct PressureIndicator {
  package enum Level: Int, Sendable {
    case nominal, elevated, high, critical

    package init(memory: MemoryPressure?, thermal: ProcessInfo.ThermalState) {
      if memory == .critical || thermal == .critical {
        self = .critical
      } else if thermal == .serious || (memory == .warning && thermal == .fair) {
        self = .high
      } else if memory == .warning || thermal == .fair {
        self = .elevated
      } else {
        self = .nominal
      }
    }
  }

  package private(set) var level: Level = .nominal
  private var candidate: Level = .nominal
  private var since: ContinuousClock.Instant = .now

  package init() {}

  package mutating func update(_ new: Level, at time: ContinuousClock.Instant = .now) {
    if new != candidate {
      candidate = new
      since = time
    }
    let delay: Duration = new.rawValue > level.rawValue ? .seconds(2) : .seconds(8)
    if new == .critical || since.duration(to: time) >= delay {
      level = new
    }
  }
}
