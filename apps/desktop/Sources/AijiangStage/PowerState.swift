import Foundation
import IOKit.ps

struct PowerInfo {
  var onBattery: Bool
  var lowPowerMode: Bool
  var percent: Int?
}

func currentPowerInfo() -> PowerInfo {
  var onBattery = false
  var percent: Int?
  if let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
     let sources = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef] {
    for src in sources {
      if let desc = IOPSGetPowerSourceDescription(snapshot, src)?.takeUnretainedValue() as? [String: Any] {
        if let state = desc[kIOPSPowerSourceStateKey as String] as? String, state == kIOPSBatteryPowerValue as String {
          onBattery = true
        }
        if let cap = desc[kIOPSCurrentCapacityKey as String] as? Int {
          percent = cap
        }
      }
    }
  }
  let lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
  return PowerInfo(onBattery: onBattery, lowPowerMode: lowPower, percent: percent)
}
