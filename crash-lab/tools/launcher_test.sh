#!/usr/bin/env bash
# End-to-end test of the launcher against a local release server (python http.server):
#   1. first start: downloads the pack, verifies it, plays the whole game (Autoplay)
#   2. same build again: "up to date", no download
#   3. newer build whose pack is corrupt: rejected, the old pack is kept
#   4. newer build, good pack: downloaded and installed
#   5. server gone: offline, the installed pack still plays
#   6. a build that needs a newer launcher: says so, keeps the installed game
#   7. a launcher with the game bundled, fresh install, offline: installs and plays it
#   8. a server with no release yet (404): says so, not "offline", game still playable
# Uses the exported Linux launcher (tools/build_launcher.sh linux) and the Linux
# game pack (tools/export_packs.sh). User data goes to a temporary XDG_DATA_HOME.
set -uo pipefail
source "$(dirname "$0")/_env.sh"
L="$(cd "$PROJECT_DIR/../launcher" && pwd)"
BIN="$L/build/linux/crash-lab-launcher.x86_64"
WORK="$(mktemp -d)"; SRV=""
cleanup() { [ -n "$SRV" ] && kill "$SRV" 2>/dev/null; rm -rf "$WORK"; }
trap cleanup EXIT
PACK_PLATFORMS=linux "$PROJECT_DIR/tools/export_packs.sh" "Launcher test build." >/dev/null || { echo "LAUNCHER TEST FAIL: packs"; exit 1; }
"$PROJECT_DIR/tools/build_launcher.sh" linux >/dev/null || { echo "LAUNCHER TEST FAIL: launcher build"; exit 1; }
mkdir -p "$WORK/www" "$WORK/data"
cp "$PROJECT_DIR/build/packs/crash-lab-linux.pck" "$PROJECT_DIR/build/packs/manifest.json" "$WORK/www/"
PORT=$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')
(cd "$WORK/www" && exec python3 -m http.server "$PORT" --bind 127.0.0.1 >/dev/null 2>&1) & SRV=$!
for _ in $(seq 50); do curl -s "http://127.0.0.1:$PORT/manifest.json" >/dev/null && break; sleep 0.1; done
# Exports read the export templates from the real data dir: keep it for them.
REAL_XDG="${XDG_DATA_HOME-}"
export XDG_DATA_HOME="$WORK/data"
URL="http://127.0.0.1:$PORT/"
fail() { echo "LAUNCHER TEST FAIL: $1"; grep -vE "JAVA|^Picked|^\s*$" "$WORK/log" | head -30; exit 1; }
# run <frames>: launcher only; it quits by itself after that many frames (60 a
# second), so its output is flushed (a process killed by timeout loses it).
run() { env CRASHLAB_RELEASES_URL="$URL" timeout 60 "$BIN" --headless --quit-after "$1" >"$WORK/log" 2>&1; }
edit() { python3 - "$WORK/www/manifest.json" "$@" <<'PY'
import json, sys
p = sys.argv[1]; m = json.load(open(p))
for kv in sys.argv[2:]:
    k, v = kv.split("=", 1)
    if k == "sha":
        m["packs"]["linux"]["sha256"] = v
    else:
        m[k] = int(v) if v.lstrip("-").isdigit() else v
json.dump(m, open(p, "w"))
PY
}

# 1. First start: download and play the whole game.
env CRASHLAB_RELEASES_URL="$URL" CRASHLAB_LAUNCHER_AUTOPLAY=1 CRASHLAB_AUTOPLAY=0 \
  timeout 900 "$BIN" --headless >"$WORK/log" 2>&1
