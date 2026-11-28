#!/bin/zsh
set -eu

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="$ROOT_DIR/build"
SDK_PATH="$(xcrun --show-sdk-path)"
MENU_APP="$BUILD_DIR/MetalFrameLimiterMenu.app"
MENU_CONTENTS="$MENU_APP/Contents"
MENU_EXECUTABLE="$MENU_CONTENTS/MacOS/MetalFrameLimiterMenu"

mkdir -p "$BUILD_DIR"

clang \
  -std=c11 -O2 -Wall -Wextra -Werror \
  -isysroot "$SDK_PATH" \
  -I"$ROOT_DIR/include" \
  -c "$ROOT_DIR/src/mfl_pacer.c" \
  -o "$BUILD_DIR/mfl_pacer.o"

clang \
  -std=c11 -O2 -Wall -Wextra -Werror \
  -isysroot "$SDK_PATH" \
  -I"$ROOT_DIR/include" \
  -c "$ROOT_DIR/src/mfl_paths.c" \
  -o "$BUILD_DIR/mfl_paths.o"

clang \
  -fobjc-arc -fmodules -O2 -Wall -Wextra \
  -isysroot "$SDK_PATH" \
  -I"$ROOT_DIR/include" \
  -c "$ROOT_DIR/src/mfl_control.m" \
  -o "$BUILD_DIR/mfl_control.o"

clang \
  -std=c11 -O2 -Wall -Wextra -Werror \
  -isysroot "$SDK_PATH" \
  -I"$ROOT_DIR/include" \
  "$ROOT_DIR/tests/mfl_pacer_tests.c" \
  "$BUILD_DIR/mfl_pacer.o" \
  -o "$BUILD_DIR/mfl_pacer_tests"

clang \
  -fobjc-arc -fmodules -O2 -Wall -Wextra \
  -isysroot "$SDK_PATH" \
  -I"$ROOT_DIR/include" \
  -dynamiclib \
  -install_name @rpath/MetalFrameLimiter.dylib \
  "$ROOT_DIR/tests/macos/mfl_metal_hook.m" \
  "$BUILD_DIR/mfl_pacer.o" \
  "$BUILD_DIR/mfl_paths.o" \
  "$BUILD_DIR/mfl_control.o" \
  -framework Foundation \
  -framework AppKit \
  -framework QuartzCore \
  -framework Metal \
  -framework GameController \
  -framework Carbon \
  -o "$BUILD_DIR/MetalFrameLimiter.dylib"

clang \
  -std=c11 -O2 -Wall -Wextra -Werror \
  -isysroot "$SDK_PATH" \
  -I"$ROOT_DIR/include" \
  "$ROOT_DIR/tools/macfl.c" \
  "$BUILD_DIR/mfl_paths.o" \
  -o "$BUILD_DIR/macfl"

mkdir -p "$MENU_CONTENTS/MacOS"
clang \
  -fobjc-arc -fmodules -O2 -Wall -Wextra \
  -isysroot "$SDK_PATH" \
  -I"$ROOT_DIR/include" \
  "$ROOT_DIR/tools/menu.m" \
  "$BUILD_DIR/mfl_paths.o" \
  "$BUILD_DIR/mfl_control.o" \
  -framework Cocoa \
  -o "$MENU_EXECUTABLE"
cp "$ROOT_DIR/app/MetalFrameLimiterMenu-Info.plist" \
   "$MENU_CONTENTS/Info.plist"

codesign --force --sign - "$BUILD_DIR/MetalFrameLimiter.dylib" >/dev/null
codesign --force --deep --sign - "$MENU_APP" >/dev/null

echo "Built:"
echo "  $BUILD_DIR/mfl_pacer_tests"
echo "  $BUILD_DIR/MetalFrameLimiter.dylib"
echo "  $BUILD_DIR/macfl"
echo "  $MENU_APP"
