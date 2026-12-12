# Vigil

A native SwiftUI menu-bar app that keeps your Mac awake (an Amphetamine alternative) and has a built-in virtual display (as in BetterDisplay) so you can work on the Mac remotely with the lid closed.

## Features

- **Keep Awake sessions:** run one indefinitely, for a set time (5 min to 24 h) or toggle it with the power button. A countdown and progress bar show the time left.
- **Allow display sleep:** the Mac stays on but the screen can turn off.
- **Closed-Lid mode:** while a session runs, `pmset disablesleep` is turned on so the Mac stays awake with the lid closed, even with no external display, keyboard or mouse. Normal sleep comes back when the session ends, when Vigil quits, and on the next launch if Vigil crashed.
- **Virtual display:** a software monitor made with CoreGraphics' `CGVirtualDisplay`. You can pick the resolution (1280×800 up to 4K), turn on HiDPI/Retina and choose 30 or 60 Hz.
  - It can **connect itself when the lid closes** and disconnect when the lid opens, so it never gets in your way. This can be limited to times when no physical external display is attached.
- **Remote Access panel:** shows whether Screen Sharing and SSH are on, copies the `vnc://host.local` address, and links to Sharing settings.
- **Low-battery cut-off** and **Open at login**.
- Light and dark mode follow the system. The accent color follows your system accent.

## Build

You need macOS 14 or later and the Swift toolchain. The Xcode Command Line Tools are enough.

```bash
./scripts/build-app.sh            # → build/Vigil.app
./scripts/build-app.sh --install  # also copies it to /Applications
```

Developer hooks:

```bash
build/Vigil.app/Contents/MacOS/Vigil --selftest          # assertion + virtual display smoke test
build/Vigil.app/Contents/MacOS/Vigil --snapshot ./shots  # render the panel in light/dark to PNG
```

## Remote access with the lid closed

1. In System Settings → General → Sharing, turn on **Screen Sharing** (and **Remote Login** too if you use SSH).
2. In Vigil, turn on **Closed Lid** and start a session.
3. Leave **Virtual Display → Connect automatically when the lid closes** on (it's the default).
4. Close the lid and connect with `vnc://your-mac.local`. To connect from outside your network, use Tailscale or a similar tool.

## Notes

- Changing `disablesleep` needs root. By default macOS asks for an administrator password each time. In Settings → Closed Lid you can install a **passwordless helper**: a sudoers rule at `/etc/sudoers.d/vigil` that only allows `pmset -a disablesleep 0` and `1` for your account. The rule is checked with `visudo` before it's installed, and you can remove it from the same screen.
- `CGVirtualDisplay` is a private API. It's the same one used by BetterDisplay and DeskPad, but Apple could change it, and it rules out the Mac App Store.
- The app is ad-hoc signed. To share it with other people, sign it with a Developer ID and notarize it.
