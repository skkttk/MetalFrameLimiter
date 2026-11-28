# Metal Frame Limiter (MFL)

[English](README.en.md) | [中文](README.md)

## Introduction

Metal Frame Limiter is a macOS frame-rate limiter for **PlayCover / PlayTools**. It paces `CAMetalLayer.nextDrawable` in the game's Metal presentation path so the game acquires drawables at a chosen target frame rate, and it includes a menu bar control panel.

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

- The latest PlayCover and PlayTools.
- The game must render through `CAMetalLayer.nextDrawable`.
- No other plugin may already own or replace the same `nextDrawable` hook.
- Quit the game completely before installing, uninstalling, or testing.

## Install and Uninstall

Download `MetalFrameLimiter-<version>.zip` from Releases, extract it, then double-click `Install.command` to install or `Uninstall.command` to uninstall.

The installer copies the dylib into PlayCover's `UserPlugins` directory, copies the menu app into the `MetalFrameLimiter` control directory, and writes a default configuration.

The first time you use a keyboard shortcut, grant the game app Input Monitoring or Accessibility permission in System Settings → Privacy & Security.

Uninstalling removes the plugin, menu app, configuration, preferences, and caches. TCC permissions must be removed manually.

## Build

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
