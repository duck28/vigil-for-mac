import Foundation

@main
struct SleepPolicyTests {
    @MainActor
    static func main() {
        let tests = Self()
        tests.testSessionKeepsAwakeWithLidOpenOnPowerAndBattery()
        tests.testSessionAloneLetsTheLidSleepTheMac()
        tests.testHeadlessWorksWithoutSessionOnPower()
        tests.testVirtualDisplayOnlyWhenNoOtherDisplayIsLeft()
        tests.testBatteryDisablesHeadlessEntirely()
        tests.testOnPowerOnlySettingPausesSessionsOnBattery()
        tests.testMacsWithoutLidNeverUseHeadless()
        tests.testMigrationFromVersion1()
        tests.testMigrationFromVersion2KeepsUserChoices()
        precondition(VirtualDisplayMode(savedValue: "always") == .automatic)
        precondition(VirtualDisplayMode(savedValue: "off") == .off)
        print("Passed 11 sleep, headless and settings tests")
        ClamshellDisplayTests.run()
        runBatteryPolicyTests()
    }

    private func expectFalse(_ value: Bool, _ message: String = "", file: StaticString = #file, line: UInt = #line) {
        precondition(!value, message, file: file, line: line)
    }

    private static let idle = SleepPolicy(sessionActive: false, onACPower: true, lidClosed: false,
                                          hasExternalDisplay: false, onlyOnPower: false,
                                          headlessEnabled: false)

    func testSessionKeepsAwakeWithLidOpenOnPowerAndBattery() {
        var p = Self.idle
        expectFalse(p.shouldHoldAwake)
        p.sessionActive = true
        precondition(p.shouldHoldAwake)
        p.onACPower = false
        precondition(p.shouldHoldAwake, "open lid on battery stays awake")
        expectFalse(p.shouldDisableSleep)
    }

    func testSessionAloneLetsTheLidSleepTheMac() {
        var p = Self.idle
        p.sessionActive = true
        p.lidClosed = true
        expectFalse(p.shouldDisableSleep, "without headless mode the lid sleeps the Mac")
        expectFalse(p.shouldConnectVirtualDisplay)
        p.onACPower = false
        expectFalse(p.shouldHoldAwake)
    }

    func testHeadlessWorksWithoutSessionOnPower() {
        var p = Self.idle
        p.headlessEnabled = true
        precondition(p.shouldDisableSleep, "arm while the lid is still open")
        expectFalse(p.shouldConnectVirtualDisplay, "the built-in display is still there")
        expectFalse(p.shouldHoldAwake, "no session assertion needed")
        p.lidClosed = true
        precondition(p.shouldDisableSleep && p.shouldConnectVirtualDisplay)
    }

    func testVirtualDisplayOnlyWhenNoOtherDisplayIsLeft() {
        var p = Self.idle
        p.headlessEnabled = true
        p.lidClosed = true
        p.hasExternalDisplay = true
        precondition(p.shouldDisableSleep, "stay awake as a desktop with an external monitor")
        expectFalse(p.shouldConnectVirtualDisplay)
        p.hasExternalDisplay = false
        precondition(p.shouldConnectVirtualDisplay, "external monitor unplugged")
        p.lidClosed = false
        expectFalse(p.shouldConnectVirtualDisplay, "lid opened")
    }

    func testBatteryDisablesHeadlessEntirely() {
        var p = Self.idle
        p.headlessEnabled = true
        p.sessionActive = true
        p.onACPower = false
        expectFalse(p.shouldDisableSleep)
        precondition(p.shouldHoldAwake, "the session still keeps an open Mac awake")
        p.lidClosed = true
        expectFalse(p.shouldDisableSleep)
        expectFalse(p.shouldConnectVirtualDisplay)
        expectFalse(p.shouldHoldAwake)
    }

    func testOnPowerOnlySettingPausesSessionsOnBattery() {
        var p = Self.idle
        p.sessionActive = true
        p.onlyOnPower = true
        p.onACPower = false
        expectFalse(p.shouldHoldAwake)
        p.onACPower = true
        precondition(p.shouldHoldAwake)
    }

    func testMacsWithoutLidNeverUseHeadless() {
        var p = Self.idle
        p.headlessEnabled = true
        p.lidClosed = nil
        expectFalse(p.shouldDisableSleep)
        expectFalse(p.shouldConnectVirtualDisplay)
    }

    @MainActor
    private func withDefaults(_ body: (UserDefaults) -> Void) {
        let suite = "vigil.migration.test"
        let d = UserDefaults(suiteName: suite)!
        d.removePersistentDomain(forName: suite)
        defer { d.removePersistentDomain(forName: suite) }
        body(d)
    }

    @MainActor
    func testMigrationFromVersion1() {
        withDefaults { d in
            d.set(true, forKey: "allowDisplaySleep")
            d.set(true, forKey: "onlyOnPower")
            d.set(true, forKey: "closedLidEnabled")
            d.set("off", forKey: "displayMode")
            Preferences.migrate(d)
            expectFalse(d.bool(forKey: "allowDisplaySleep"))
            expectFalse(d.bool(forKey: "onlyOnPower"))
            precondition(d.object(forKey: "closedLidEnabled") == nil)
            precondition(d.string(forKey: "displayMode") == "off")
            precondition(d.integer(forKey: "defaultsVersion") == Preferences.defaultsVersion)
        }
    }

    @MainActor
    func testMigrationFromVersion2KeepsUserChoices() {
        withDefaults { d in
            d.set(2, forKey: "defaultsVersion")
            d.set(true, forKey: "allowDisplaySleep")
            d.set(true, forKey: "closedLidEnabled")
            Preferences.migrate(d)
            precondition(d.bool(forKey: "allowDisplaySleep"), "choices made after version 2 survive")
            precondition(d.object(forKey: "closedLidEnabled") == nil)
            Preferences.migrate(d)
            precondition(d.bool(forKey: "allowDisplaySleep"))
        }
    }
}
