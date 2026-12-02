#!/bin/bash
set -euo pipefail
task_root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$task_root"

# The app runs on Intel Touch Bar Macs and Apple Silicon hosts with an
# external Touch Bar. Both SDK targets are built on either architecture.
swift build -c release --arch arm64 --arch x86_64
task_bin="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)"
task_app="$task_root/bin/MagpieTouchBar.app"
mkdir -p "$task_app/Contents/MacOS" "$task_app/Contents/Resources"
cp "$task_bin/MagpieTouchBar" "$task_app/Contents/MacOS/MagpieTouchBar"
cp "$task_root/Resources/Info.plist" "$task_app/Contents/Info.plist"
cp "$task_root/Sources/MagpieTouchBar/Resources/MagpieTray.png" "$task_app/Contents/Resources/MagpieTray.png"
codesign --force --sign - "$task_app"
echo "已构建：$task_app"
