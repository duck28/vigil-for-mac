import CoreGraphics
import Foundation

@MainActor
enum ClamshellDisplayTests {
    static func run() {
        let start = Date(timeIntervalSince1970: 0)
        let panel: CGDirectDisplayID = 1
        let virtual: CGDirectDisplayID = 10
        var online = true
        var ready = false
        var builtIn: CGDirectDisplayID? = panel
        var requested: [Bool] = []
        var restoreSucceeds = true

        let controller = ClamshellDisplayController(
            isOnline: { online && $0 == virtual },
            isDrawable: { ready && $0 == virtual },
            activePanel: { builtIn },
            configure: { enabled, display in
                precondition(display == panel)
                requested.append(enabled)
                return !enabled || restoreSucceeds
            }
        )

        controller.reconcile(virtualDisplayID: virtual, now: start)
        precondition(requested.isEmpty)

        ready = true
        controller.reconcile(virtualDisplayID: virtual, now: start)
        precondition(requested == [false])
        builtIn = nil
        controller.reconcile(virtualDisplayID: virtual, now: start.addingTimeInterval(2))
        precondition(requested == [false])

        ready = false
        controller.reconcile(virtualDisplayID: virtual, now: start.addingTimeInterval(3))
        precondition(requested == [false])

        online = false
        restoreSucceeds = false
        precondition(!controller.reconcile(virtualDisplayID: virtual, now: start))
        restoreSucceeds = true
        precondition(controller.reconcile(virtualDisplayID: nil, now: start))
        precondition(requested == [false, true, true])

        requested = []
        online = true
        ready = true
        builtIn = panel
        controller.reconcile(virtualDisplayID: virtual, now: start)
        precondition(!controller.reconcile(virtualDisplayID: virtual, now: start.addingTimeInterval(2)))
        controller.reconcile(virtualDisplayID: virtual, now: start.addingTimeInterval(3))
        precondition(requested == [false, true])

        controller.restore()
        requested = []
        builtIn = nil
        controller.reconcile(virtualDisplayID: virtual, now: start)
        controller.restore()
        precondition(requested.isEmpty)
        print("Passed clamshell display readiness, disconnect, restore, and recovery checks")
    }
}
