# W820NB Plus Settings

[![Release](https://img.shields.io/github/v/release/flaviotoribio/w820nb-plus-mac)](https://github.com/flaviotoribio/w820nb-plus-mac/releases/latest)
[![Tests](https://github.com/flaviotoribio/w820nb-plus-mac/actions/workflows/test.yml/badge.svg)](https://github.com/flaviotoribio/w820nb-plus-mac/actions/workflows/test.yml)
[![macOS 13+](https://img.shields.io/badge/macOS-13%2B-blue)](#install)
[![License: MIT](https://img.shields.io/github/license/flaviotoribio/w820nb-plus-mac)](LICENSE)

A macOS menu bar app for the settings of the **Edifier W820NB Plus** headphones. No phone app needed.

Only the W820NB Plus is supported. The other W820NB models work differently. This is an independent project, not affiliated with Edifier.

<img src="Support/Screenshots/menu.png" width="457" alt="The menu with the Mode Button submenu open">

## Install

1. Download `W820NB-Plus-Settings-<version>.zip` from the [releases page](https://github.com/flaviotoribio/w820nb-plus-mac/releases), unzip it and move the app to Applications.
2. Open it. The app is unsigned, so the first time go to System Settings → Privacy & Security and click Open Anyway.
3. Allow Bluetooth access when asked.
4. Optional: to open it at login, add it in System Settings → General → Login Items.

The headphones must be connected to the Mac for audio. Runs on macOS 13 or later, on Apple silicon and Intel Macs.

## Features

- Noise mode: noise cancellation off, noise cancellation, ambient sound
- Ambient sound level (−3 to +3)
- The modes the mode button cycles through, optionally restored on every connect
- EQ presets: Classic, Pop, Classical, Rock
- Game mode
- Voice prompt volume
- Battery level

## Command line

The app also works from a terminal. Run it through `open` so macOS applies the app's Bluetooth permission:

```bash
open -W --stdout /dev/tty "/Applications/W820NB Plus Settings.app" --args status
```

Use `--args help` to list the commands.

## Building

Needs Xcode on macOS 13 or later. The build is universal (tested on Apple silicon only).

```bash
make [run|test|install|release|icon|clean]
```

To release: set the version in `Sources/W820NBPlusKit/Version.swift`, commit, then push a matching tag (`v0.1.0`). GitHub builds and publishes the zip.

## License

[MIT](LICENSE)
