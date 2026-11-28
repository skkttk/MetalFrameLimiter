# Contributing

## Development requirements

- Apple Silicon Mac
- macOS 14 or later
- Xcode Command Line Tools
- PlayCover for integration testing
- A GameController-compatible controller for gamepad testing

## Build and test

```sh
make build
make test
make package
```

Outputs:

```text
build/MetalFrameLimiter.dylib
build/macfl
build/MetalFrameLimiterMenu.app
```

## Code organization

- `src/mfl_pacer.c`: monotonic present-throttling pacer.
- `src/mfl_control.m`: JSON-line Unix socket client/server.
- `src/mfl_paths.c`: control/config path resolution.
- `tests/macos/mfl_metal_hook.m`: PlayCover/Metal plugin.
- `tools/menu.m`: AppKit menu bar UI.
- `tools/macfl.c`: optional development CLI.

## Input rules

- Do not overwrite game-owned GameController handlers.
- Gamepad shortcut state is driven by `GCController.input` element events.
- Keyboard shortcut events use a listen-only `CGEventTap` and ignore autorepeat.
- Keep the render thread free of file I/O and logging.

## Pull requests

Include a behavior summary, test commands and results, controller model, and macOS/PlayCover versions. Do not submit anti-cheat bypasses or exploit automation.

## License

By contributing, you agree that your contribution is licensed under `GPL-3.0-only`.
