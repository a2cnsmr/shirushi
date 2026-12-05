#!/bin/zsh
# Swift Package から Shirushi.app を組み立てる（アドホック署名。配布用ではない）
set -euo pipefail
cd "$(dirname "$0")/.."
CONFIG=${1:-release}
swift build -c "$CONFIG" --product Shirushi
BIN="$(swift build -c "$CONFIG" --show-bin-path)/Shirushi"
APP=build/Shirushi.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Shirushi"
cp AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp Resources/Info.plist "$APP/Contents/Info.plist"
codesign --force --sign - "$APP"
echo "built: $PWD/$APP"
