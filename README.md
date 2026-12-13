<p align="center"><img src="Resources/Branding/vigil-icon.png" width="128" alt="Vigil"></p>

# Vigil for Mac

A native macOS menu bar app that keeps your Mac awake, as **Amphetamine** does, and adds a **BetterDisplay-style virtual display**, so you can close the lid and keep working on the Mac remotely. Written in Swift and SwiftUI.

## Features

- **Keep Awake sessions:** start one indefinitely or for a set time (5 minutes to 24 hours) from quick buttons. A live countdown shows the time left. You can choose to let the display sleep while the Mac stays on.
- **Closed-Lid mode:** while a session runs, the Mac stays awake with the lid closed. No external display, keyboard or mouse is needed. Normal sleep is restored when the session ends, when Vigil quits, and on the next launch after a crash.
- **Virtual display:** a software monitor built on CoreGraphics' `CGVirtualDisplay`. Resolutions go from 1280×800 to 4K, with optional HiDPI (Retina) at 30 or 60 Hz. There are three modes:
  - **Automatic** connects only while the Mac is headless, meaning the lid is closed and no other display is attached. It disconnects the moment you open the lid or plug in a monitor, so your cursor never wanders onto an invisible screen.
  - **Always On** keeps it connected next to your other displays.
  - **Off**.
- **Power-aware:** by default Vigil only keeps the Mac awake on a power adapter. On battery the session pauses and the Mac sleeps normally, even with the lid closed. It resumes when you plug back in.
- **Remote Access panel:** shows whether Screen Sharing and Remote Login (SSH) are on and copies your `vnc://your-mac.local` address.
- **Native look:** cards in the style of Control Center, your system accent color, and Light and Dark mode. It also supports Launch at Login and automatic update checks against GitHub Releases.

## Download and install

Requires macOS 14 or later, on Apple silicon or Intel (universal binary).

1. Download `Vigil-<version>-mac.dmg` from the [latest release](https://github.com/duck28/vigil-for-mac/releases/latest).
2. Open the disk image and drag **Vigil** to **Applications**.
3. Open Vigil. The coffee cup in the menu bar is the app.

### The app is not signed or notarized

Release builds are ad-hoc signed. They aren't signed with an Apple Developer ID or notarized by Apple. When you open Vigil for the first time, Gatekeeper may say Apple could not verify it is free of malware:

1. Click **Done**.
2. Open **System Settings › Privacy & Security**, scroll down to the message about Vigil, and click **Open Anyway**.

You can also remove the quarantine flag in Terminal: `xattr -dr com.apple.quarantine /Applications/Vigil.app`.

## Remote access with the lid closed

1. In **System Settings › General › Sharing**, turn on **Screen Sharing**. Turn on **Remote Login** too if you want SSH.
2. In Vigil, turn on **Closed Lid** and start a session. Keep the Mac on its power adapter.
3. Leave **Virtual Display** on **Automatic**, which is the default.
4. Close the lid and connect with `vnc://your-mac.local`. From outside your network, use a VPN such as Tailscale.

### Administrator access for Closed-Lid mode

Keeping a closed Mac awake means changing `pmset disablesleep`, which needs root. By default macOS asks for an administrator password each time. You can avoid that under **Settings › Closed Lid › Passwordless switching**, which installs a sudoers rule at `/etc/sudoers.d/vigil`. The rule only permits `pmset -a disablesleep 0` and `pmset -a disablesleep 1` for your account, and it's validated with `visudo` before it's installed.

Install the helper if you use Closed-Lid mode on a laptop. Without it, Vigil can't restore sleep by itself when you unplug with the lid shut, because nobody can answer the password prompt.

## Build from source

Needs macOS 14 or later and the Xcode Command Line Tools (`xcode-select --install`). Xcode itself isn't required.

```bash
./build.sh
```

This builds a universal app (Apple silicon and Intel) at `build/Vigil.app` and a disk image at `build/Vigil.dmg`.

- `./build.sh debug` builds a debug app without the disk image.
- `./build.sh install` builds, copies the app to `/Applications` and opens it.
- `./build/Vigil.app/Contents/MacOS/Vigil --selftest` runs a live self-test. It checks the power assertion, the virtual display, Automatic mode and pausing on battery.
- `./build/Vigil.app/Contents/MacOS/Vigil --snapshot <dir>` renders the menu panel in Light and Dark mode to PNG.

## Code

| Part | File |
| --- | --- |
| App entry point & dev hooks | `Sources/Vigil/App/VigilApp.swift`, `DevTools.swift` |
| Central state, session & power policy | `Sources/Vigil/Core/AppState.swift` |
| Power assertions | `Sources/Vigil/Core/PowerAssertion.swift` |
| Closed-lid mode (`pmset disablesleep`, helper) | `Sources/Vigil/Core/ClosedLidController.swift` |
| Virtual display | `Sources/Vigil/Core/VirtualDisplayManager.swift`, `Sources/CGVirtualDisplayPrivate/` |
| Battery, lid, display & sharing state | `Sources/Vigil/Core/SystemMonitor.swift` |
| Update checks | `Sources/Vigil/Core/UpdateChecker.swift` |
| Menu bar panel & settings | `Sources/Vigil/Views/MenuPanel.swift`, `SettingsView.swift` |

## Notes

- `CGVirtualDisplay` is a private macOS API. BetterDisplay and DeskPad use the same one. It works on macOS 14 and later, but a future macOS release could change it.
- A closed Mac in a bag can overheat. Keep it ventilated.

## License

MIT. See [LICENSE](LICENSE).
