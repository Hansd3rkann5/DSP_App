#!/usr/bin/env bash
set -euo pipefail

swift build

APP_DIR=".build/DSPMenuBarApp.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"

rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR"
cp ".build/debug/DSPMenuBarApp" "$MACOS_DIR/DSPMenuBarApp"
cp "Info.plist" "$CONTENTS_DIR/Info.plist"
chmod +x "$MACOS_DIR/DSPMenuBarApp"

open "$APP_DIR"
