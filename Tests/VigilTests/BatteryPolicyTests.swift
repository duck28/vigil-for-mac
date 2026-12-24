import Foundation

/// Run from the test entry point in SleepPolicyTests.swift.
func runBatteryPolicyTests() {
    func policy(_ managed: Bool = true, limit: Int = 80, full: Bool = false, heat: Int? = nil) -> Int? {
        ChargePolicy(managed: managed, limit: limit, chargingToFull: full, heatHold: heat).target
    }
    precondition(policy(false, full: true, heat: 60) == nil, "unmanaged charging must be left to macOS")
    precondition(policy() == 80)
    precondition(policy(full: true) == 100)
    precondition(policy(heat: 62) == 62, "heat must lower the limit")
    precondition(policy(full: true, heat: 90) == 90, "heat must also pause a full charge")
    precondition(policy(limit: 60, heat: 70) == 60, "heat must never raise the limit")

    func heat(_ current: Int?, _ temperature: Double?, enabled: Bool = true, level: Int = 65, charging: Bool = true) -> Int? {
        ChargePolicy.heatHold(current: current, enabled: enabled, temperature: temperature,
                              threshold: 35, level: level, isCharging: charging)
    }
    precondition(heat(nil, 34.9) == nil)
    precondition(heat(nil, 35) == 65)
    precondition(heat(65, 33, charging: false) == 65, "must hold until the battery has cooled")
    precondition(heat(65, 32) == nil)
    precondition(heat(65, 40, level: 64) == 65, "a running hold must not follow the level down")
    precondition(heat(nil, 40, charging: false) == nil)
    precondition(heat(nil, 40, level: 19) == nil, "a nearly empty battery must charge")
    precondition(heat(65, 40, enabled: false) == nil)
    precondition(heat(65, nil) == nil, "a lost sensor must not block charging")

    precondition(!ChargePolicy.needsOptimizedChargingOff(target: 80))
    precondition(ChargePolicy.needsOptimizedChargingOff(target: 85))

    let now = Date()
    precondition(!AdapterHold().countsAsPluggedIn(now: now))
    precondition(AdapterHold(isDischarging: true).countsAsPluggedIn(now: now))
    precondition(AdapterHold(endedAt: now.addingTimeInterval(-5)).countsAsPluggedIn(now: now))
    precondition(!AdapterHold(endedAt: now.addingTimeInterval(-16)).countsAsPluggedIn(now: now),
                 "a real unplug must count after the grace period")
    print("Battery policy tests passed")
}
