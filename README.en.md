# Metal Frame Limiter (MFL)

[English](README.en.md) | [中文](README.md)

## Introduction

Metal Frame Limiter is a macOS **game frame-rate (FPS) limiter** for **PlayCover**. 
It controls the pacing of `CAMetalLayer.nextDrawable` in the game's Metal presentation path so the game runs at a chosen target frame rate, and it provides a menu bar control panel.

![Metal Frame Limiter menu bar control panel](image.png)

## Risks

- This is an unofficial project and is not affiliated with HoYoverse, PlayCover, or PlayTools.
- Injecting a plugin and changing presentation timing may violate the game's terms of service and carries account risk.
- Test with a disposable account or an offline environment first. You use this project at your own risk.
- This project does not provide anti-cheat bypasses, integrity-check bypasses, or account modification features.

## Features

- **Frame-rate limiting**: limits the game's frame rate by pacing `CAMetalLayer.nextDrawable`.
- **Control panel**: a menu bar app with quick presets, target FPS, and press behavior.
- **Keyboard shortcut**: requires Input Monitoring permission.
- **Gamepad shortcut**: uses `GCController.input` events.

## Requirements

- The game runs on the latest PlayCover Nightly with PlayTools injected.
- The game renders through `CAMetalLayer.nextDrawable`.
- No other plugin may already own or replace the same `nextDrawable` hook.

## Install and Uninstall

Download `MetalFrameLimiter-<version>.zip` from Releases and extract it, then:

- Double-click `Install.command` to install.
- Double-click `Uninstall.command` to uninstall.

The installer:

- Copies the dylib into PlayCover's `UserPlugins` directory.
- Copies the menu app into the `MetalFrameLimiter` control directory.
- Writes a default configuration.

When the game starts, the plugin and menu app run together.

The first time you use the keyboard shortcut, grant the game app Input Monitoring or Accessibility permission in System Settings → Privacy & Security.

Because the project uses an ad-hoc signature and is not notarized, running the installer on another Mac for the first time may require clicking “Open Anyway” at the bottom of System Settings → Privacy & Security.

The uninstaller removes the plugin, menu app, configuration, preferences, and caches. Input Monitoring permissions must be removed manually.

## Build from Source

Xcode Command Line Tools are required:

```sh
cd MetalFrameLimiter
make build
make test
make release
```

Outputs:

```text
build/MetalFrameLimiter.dylib
build/MetalFrameLimiterMenu.app
release/MetalFrameLimiter-<version>.zip
```

## Diagnostics

To troubleshoot, enable “Record diagnostic log” in the menu. The log is written to `MetalFrameLimiter/log/diagnostics.log` and can be opened from the menu with “View diagnostic file.”

## License

GPL-3.0-only. See [LICENSE](LICENSE).
