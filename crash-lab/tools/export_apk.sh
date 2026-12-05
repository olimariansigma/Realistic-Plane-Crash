#!/usr/bin/env bash
# Quality gate 3: export a signed APK. Usage: tools/export_apk.sh [debug|release]
# Release signing needs GODOT_ANDROID_KEYSTORE_RELEASE_{PATH,USER,PASSWORD} in the env.
set -uo pipefail
source "$(dirname "$0")/_env.sh"
MODE="${1:-debug}"
OUT="$PROJECT_DIR/build/crash-lab-$MODE.apk"
SDK="${ANDROID_HOME:-$HOME/android-sdk}"
LOG="$(mktemp)"; trap 'rm -f "$LOG"' EXIT
mkdir -p "$PROJECT_DIR/build"; rm -f "$OUT"

# Debug builds are always signed with the key committed in keystore/, so an
# APK from any machine installs as an update over the last one. (A key made
# per machine made Android refuse every update: "package conflicts with an
# existing package".) It is a debug key with the public default password.
KEYSTORE="$PROJECT_DIR/keystore/debug.keystore"
if [ "$MODE" = "debug" ]; then
  [ -f "$KEYSTORE" ] || { echo "EXPORT FAIL: $KEYSTORE missing"; exit 1; }
  export GODOT_ANDROID_KEYSTORE_DEBUG_PATH="$KEYSTORE"
  export GODOT_ANDROID_KEYSTORE_DEBUG_USER="androiddebugkey"
  export GODOT_ANDROID_KEYSTORE_DEBUG_PASSWORD="android"
fi

run_godot "--export-$MODE" "Android" "$OUT" >"$LOG" 2>&1; code=$?
grep -E "^(ERROR|WARNING)|error" "$LOG" | grep -v "JAVA_TOOL_OPTIONS" | head -20
if [ "$code" -ne 0 ] || [ ! -s "$OUT" ]; then echo "EXPORT FAIL (exit $code)"; cat "$LOG" | tail -20; exit 1; fi

APKSIGNER="$(ls "$SDK"/build-tools/*/apksigner 2>/dev/null | sort -V | tail -1)"
if [ -n "$APKSIGNER" ]; then
  "$APKSIGNER" verify "$OUT" 2>/dev/null || { echo "EXPORT FAIL: signature does not verify"; exit 1; }
  if [ "$MODE" = "debug" ]; then
    want=$(keytool -list -keystore "$KEYSTORE" -storepass android -alias androiddebugkey 2>/dev/null \
      | grep -o "SHA-256): .*" | cut -d' ' -f2 | tr -d ':' | tr 'A-F' 'a-f')
    got=$("$APKSIGNER" verify --print-certs "$OUT" 2>/dev/null | grep -m1 "SHA-256 digest" | awk '{print $NF}')
    [ -n "$want" ] && [ "$want" = "$got" ] || { echo "EXPORT FAIL: APK not signed with keystore/debug.keystore ($got)"; exit 1; }
  fi
fi
SIZE_MB=$(( $(stat -c %s "$OUT") / 1048576 ))
echo "EXPORT PASS: $OUT (${SIZE_MB} MB, budget 150 MB)"
[ "$SIZE_MB" -le 150 ] || { echo "EXPORT FAIL: over size budget"; exit 1; }
