# W820NB Settings

[![Release](https://img.shields.io/github/v/release/flaviotoribio/w820nb-mac)](https://github.com/flaviotoribio/w820nb-mac/releases/latest)
[![Tests](https://github.com/flaviotoribio/w820nb-mac/actions/workflows/test.yml/badge.svg)](https://github.com/flaviotoribio/w820nb-mac/actions/workflows/test.yml)
[![macOS 13+](https://img.shields.io/badge/macOS-13%2B-blue)](#install)
[![License: MIT](https://img.shields.io/github/license/flaviotoribio/w820nb-mac)](LICENSE)

A macOS menu bar app for the settings of the **Edifier W820NB** headphones. No phone app needed.

This is an independent project, not affiliated with Edifier.

<img src="Support/Screenshots/menu.png" width="499" alt="The menu with the Mode Button submenu open">

## Install

1. Download `W820NB-Settings-<version>.zip` from the [releases page](https://github.com/flaviotoribio/w820nb-mac/releases), unzip it and move the app to Applications.
2. Open it. The app is unsigned, so the first time go to System Settings → Privacy & Security and click Open Anyway.
3. Allow Bluetooth access when asked.
4. Optional: to open it at login, add it in System Settings → General → Login Items.

The headphones must be connected to the Mac for audio. Runs on macOS 13 or later, on Apple silicon and Intel Macs.

## Supported devices

| | W820NB Plus | W820NB Double Gold | W820NB |
|---|:-:|:-:|:-:|
| Noise cancellation and ambient sound | ✓ | ✓ | ✓ |
| Noise cancellation off | ✓ | ✓ | |
| Ambient sound level (−3 to +3) | ✓ | ✓ | ✓ |
| Modes the mode button cycles through | ✓ | ✓ | |
| EQ presets: Classic, Pop, Classical, Rock | ✓ | ✓ | |
| Game mode | ✓ | ✓ | ✓ |
| Voice prompt volume | ✓ | ✓ | ✓ |
| Auto shutdown timer | ✓ | ✓ | |
| Battery level and renaming | ✓ | ✓ | ✓ |

The W820NB Triple Gold and Classic work too, with the settings they report. Anything a model doesn't have is greyed out. The Spatial Audio and Premium editions use a different chip and are not supported.

## Command line

The app also works from a terminal. Run it through `open` so macOS applies the app's Bluetooth permission:

```bash
open -W --stdout /dev/tty "/Applications/W820NB Settings.app" --args status
```

It shows the firmware version and MAC address too. Use `--args help` to list the commands. Quit the menu bar app first, only one app can talk to the headphones at a time.

## Building

Needs Xcode on macOS 13 or later. The build is universal (tested on Apple silicon only).

```bash
make [run|test|install|release|icon|clean]
```

To release: set the version in `Sources/W820NBKit/Version.swift`, commit, then push a matching tag (`v0.2.0`). GitHub builds and publishes the zip.

## License

[MIT](LICENSE)
