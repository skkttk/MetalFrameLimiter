#!/bin/zsh
set -eu

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
OUTPUT_DIR="$ROOT_DIR/dist/PlayCoverUserPlugins"
OUTPUT="$OUTPUT_DIR/MetalFrameLimiter.dylib"
DIST_MENU_APP="$ROOT_DIR/dist/MetalFrameLimiterMenu.app"

"$ROOT_DIR/scripts/build.sh"
mkdir -p "$OUTPUT_DIR"
cp "$ROOT_DIR/build/MetalFrameLimiter.dylib" "$OUTPUT"
mkdir -p "$DIST_MENU_APP"
ditto "$ROOT_DIR/build/MetalFrameLimiterMenu.app" "$DIST_MENU_APP"
xattr -d com.apple.quarantine "$OUTPUT" 2>/dev/null || true
codesign --force --sign - "$OUTPUT" >/dev/null

file "$OUTPUT"
echo "PlayCover user plugin ready:"
echo "  $OUTPUT"
echo "Menu bar app ready:"
echo "  $DIST_MENU_APP"
echo "CLI/diagnostic tools are intentionally not part of the release package."
echo
echo "Quit Genshin, then run scripts/install-playcover-genshin.sh, or import"
echo "the dylib through PlayCover's Custom Plugins UI."
