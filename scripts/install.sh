#!/bin/bash
set -euo pipefail
task_root="$(cd "$(dirname "$0")/.." && pwd)"
task_magpie="${MAGPIE_BIN:-/Applications/magpie.app/Contents/MacOS/magpie}"
if [ ! -x "$task_magpie" ]; then task_magpie="$(command -v magpie)"; fi
if [ ! -x "$task_root/bin/MagpieTouchBar.app/Contents/MacOS/MagpieTouchBar" ]; then
    "$task_root/scripts/build.sh"
fi
"$task_magpie" plugin add "$task_root" </dev/null
