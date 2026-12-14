import Foundation
import Observation

/// Controls `pmset disablesleep`, which is what lets a MacBook stay awake with
/// the lid closed and no external display attached. The sudoers rule lets
/// Vigil restore sleep even when the lid is closed and nobody can authenticate.
@MainActor @Observable
final class ClosedLidController {
    static let sudoersPath = "/etc/sudoers.d/vigil"
    private static let ownsKey = "closedLid.ownsDisableSleep"

    /// Whether system sleep is currently disabled (system-wide state).
    private(set) var sleepDisabled = false
    private(set) var helperInstalled = false
    private(set) var isBusy = false

    /// True if Vigil turned `disablesleep` on and is responsible for turning it off.
    var ownsDisableSleep: Bool {
        get { UserDefaults.standard.bool(forKey: Self.ownsKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.ownsKey) }
    }

    enum Failure: Error { case cancelled, failed(String) }

    func refresh() async {
        guard !isBusy else { return }
        _ = await readState()
    }

    private func readState() async -> Bool {
        helperInstalled = FileManager.default.fileExists(atPath: Self.sudoersPath)
        let result = await Shell.run("/usr/bin/pmset", ["-g"])
        guard result.succeeded else { return false }
        sleepDisabled = result.output
            .split(separator: "\n")
            .contains { line in
                let parts = line.split(whereSeparator: \.isWhitespace)
                return parts.first == "SleepDisabled" && parts.last == "1"
            }
        return true
    }

    @discardableResult
    func setSleepDisabled(_ disabled: Bool, allowRestorePrompt: Bool = false,
                          stillAllowed: () -> Bool = { true }) async -> Failure? {
        guard !isBusy else { return .failed("Vigil is already updating its sleep settings.") }
        isBusy = true
        defer { isBusy = false }
        return await updateSleep(disabled, allowRestorePrompt: allowRestorePrompt, stillAllowed: stillAllowed)
    }

    private func updateSleep(_ disabled: Bool, allowRestorePrompt: Bool,
                             stillAllowed: () -> Bool = { true }) async -> Failure? {
        guard await readState() else { return .failed("Couldn't read the macOS sleep setting.") }
        if sleepDisabled == disabled {
            if !disabled { ownsDisableSleep = false }
            return nil
        }
        // Leave changes made by other apps alone.
        if !disabled && !ownsDisableSleep { return nil }
        if disabled {
            guard helperInstalled else {
                return .failed("Install the helper in Settings → Closed Lid to use closed-lid mode.")
            }
            // Verify the actual noninteractive restore command before taking ownership.
            let restore = await writeSleepDisabled(false)
            guard restore.succeeded else {
                return .failed("Reinstall the helper in Settings → Closed Lid to let Vigil restore sleep.")
            }
            guard stillAllowed() else { return nil }
            // Record ownership before the system write so the next launch can recover after a crash.
            ownsDisableSleep = true
            UserDefaults.standard.synchronize()
        }

        var result = await writeSleepDisabled(disabled)
        if !disabled && !result.succeeded && allowRestorePrompt {
            result = await Shell.runAsAdmin("/usr/bin/pmset -a disablesleep 0",
                                            prompt: "Vigil wants to restore normal sleep.")
        }
        let verified = await readState()
        if verified && !sleepDisabled { ownsDisableSleep = false }
        if verified && sleepDisabled == disabled { return nil }

        let message = result.error.trimmingCharacters(in: .whitespacesAndNewlines)
        return Shell.isUserCancel(result) ? .cancelled :
            .failed(message.isEmpty ? "macOS didn't apply the requested sleep setting." : message)
    }

    private func writeSleepDisabled(_ disabled: Bool) async -> Shell.Result {
        await Shell.run("/usr/bin/sudo", ["-n", "/usr/bin/pmset", "-a", "disablesleep", disabled ? "1" : "0"])
    }

    // MARK: Passwordless helper

    /// Installs a sudoers rule that only allows `pmset -a disablesleep 0|1`.
    func installHelper() async -> Failure? {
        let user = NSUserName()
        guard user.range(of: #"^[A-Za-z0-9._-]+$"#, options: .regularExpression) != nil else {
            return .failed("Unsupported user name.")
        }
        let rule = "\(user) ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1"
        let command = """
        set -e; f=$(/usr/bin/mktemp); printf '%s\\n' '\(rule)' > "$f"; \
        /usr/sbin/visudo -cf "$f" >/dev/null; \
        /usr/bin/install -m 0440 -o root -g wheel "$f" \(Self.sudoersPath); rm -f "$f"
        """
        return await runHelperCommand(command, prompt: "Vigil wants to allow switching closed-lid mode without a password.")
    }

    func removeHelper() async -> Failure? {
        guard !isBusy else { return .failed("Vigil is already updating its sleep settings.") }
        isBusy = true
        defer { isBusy = false }
        if ownsDisableSleep, let failure = await updateSleep(false, allowRestorePrompt: true) {
            return failure
        }
        return await executeHelperCommand("/bin/rm -f \(Self.sudoersPath)",
                                          prompt: "Vigil wants to remove its passwordless helper.")
    }

    private func runHelperCommand(_ command: String, prompt: String) async -> Failure? {
        guard !isBusy else { return .failed("Vigil is already updating its sleep settings.") }
        isBusy = true
        defer { isBusy = false }
        return await executeHelperCommand(command, prompt: prompt)
    }

    private func executeHelperCommand(_ command: String, prompt: String) async -> Failure? {
        let result = await Shell.runAsAdmin(command, prompt: prompt)
        _ = await readState()
        if result.succeeded { return nil }
        return Shell.isUserCancel(result) ? .cancelled : .failed(result.error)
    }
}
