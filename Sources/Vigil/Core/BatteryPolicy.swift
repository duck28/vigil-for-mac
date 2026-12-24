import Foundation

/// Decides which charge limit should be in force. Pure logic, tested by `scripts/test-sleep-policy.sh`.
struct ChargePolicy: Equatable {
    /// Below this, charging matters more than heat.
    static let minimumHeatHold = 20
    /// How far the battery must cool below the threshold before charging resumes.
    static let heatHysteresis = 3.0

    var managed: Bool
    var limit: Int
    var chargingToFull: Bool
    /// Level at which charging is held because the battery is hot.
    var heatHold: Int?

    /// The limit macOS should enforce; `nil` leaves charging to macOS.
    var target: Int? {
        guard managed else { return nil }
        let base = chargingToFull ? 100 : limit
        return min(base, heatHold ?? 100)
    }

    /// The new heat hold for a temperature reading.
    static func heatHold(current: Int?, enabled: Bool, temperature: Double?, threshold: Double,
                         level: Int, isCharging: Bool) -> Int? {
        guard enabled, let temperature else { return nil }
        if let current {
            return temperature <= threshold - heatHysteresis ? nil : current
        }
        guard isCharging, temperature >= threshold, level >= minimumHeatHold else { return nil }
        return min(level, 99)
    }

    /// Optimized Battery Charging has its own 80% hold, so it must pause for higher limits.
    static func needsOptimizedChargingOff(target: Int) -> Bool { target > 80 }
}

/// While Vigil discharges a plugged-in Mac, macOS reports battery power. Treating that as
/// unplugged would end headless mode, so Vigil counts it as adapter power. The grace period
/// covers the seconds the adapter needs to reconnect.
struct AdapterHold {
    static let grace: TimeInterval = 15

    var isDischarging = false
    var endedAt: Date?

    func countsAsPluggedIn(now: Date) -> Bool {
        if isDischarging { return true }
        guard let endedAt else { return false }
        return now.timeIntervalSince(endedAt) < Self.grace
    }
}
