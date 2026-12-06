#!/usr/bin/env bash
# Exports the launcher (../launcher) into ../launcher/build/:
#   android  CrashLab.apk           signed with keystore/debug.keystore, same package
#                                   as the game, so it installs over it as an update
#   windows  CrashLab-Windows.zip   one CrashLab.exe (pack embedded)
#   linux    linux/crash-lab-launcher.x86_64   for tools/launcher_test.sh
# Usage: tools/build_launcher.sh [android] [windows] [linux]   (default: all)
# Release templates; the Android versionCode is LAUNCHER_VERSION + 1.
set -uo pipefail
source "$(dirname "$0")/_env.sh"
L="$(cd "$PROJECT_DIR/../launcher" && pwd)"
TARGETS="${*:-android windows linux}"
python3 "$PROJECT_DIR/tools/launcher_project.py" --check || exit 1
V="$(grep -oP 'const LAUNCHER_VERSION := \K\d+' "$L/launcher.gd")"
sed -i "s/^version\/code=.*/version\/code=$((V + 1))/; s/^version\/name=.*/version\/name=\"launcher-$V\"/" "$L/export_presets.cfg"
"$GODOT" --headless --path "$L" --import >/dev/null 2>&1
KEYSTORE="$PROJECT_DIR/keystore/debug.keystore"
export GODOT_ANDROID_KEYSTORE_RELEASE_PATH="$KEYSTORE"
export GODOT_ANDROID_KEYSTORE_RELEASE_USER="androiddebugkey"
export GODOT_ANDROID_KEYSTORE_RELEASE_PASSWORD="android"
SDK="${ANDROID_HOME:-$HOME/android-sdk}"
LOG="$(mktemp)"; trap 'rm -f "$LOG"' EXIT
for t in $TARGETS; do
  case "$t" in
    android) preset="Android"; out="$L/build/CrashLab.apk" ;;
    windows) preset="Windows"; out="$L/build/windows/CrashLab.exe" ;;
    linux)   preset="Linux";   out="$L/build/linux/crash-lab-launcher.x86_64" ;;
    *) echo "unknown target $t"; exit 1 ;;
  esac
  mkdir -p "$(dirname "$out")"; rm -f "$out"
  "$GODOT" --headless --path "$L" --export-release "$preset" "$out" >"$LOG" 2>&1
  if [ ! -s "$out" ] || grep -qE "^(ERROR|SCRIPT ERROR)" "$LOG"; then
    echo "LAUNCHER FAIL: $t"; grep -vE "JAVA|^Picked" "$LOG" | tail -20; exit 1
  fi
  if [ "$t" = android ]; then
    APKSIGNER="$(ls "$SDK"/build-tools/*/apksigner 2>/dev/null | sort -V | tail -1)"
    want=$(keytool -list -keystore "$KEYSTORE" -storepass android -alias androiddebugkey 2>/dev/null \
      | grep -o "SHA-256): .*" | cut -d' ' -f2 | tr -d ':' | tr 'A-F' 'a-f')
    got=$("$APKSIGNER" verify --print-certs "$out" 2>/dev/null | grep -m1 "SHA-256 digest" | awk '{print $NF}')
    [ -n "$want" ] && [ "$want" = "$got" ] || { echo "LAUNCHER FAIL: APK not signed with keystore/debug.keystore"; exit 1; }
  fi
  if [ "$t" = windows ]; then
    rm -f "$L/build/CrashLab-Windows.zip"
    (cd "$L/build/windows" && zip -q -9 "$L/build/CrashLab-Windows.zip" CrashLab.exe)
    out="$L/build/CrashLab-Windows.zip"
  fi
  echo "LAUNCHER PASS: $t -> $out ($(( $(stat -c %s "$out") / 1048576 )) MB)"
done
