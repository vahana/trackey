# Trackey

Use your Mac keyboard as a trackpad replacement.

Hold **Ctrl+Option+Command** to enter mode:

| Input | Action |
| --- | --- |
| Roll fingers over letter keys | Swipe desktop left/right (one per gesture) |
| Hold arrow keys | Move the mouse pointer (ramps up while held) |
| Return | Left click |
| Hold Left Shift + arrows | Drag-select text; releasing Left Shift copies it (⌘C) |
| Right Shift | Right click |

You can also press ⌘C normally after leaving mode.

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

## Dev

```sh
./dev.sh
```

Builds `./trackey` and runs it in the terminal with logs, `Ctrl+C` to quit. Tuning env vars (`TRACKEY_*`) apply in CLI mode; add `--cli` to force terminal mode when running the binary inside the bundle.

## Notes

- Desktop switching uses the private SkyLight API and may break on future macOS releases.
- The app is ad-hoc signed; rebuilding may require re-granting Accessibility.
- While in mode, Ctrl+Option+Command and all other keys are swallowed so nothing types.
