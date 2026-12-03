# Trackey

Use your Mac keyboard as a trackpad replacement.

Hold **Ctrl+Option+Command** to enter mode:

| Input | Action |
| --- | --- |
| Roll fingers over letter keys | Swipe desktop left/right (one per gesture) |
| Hold arrow keys | Move the mouse pointer (ramps up while held) |
| Return | Left click |
| Right Shift | Right click |

The menu bar keyboard icon shows whether mode is on.

## Requirements

macOS 13+ and Xcode Command Line Tools (`xcode-select --install`).

## Install

```sh
./install.sh                  # installs to /Applications
./install.sh ~/Applications   # per-user alternative
```

Launch Trackey, then allow it in System Settings → Privacy & Security → Accessibility. The app retries until access is granted, no relaunch needed.

## Build

```sh
./build.sh
```

## Notes

- Desktop switching uses the private SkyLight API and may break on future macOS releases.
- The app is ad-hoc signed; rebuilding may require re-granting Accessibility.
- While in mode, Ctrl+Option+Command and all other keys are swallowed so nothing types.
