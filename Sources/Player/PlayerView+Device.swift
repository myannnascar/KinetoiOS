import SwiftUI
#if os(iOS)
import UIKit
#endif

extension PlayerView {
    // MARK: - Device status readout

    /// `.shortened` follows the user's 12/24-hour preference and locale
    /// instead of hard-coding a format.
    func refreshClock() {
        clockText = Date().formatted(date: .omitted, time: .shortened)
    }

    /// Called only on entry and on the two system battery notifications —
    /// never on a timer. Apple's Energy Efficiency Guide: "Timers prevent the
    /// CPU from going to or staying in the idle state"; event notifications
    /// are the recommended replacement for polling.
    func refreshBattery() {
        #if os(iOS)
        let device = UIDevice.current
        batteryLevel = device.batteryLevel
        batteryCharging = device.batteryState == .charging || device.batteryState == .full
        #endif
    }

    /// The clock only has minute resolution, so sleep until the next minute
    /// boundary instead of waking every second for an unchanged string.
    /// Apple's guide: repeating timers should fire no more often than needed
    /// and be stopped when the view leaves — both hold here.
    func startClockTicker() {
        clockTask?.cancel()
        clockTask = Task { @MainActor in
            while !Task.isCancelled {
                let now = Date()
                let component = Calendar.current.dateComponents([.second, .nanosecond], from: now)
                let remaining = 60 - Double(component.second ?? 0) - Double(component.nanosecond ?? 0) / 1_000_000_000
                // SwiftUI views are structs: capturing `self` copies the view
                // value, but @State storage is shared (same as boostPressTask).
                try? await Task.sleep(for: .seconds(max(0.05, remaining)))
                guard !Task.isCancelled else { return }
                refreshClock()
            }
        }
    }

}
