#!/bin/zsh
set -eu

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

if pgrep -x Yuanshen >/dev/null 2>&1; then
  echo "Yuanshen is running. Quit the game completely before uninstalling."
  exit 1
fi

pkill -x MetalFrameLimiterMenu >/dev/null 2>&1 || true

# Remove the plugin from both PlayCover plugin locations.
rm -f "$APP/Frameworks/UserPlugins/$PLUGIN_NAME"
rm -f "$STORE/$PLUGIN_NAME"

# Remove the menu app, legacy helper and every runtime/config file.
rm -f "$CONTROL_DIR/helper_launch.json" \
      "$CONTROL_DIR/game.sock" "$CONTROL_DIR/ui.sock" \
      "$CONTROL_DIR/config.json" "$CONTROL_DIR/status.txt" \
      "$CONTROL_DIR/target_fps" "$CONTROL_DIR/selected_fps.txt" \
      "$CONTROL_DIR/press_behavior_mode.txt" \
      "$CONTROL_DIR/max_press_duration_ms.txt" \
      "$CONTROL_DIR/long_hold_enabled.txt" \
      "$CONTROL_DIR/long_hold_duration_ms.txt" \
      "$CONTROL_DIR/keyboard_shortcut.txt" \
      "$CONTROL_DIR/gamepad_binding.txt" \
      "$CONTROL_DIR/gamepad_shortcut_enabled.txt" \
      "$CONTROL_DIR/keyboard_capture_request.txt" \
      "$CONTROL_DIR/gamepad_capture_request.txt" \
      "$CONTROL_DIR/gamepad_captured_button.txt" \
      "$CONTROL_DIR/gamepad_event_probe.txt" \
      "$CONTROL_DIR/gamepad_event_probe.log"
rm -rf "$CONTROL_DIR"

defaults delete io.playcover.MetalFrameLimiterMenu >/dev/null 2>&1 || true
defaults delete io.playcover.MFLInputTimingMonitor >/dev/null 2>&1 || true
rm -rf "$HOME/Library/Saved Application State/io.playcover.MetalFrameLimiterMenu.savedState" \
       "$HOME/Library/Saved Application State/io.playcover.MFLInputTimingMonitor.savedState" \
       "$HOME/Library/Caches/io.playcover.MetalFrameLimiterMenu" \
       "$HOME/Library/Caches/io.playcover.MFLInputTimingMonitor"

echo "Metal Frame Limiter was fully removed from the running configuration."
echo "TCC entries are managed by macOS and cannot be deleted by this script."
echo "If needed, remove MFL/原神 from:"
echo "  System Settings → Privacy & Security → Input Monitoring"
echo "  System Settings → Privacy & Security → Accessibility"
