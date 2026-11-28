#!/bin/zsh
set -eu

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
PLIST="$ROOT_DIR/app/MetalFrameLimiterMenu-Info.plist"
VERSION="$(plutil -extract CFBundleShortVersionString raw "$PLIST")"
NAME="MetalFrameLimiter-$VERSION"
STAGE="$ROOT_DIR/release/$NAME"
ZIP="$ROOT_DIR/release/$NAME.zip"

"$ROOT_DIR/scripts/package-playcover.sh" >/dev/null
rm -rf "$STAGE" "$ZIP"
mkdir -p "$STAGE"
cp "$ROOT_DIR/dist/PlayCoverUserPlugins/MetalFrameLimiter.dylib" "$STAGE/"
ditto "$ROOT_DIR/dist/MetalFrameLimiterMenu.app" "$STAGE/MetalFrameLimiterMenu.app"
cp "$ROOT_DIR/scripts/release-install.sh" "$STAGE/Install.command"
cp "$ROOT_DIR/scripts/release-uninstall.sh" "$STAGE/Uninstall.command"
chmod +x "$STAGE/Install.command" "$STAGE/Uninstall.command"
cp "$ROOT_DIR/README.md" "$STAGE/README.md"
cp "$ROOT_DIR/README.en.md" "$STAGE/README.en.md"
cp "$ROOT_DIR/NOTES.md" "$STAGE/NOTES.md"
cp "$ROOT_DIR/NOTES.en.md" "$STAGE/NOTES.en.md"
cp "$ROOT_DIR/image.png" "$STAGE/image.png"
cp "$ROOT_DIR/LICENSE" "$STAGE/LICENSE"
find "$STAGE" -name '.DS_Store' -delete
(cd "$ROOT_DIR/release" && zip -qr "$NAME.zip" "$NAME")
echo "$ZIP"
