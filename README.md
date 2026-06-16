# iPhone Mirror Switcher

Quickly switch macOS iPhone Mirroring between multiple iPhones.

## Features

- 🔄 Switch iPhones with a single global hotkey (default: ⌘⇧1/2/3)
- 📱 Menu bar dropdown with device list
- ⚡ Visual feedback — icon color indicates status
- 🔍 Logs all operations to `~/Library/Logs/iPhoneMirrorSwitcher/`

## Requirements

- macOS 15.0 (Sequoia) or later
- Accessibility permission (granted on first launch)

## Install

```bash
swift build -c release
cp -r .build/release/iPhoneMirrorSwitcher /Applications/
```

Then grant Accessibility permission in System Settings → Privacy & Security → Accessibility.

## Usage

- Press ⌘⇧1/2/3 to switch to your configured devices
- Click the menu bar icon for the full device list
- Open Settings (⌘,) to configure device names and hotkeys

## Known Limitations

iPhone Mirroring has no public API. This tool uses Accessibility automation, which may break after macOS updates. If switching stops working, check the logs and verify Accessibility permission is still granted.
