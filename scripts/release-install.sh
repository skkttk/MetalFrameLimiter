#!/bin/zsh
set -eu

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
APPS_DIR="$HOME/Library/Containers/io.playcover.PlayCover/Applications"
APP="${MFL_GAME_APP:-$(find "$APPS_DIR" -maxdepth 1 -name '*.app' -print -quit)}"
if [[ -z "$APP" || ! -d "$APP" ]]; then
  echo "No PlayCover game app found under:"
  echo "  $APPS_DIR"
  exit 1
fi
APP_BUNDLE="$(basename "$APP" .app)"
STORE="$HOME/Library/Containers/io.playcover.PlayCover/PlayTools/UserPlugins/$APP_BUNDLE"
CONTROL_DIR="$HOME/Library/Containers/io.playcover.PlayCover/MetalFrameLimiter"
PLUGIN_NAME="MetalFrameLimiter.dylib"
MENU_APP="MetalFrameLimiterMenu.app"

if pgrep -x Yuanshen >/dev/null 2>&1; then
  echo "Yuanshen is running. Quit the game completely before installing."
  exit 1
fi
if [[ ! -d "$APP" ]]; then
  echo "PlayCover Genshin app not found:"
  echo "  $APP"
  exit 1
fi
if [[ ! -f "$ROOT_DIR/$PLUGIN_NAME" || ! -d "$ROOT_DIR/$MENU_APP" ]]; then
  echo "Release files are incomplete: expected $PLUGIN_NAME and $MENU_APP."
  exit 1
fi

mkdir -p "$STORE" "$APP/Frameworks/UserPlugins" "$CONTROL_DIR"
cp "$ROOT_DIR/$PLUGIN_NAME" "$STORE/$PLUGIN_NAME"
cp "$ROOT_DIR/$PLUGIN_NAME" "$APP/Frameworks/UserPlugins/$PLUGIN_NAME"
xattr -d com.apple.quarantine "$STORE/$PLUGIN_NAME" 2>/dev/null || true
xattr -d com.apple.quarantine "$APP/Frameworks/UserPlugins/$PLUGIN_NAME" 2>/dev/null || true
codesign --force --sign - "$STORE/$PLUGIN_NAME" >/dev/null
codesign --force --sign - "$APP/Frameworks/UserPlugins/$PLUGIN_NAME" >/dev/null

pkill -x MetalFrameLimiterMenu >/dev/null 2>&1 || true
rm -f "$CONTROL_DIR/game.sock" "$CONTROL_DIR/ui.sock" "$CONTROL_DIR/helper_launch.json"
ditto "$ROOT_DIR/$MENU_APP" "$CONTROL_DIR/$MENU_APP"
xattr -dr com.apple.quarantine \
  "$CONTROL_DIR/$MENU_APP" 2>/dev/null || true
codesign --force --deep --sign - "$CONTROL_DIR/$MENU_APP" >/dev/null

rm -f "$CONTROL_DIR/target_fps" "$CONTROL_DIR/selected_fps.txt" \
      "$CONTROL_DIR/press_behavior_mode.txt" \
      "$CONTROL_DIR/max_press_duration_ms.txt" \
      "$CONTROL_DIR/long_hold_enabled.txt" \
      "$CONTROL_DIR/long_hold_duration_ms.txt" \
      "$CONTROL_DIR/short_press_enabled.txt" \
      "$CONTROL_DIR/short_press_duration_ms.txt" \
      "$CONTROL_DIR/keyboard_shortcut.txt" \
      "$CONTROL_DIR/gamepad_binding.txt" \
      "$CONTROL_DIR/gamepad_shortcut_enabled.txt" \
      "$CONTROL_DIR/gamepad_captured_button.txt" \
      "$CONTROL_DIR/gamepad_capture_request.txt" \
      "$CONTROL_DIR/keyboard_capture_request.txt" \
      "$CONTROL_DIR/gamepad_event_probe.txt" \
      "$CONTROL_DIR/gamepad_event_probe.log" \
      "$CONTROL_DIR/status.txt"

if [[ ! -e "$CONTROL_DIR/config.json" ]]; then
cat > "$CONTROL_DIR/config.json" <<'JSON'
{
  "schemaVersion": 2,
  "selected_fps": 10,
  "behavior_mode": 0,
  "max_ms": 200,
  "long_hold": true,
  "long_hold_ms": 200,
  "gamepad": "(none)",
  "gamepad_shortcut_enabled": false,
  "keyboard": "(none)",
  "keyboard_shortcut_enabled": false,
  "keyboard_code": 0,
  "keyboard_mods": 0,
  "diagnostics": false
}
JSON
fi

echo "Metal Frame Limiter installed."
echo "Start Genshin from PlayCover."
echo
echo "If using keyboard shortcuts, grant Input Monitoring/Accessibility to the game App"
echo "in System Settings → Privacy & Security."
