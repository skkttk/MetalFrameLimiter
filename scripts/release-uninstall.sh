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
rm -f "$APP/Frameworks/UserPlugins/$PLUGIN_NAME"
rm -f "$STORE/$PLUGIN_NAME"
rm -rf "$CONTROL_DIR"
defaults delete io.playcover.MetalFrameLimiterMenu >/dev/null 2>&1 || true
rm -rf "$HOME/Library/Saved Application State/io.playcover.MetalFrameLimiterMenu.savedState" \
       "$HOME/Library/Caches/io.playcover.MetalFrameLimiterMenu"

echo "Metal Frame Limiter was removed."
echo "Remove its entries from Input Monitoring/Accessibility in System Settings if present."