grep -q "LAUNCHER: DOWNLOADING" "$WORK/log" || fail "1: no download on first start"
grep -q "LAUNCHER: READY | Updated to" "$WORK/log" || fail "1: pack not installed"
grep -q "AUTOPLAY PASS" "$WORK/log" || fail "1: the game did not play through"
# 2. Up to date.
run 480 || true
grep -q "LAUNCHER: READY | Up to date" "$WORK/log" || fail "2: not up to date"
grep -q "DOWNLOADING" "$WORK/log" && fail "2: downloaded again"
# 3. Newer build, corrupt pack.
OLD_SHA=$(python3 -c "import json;print(json.load(open('$WORK/www/manifest.json'))['packs']['linux']['sha256'])")
BUILD=$(python3 -c "import json;print(json.load(open('$WORK/www/manifest.json'))['build'])")
edit "build=$((BUILD + 1))" "version=9.9.9" "sha=0000"
run 720 || true
grep -q "damaged" "$WORK/log" || fail "3: corrupt pack not rejected"
grep -q "Playing the version you have" "$WORK/log" || fail "3: old pack not kept"
# 4. Newer build, good pack.
edit "sha=$OLD_SHA"
run 720 || true
grep -q "LAUNCHER: READY | Updated to v9.9.9" "$WORK/log" || fail "4: update not installed"
# 5. Offline, then play the installed pack.
kill "$SRV"; SRV=""
env CRASHLAB_RELEASES_URL="$URL" CRASHLAB_LAUNCHER_AUTOPLAY=1 timeout 40 "$BIN" --headless --quit-after 900 >"$WORK/log" 2>&1
grep -q "LAUNCHER: OFFLINE" "$WORK/log" || fail "5: not offline"
grep -q "LAUNCHER: STARTING" "$WORK/log" || fail "5: did not start the installed game"
grep -qE "^(SCRIPT ERROR|ERROR)" "$WORK/log" && fail "5: errors starting the game offline"
# 6. Needs a newer launcher.
(cd "$WORK/www" && exec python3 -m http.server "$PORT" --bind 127.0.0.1 >/dev/null 2>&1) & SRV=$!
for _ in $(seq 50); do curl -s "http://127.0.0.1:$PORT/manifest.json" >/dev/null && break; sleep 0.1; done
edit "build=$((BUILD + 2))" "launcher_min=99"
run 480 || true
grep -q "too old" "$WORK/log" || fail "6: old launcher not detected"
grep -q "DOWNLOADING" "$WORK/log" && fail "6: downloaded a build this launcher cannot run"
# 7. Bundled game, fresh install, no server.
kill "$SRV"; SRV=""
build() { if [ -n "$REAL_XDG" ]; then XDG_DATA_HOME="$REAL_XDG" "$@"; else env -u XDG_DATA_HOME "$@"; fi; }
build env BUNDLE=linux "$PROJECT_DIR/tools/build_launcher.sh" linux >/dev/null || fail "7: bundled launcher build"
export XDG_DATA_HOME="$WORK/data2"; mkdir -p "$XDG_DATA_HOME"
env CRASHLAB_RELEASES_URL="$URL" CRASHLAB_LAUNCHER_AUTOPLAY=1 timeout 60 "$BIN" --headless --quit-after 900 >"$WORK/log" 2>&1
grep -q "installed the bundled game" "$WORK/log" || fail "7: bundled game not installed"
grep -q "LAUNCHER: STARTING" "$WORK/log" || fail "7: did not start the bundled game"
grep -qE "^(SCRIPT ERROR|ERROR)" "$WORK/log" && fail "7: errors starting the bundled game"
# 8. Nothing published: the server answers 404.
mkdir -p "$WORK/empty"
(cd "$WORK/empty" && exec python3 -m http.server "$PORT" --bind 127.0.0.1 >/dev/null 2>&1) & SRV=$!
for _ in $(seq 50); do curl -s "http://127.0.0.1:$PORT/" >/dev/null && break; sleep 0.1; done
run 480 || true
grep -q "no newer version published yet" "$WORK/log" || fail "8: a 404 was not reported as nothing published"
grep -q "LAUNCHER: OFFLINE" "$WORK/log" && fail "8: a 404 was reported as offline"
kill "$SRV"; SRV=""
build "$PROJECT_DIR/tools/build_launcher.sh" linux >/dev/null || fail "7: rebuilding the plain launcher"
echo "LAUNCHER TEST PASS: first install + full playthrough, up to date, corrupt pack rejected, update, offline play, launcher too old, bundled game offline, nothing published yet"
