import Foundation
import IOKit.ps
import Testing

@testable import HeliosCore

@Test func runtimeRequiresADischargingBatteryAndAvailableEstimate() {
  var data: [String: Any] = [
    kIOPSPowerSourceStateKey: kIOPSBatteryPowerValue, kIOPSIsChargingKey: false,
  ]
  #expect(Battery.runtime(data) == nil)
  data[kIOPSTimeToEmptyKey] = -1
  #expect(Battery.runtime(data) == nil)
  data[kIOPSTimeToEmptyKey] = 435
  #expect(Battery.runtime(data) == .seconds(26_100))
  data[kIOPSIsChargingKey] = true
  #expect(Battery.runtime(data) == nil)
  data[kIOPSIsChargingKey] = false
  data[kIOPSPowerSourceStateKey] = kIOPSACPowerValue
  #expect(Battery.runtime(data) == nil)
}

@Test func systemCPUIsNormalisedAcrossCounterWraps() {
  let old = CPUTicks(user: .max - 9, system: 1, idle: 20, nice: 0)
  let new = CPUTicks(user: 0, system: 6, idle: 100, nice: 5)
  #expect(new.percent(since: old) == 20)
  #expect(new.percent(since: new) == nil)
}

@Test func pressureIconRejectsTransientWarningsAndShowsCriticalImmediately() {
  let start = ContinuousClock.now
  var indicator = PressureIndicator()
  let warning = PressureIndicator.Level(memory: .warning, thermal: .nominal)
  indicator.update(warning, at: start)
  indicator.update(.nominal, at: start + .seconds(1))
  #expect(indicator.level == .nominal)
  indicator.update(warning, at: start + .seconds(2))
  indicator.update(warning, at: start + .seconds(4))
  #expect(indicator.level == .elevated)
  indicator.update(.init(memory: .normal, thermal: .critical), at: start + .seconds(5))
  #expect(indicator.level == .critical)
  indicator.update(.nominal, at: start + .seconds(6))
  indicator.update(.nominal, at: start + .seconds(13))
  #expect(indicator.level == .critical)
  indicator.update(.nominal, at: start + .seconds(14))
  #expect(indicator.level == .nominal)
}
