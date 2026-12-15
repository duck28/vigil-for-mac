<p align="center"><img src="Resources/Branding/vigil-icon.png" width="128" alt="Vigil"></p>

# Vigil for Mac

A native macOS menu bar app that keeps your Mac awake, as **Amphetamine** does, and adds a **BetterDisplay-style virtual display**, so you can close the lid and keep working on the Mac remotely. Written in Swift and SwiftUI.

## Features

- **Keep Awake sessions:** start one indefinitely or for a set time (5 minutes to 24 hours) from quick buttons. A live countdown shows the time left. The display stays on while the lid is open; you can let it sleep instead. Sessions also run on battery and end at a low-battery threshold (15% by default). Closing the lid during a session puts the Mac to sleep unless headless mode is on.
- **Headless mode:** turns a plugged-in MacBook into an always-on desktop, with or without a session. The Mac stays awake with the lid closed. When no built-in or external display is left, Vigil connects a virtual display and turns the built-in panel off, and it restores the built-in display when the lid opens or a monitor connects. Resolutions range from 1280×800 to 4K, with optional HiDPI at 30 or 60 Hz.
- **Power-aware:** on battery, headless mode is inactive and closing the lid always sleeps the Mac. Unplugging with the lid closed restores normal sleep at once.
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
2. Install the helper in **Settings › Headless**, plug in the power adapter, and turn on **Headless mode**.
3. Close the lid and connect with `vnc://your-mac.local`. From outside your network, use a VPN such as Tailscale.

### Administrator access for headless mode

Headless mode requires the helper in **Settings › Headless › Passwordless switching**. The helper allows only `pmset -a disablesleep 0` and `pmset -a disablesleep 1` for your account. Vigil checks that it can restore sleep before taking control of that setting and attempts recovery on its next launch after a crash.

If a previous installation left the system-wide override enabled, quit Vigil and run `sudo pmset -a disablesleep 0` to restore normal sleep.

## Build from source

Needs macOS 14 or later and the Xcode Command Line Tools (`xcode-select --install`). Xcode itself isn't required.

```bash
./build.sh
```

This builds a universal app (Apple silicon and Intel) at `build/Vigil.app` and a disk image at `build/Vigil.dmg`.

- `./build.sh debug` builds a debug app without the disk image.
- `./build.sh install` builds, copies the app to `/Applications` and opens it.
- `./scripts/test-sleep-policy.sh` checks the lid, power and display policy.
- `./build/Vigil.app/Contents/MacOS/Vigil --selftest` checks the power assertion, virtual display creation and pausing on battery without changing the system-wide sleep setting.
- `./build/Vigil.app/Contents/MacOS/Vigil --snapshot <dir>` renders the menu panel in Light and Dark mode to PNG.

## Code

| Part | File |
| --- | --- |
| App entry point & dev hooks | `Sources/Vigil/App/VigilApp.swift`, `DevTools.swift` |
| Central state, session & power policy | `Sources/Vigil/Core/AppState.swift` |
| Power assertions | `Sources/Vigil/Core/PowerAssertion.swift` |
| Headless lid sleep control (`pmset disablesleep`, helper) | `Sources/Vigil/Core/ClosedLidController.swift` |
| Virtual display | `Sources/Vigil/Core/VirtualDisplayManager.swift`, `Sources/CGVirtualDisplayPrivate/` |
| Battery, lid, display & sharing state | `Sources/Vigil/Core/SystemMonitor.swift` |
| Update checks | `Sources/Vigil/Core/UpdateChecker.swift` |
| Menu bar panel & settings | `Sources/Vigil/Views/MenuPanel.swift`, `SettingsView.swift` |

## Notes

- `CGVirtualDisplay` is a private macOS API. BetterDisplay and DeskPad use the same one. It works on macOS 14 and later, but a future macOS release could change it.
- A closed Mac in a bag can overheat. Keep it ventilated.

## License

MIT. See [LICENSE](LICENSE).
