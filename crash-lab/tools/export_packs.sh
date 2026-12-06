#!/usr/bin/env bash
# Exports the game as resource packs for the launcher, plus their manifest:
#   build/packs/crash-lab-{android,windows,linux}.pck  and  build/packs/manifest.json
# Usage: tools/export_packs.sh "<release notes>"   (env PACK_PLATFORMS to limit,
# default "android windows linux"). The manifest lists each pack's size and
# SHA-256, the game's autoloads and main scene (the launcher creates them), the
# engine version and the oldest launcher that can run this build.
set -uo pipefail
source "$(dirname "$0")/_env.sh"
NOTES="${1:-}"
OUT="$PROJECT_DIR/build/packs"
PLATFORMS="${PACK_PLATFORMS:-android windows linux}"
mkdir -p "$OUT"; rm -f "$OUT"/*.pck "$OUT"/manifest.json
python3 "$PROJECT_DIR/tools/launcher_project.py" --check || exit 1
run_godot --import >/dev/null 2>&1
declare -A PRESET=( [android]="Android" [windows]="Windows" [linux]="LinuxQA" )
for p in $PLATFORMS; do
  f="$OUT/crash-lab-$p.pck"
  run_godot --export-pack "${PRESET[$p]}" "$f" >"$OUT/export-$p.log" 2>&1
  if [ ! -s "$f" ]; then echo "PACKS FAIL: $p"; tail -20 "$OUT/export-$p.log"; exit 1; fi
  if grep -qE "^(ERROR|SCRIPT ERROR)" "$OUT/export-$p.log"; then
    echo "PACKS FAIL: errors exporting $p"; grep -E "^(ERROR|SCRIPT ERROR)" "$OUT/export-$p.log" | head; exit 1
  fi
done
BUILD="$(git -C "$PROJECT_DIR" rev-list --count HEAD)"
PACK_PLATFORMS="$PLATFORMS" NOTES="$NOTES" BUILD="$BUILD" OUT="$OUT" PROJECT_DIR="$PROJECT_DIR" python3 - <<'PY'
import hashlib, json, os, re, subprocess
proj = open(os.path.join(os.environ["PROJECT_DIR"], "project.godot")).read()
def setting(key):
    m = re.search(r'(?m)^' + re.escape(key) + r'="([^"]*)"', proj)
    return m.group(1) if m else ""
autoload = re.search(r'(?ms)^\[autoload\]\n(.*?)(?=^\[)', proj)
autoloads = []
for line in (autoload.group(1) if autoload else "").splitlines():
    m = re.match(r'(\w+)="\*?([^"]+)"', line.strip())
    if m:
        autoloads.append([m.group(1), m.group(2)])
launcher_gd = open(os.path.join(os.environ["PROJECT_DIR"], "..", "launcher", "launcher.gd")).read()
launcher_version = int(re.search(r"const LAUNCHER_VERSION := (\d+)", launcher_gd).group(1))
launcher_py = open(os.path.join(os.environ["PROJECT_DIR"], "tools", "launcher_project.py")).read()
launcher_min = int(re.search(r"(?m)^LAUNCHER_MIN = (\d+)", launcher_py).group(1))
version = setting("config/version")
build = int(os.environ["BUILD"])
packs = {}
for p in os.environ["PACK_PLATFORMS"].split():
    name = f"crash-lab-{p}.pck"
    path = os.path.join(os.environ["OUT"], name)
    data = open(path, "rb").read()
    packs[p] = {"file": name, "size": len(data), "sha256": hashlib.sha256(data).hexdigest()}
manifest = {
    "format": 1,
    "version": version,
    "build": build,
    "tag": f"v{version}-b{build}",
    "engine": "4.4.1",
    "launcher_min": launcher_min,
    "launcher_latest": launcher_version,
    "notes": os.environ["NOTES"],
    "main_scene": setting("run/main_scene"),
    "autoloads": autoloads,
    "packs": packs,
}
json.dump(manifest, open(os.path.join(os.environ["OUT"], "manifest.json"), "w"), indent=1)
print("PACKS PASS: v%s build %d (%s)" % (version, build,
      ", ".join("%s %.1f MB" % (k, v["size"] / 1048576) for k, v in packs.items())))
PY
