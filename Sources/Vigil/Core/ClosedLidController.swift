import Foundation
import Observation

/// Controls `pmset disablesleep`, which is what lets a MacBook stay awake with
/// the lid closed and no external display attached. Changing it needs root, so
/// we either ask for an administrator password each time or, if the user opted
/// in, use a narrowly scoped sudoers rule.
@MainActor @Observable
final class ClosedLidController {
    static let sudoersPath = "/etc/sudoers.d/vigil"
    private static let ownsKey = "closedLid.ownsDisableSleep"

    /// Whether system sleep is currently disabled (system-wide state).
    private(set) var sleepDisabled = false
    private(set) var helperInstalled = false
    private(set) var isBusy = false

    /// True if Vigil turned `disablesleep` on and is responsible for turning it off.
    private var ownsDisableSleep: Bool {
        get { UserDefaults.standard.bool(forKey: Self.ownsKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.ownsKey) }
    }

    enum Failure: Error { case cancelled, failed(String) }

    func refresh() async {
        helperInstalled = FileManager.default.fileExists(atPath: Self.sudoersPath)
        let result = await Shell.run("/usr/bin/pmset", ["-g"])
        // `pmset -g` lists "SleepDisabled 1" only while sleep is disabled.
        sleepDisabled = result.output
            .split(separator: "\n")
            .contains { line in
                let parts = line.split(whereSeparator: \.isWhitespace)
                return parts.first == "SleepDisabled" && parts.last == "1"
            }
    }

    /// Turns closed-lid mode on or off. Returns nil on success.
    @discardableResult
    func setSleepDisabled(_ disabled: Bool) async -> Failure? {
        await refresh()
        if sleepDisabled == disabled {
            if disabled == false { ownsDisableSleep = false }
            return nil
        }
        // Never turn off a setting someone else (e.g. another app) turned on.
        if !disabled && !ownsDisableSleep { return nil }

        isBusy = true
        defer { isBusy = false }

        let value = disabled ? "1" : "0"
        var result: Shell.Result
        if helperInstalled {
            result = await Shell.run("/usr/bin/sudo", ["-n", "/usr/bin/pmset", "-a", "disablesleep", value])
            if !result.succeeded { helperInstalled = false } // rule removed or broken: fall back
        } else {
            result = Shell.Result(status: 1, output: "", error: "")
        }
        if !result.succeeded {
            result = await Shell.runAsAdmin(
                "/usr/bin/pmset -a disablesleep \(value)",
                prompt: disabled
                    ? "Vigil wants to keep your Mac awake when the lid is closed."
                    : "Vigil wants to restore normal sleep when the lid is closed."
            )
        }
        await refresh()
        if result.succeeded {
            ownsDisableSleep = disabled
            return nil
        }
        return Shell.isUserCancel(result) ? .cancelled : .failed(result.error.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// Restores normal sleep if a previous run of Vigil left it disabled (e.g. after a crash).
    func recoverIfNeeded() async {
        await refresh()
        if ownsDisableSleep && sleepDisabled {
            await setSleepDisabled(false)
        } else if !sleepDisabled {
            ownsDisableSleep = false
        }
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
        await runHelperCommand("/bin/rm -f \(Self.sudoersPath)", prompt: "Vigil wants to remove its passwordless helper.")
    }

    private func runHelperCommand(_ command: String, prompt: String) async -> Failure? {
        isBusy = true
        defer { isBusy = false }
        let result = await Shell.runAsAdmin(command, prompt: prompt)
        await refresh()
        if result.succeeded { return nil }
        return Shell.isUserCancel(result) ? .cancelled : .failed(result.error)
    }
}
