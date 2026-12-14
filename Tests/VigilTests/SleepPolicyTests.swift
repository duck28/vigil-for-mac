@main
struct SleepPolicyTests {
    @MainActor
    static func main() {
        let tests = Self()
        tests.testClosedLidOnBatteryReleasesEverythingEvenWhenOpenLidBatterySessionsAreAllowed()
        tests.testPluggedInHeadlessSessionConnectsAndUnpluggingDisconnects()
        tests.testLidOpenArmsSleepOverrideButOnlyClosedLidConnectsDisplay()
        tests.testExternalDisplayDisconnectsVirtualDisplay()
        tests.testInactiveSessionReleasesAllVigilControls()
        tests.testClosedLidSettingCanWorkWithoutVirtualDisplay()
        tests.testOpenLidRespectsACOnlySettingAndDesktopDoesNotUseClamshell()
        precondition(VirtualDisplayMode(savedValue: "always") == .automatic)
        precondition(VirtualDisplayMode(savedValue: "off") == .off)
        print("Passed 8 sleep and display policy tests")
        ClamshellDisplayTests.run()
    }

    private func expectFalse(_ value: Bool, file: StaticString = #file, line: UInt = #line) {
        precondition(!value, file: file, line: line)
    }

    private static let baseline = SleepPolicy(sessionActive: true, onACPower: true, lidClosed: true,
                                     hasExternalDisplay: false, onlyOnPower: false,
                                     closedLidEnabled: false, virtualDisplayEnabled: true)

    func testClosedLidOnBatteryReleasesEverythingEvenWhenOpenLidBatterySessionsAreAllowed() {
        var policy = Self.baseline
        policy.onACPower = false
        policy.closedLidEnabled = true
        expectFalse(policy.shouldHoldAwake)
        expectFalse(policy.shouldDisableSleep)
        expectFalse(policy.shouldConnectVirtualDisplay)
    }

    func testPluggedInHeadlessSessionConnectsAndUnpluggingDisconnects() {
        var policy = Self.baseline
        precondition(policy.shouldHoldAwake)
        precondition(policy.shouldDisableSleep)
        precondition(policy.shouldConnectVirtualDisplay)
        policy.onACPower = false
        expectFalse(policy.shouldConnectVirtualDisplay)
        policy.onACPower = true
        precondition(policy.shouldConnectVirtualDisplay)
    }

    func testLidOpenArmsSleepOverrideButOnlyClosedLidConnectsDisplay() {
        var policy = Self.baseline
        policy.lidClosed = false
        precondition(policy.shouldDisableSleep)
        expectFalse(policy.shouldConnectVirtualDisplay)
        policy.lidClosed = true
        precondition(policy.shouldConnectVirtualDisplay)
    }

    func testExternalDisplayDisconnectsVirtualDisplay() {
        var policy = Self.baseline
        policy.hasExternalDisplay = true
        expectFalse(policy.shouldDisableSleep)
        expectFalse(policy.shouldConnectVirtualDisplay)
    }

    func testInactiveSessionReleasesAllVigilControls() {
        var policy = Self.baseline
        policy.closedLidEnabled = true
        policy.sessionActive = false
        expectFalse(policy.shouldHoldAwake)
        expectFalse(policy.shouldDisableSleep)
        expectFalse(policy.shouldConnectVirtualDisplay)
    }

    func testClosedLidSettingCanWorkWithoutVirtualDisplay() {
        var policy = Self.baseline
        policy.virtualDisplayEnabled = false
        expectFalse(policy.shouldDisableSleep)
        policy.closedLidEnabled = true
        precondition(policy.shouldDisableSleep)
        expectFalse(policy.shouldConnectVirtualDisplay)
    }

    func testOpenLidRespectsACOnlySettingAndDesktopDoesNotUseClamshell() {
        var policy = Self.baseline
        policy.lidClosed = false
        policy.onACPower = false
        precondition(policy.shouldHoldAwake)
        policy.onlyOnPower = true
        expectFalse(policy.shouldHoldAwake)
        policy.onACPower = true
        policy.lidClosed = nil
        expectFalse(policy.shouldDisableSleep)
        expectFalse(policy.shouldConnectVirtualDisplay)
    }
}
