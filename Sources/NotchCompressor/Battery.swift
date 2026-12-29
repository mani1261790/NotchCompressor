import IOKit.ps
import SwiftUI
import NotchCompressorCore

struct Battery: Equatable {
    let percent: Int
    let charging: Bool

    static func read() -> Battery? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
            let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
        else { return nil }
        for item in list {
            guard let data = IOPSGetPowerSourceDescription(info, item)?.takeUnretainedValue() as? [String: Any],
                data[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                let current = data[kIOPSCurrentCapacityKey] as? Int,
                let maximum = data[kIOPSMaxCapacityKey] as? Int, maximum > 0
            else { continue }
            return Battery(
                percent: min(100, max(0, current * 100 / maximum)), charging: data[kIOPSIsChargingKey] as? Bool == true)
        }
        return nil
    }
}

extension Battery {
    var icon: some View {
        Image(systemName: charging ? "battery.100.bolt" : "battery.\(((percent+12)/25)*25)")
            .foregroundStyle(charging ? Color.green : percent <= 20 ? Color.red : Color.white)
            .accessibilityLabel(L10n.text(charging ? "widgets.charging" : "widgets.battery"))
    }
    var level: some View {
        Text("\(percent)%").monospacedDigit().fixedSize()
    }
}

struct BatteryLabel: View {
    let battery: Battery
    var body: some View {
        HStack(spacing: 5) {
            battery.icon.font(.system(size: 14, weight: .medium))
            battery.level.font(.system(size: 12, weight: .medium, design: .rounded))
        }.fixedSize()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(
                L10n.text(battery.charging ? "widgets.charging" : "widgets.battery") + " \(battery.percent)%")
    }
}
