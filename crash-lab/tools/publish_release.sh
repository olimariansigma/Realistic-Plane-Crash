#!/usr/bin/env bash
# Publishes a build to the "releases" branch of the public game repo, where the
# launcher finds it (launcher.gd UPDATES_URL, served by raw.githubusercontent.com):
#   tools/publish_release.sh "<notes>"
# Exports the Android and Windows game packs + manifest.json and the launcher
# (APK and Windows zip), scans them for anything that looks like a key, then
# commits to the branch and pushes:
#   manifest.json                      what the launcher reads
#   crash-lab-<platform>-b<build>.pck  named by build, so a CDN copy cached
#                                      before this publish never passes for it
#   launcher/CrashLab.apk, launcher/CrashLab-Windows.zip   installers, replaced
#                                      only when LAUNCHER_VERSION changed
# Packs of earlier builds leave the branch's tip (they stay in its history).
# (GitHub releases cannot be created from Claude's cloud sessions: this needs
# only a git push.)
# Env: RELEASES_BRANCH (default releases); COMMIT_TRAILER, extra lines for the
# branch commit's message.
set -uo pipefail
source "$(dirname "$0")/_env.sh"
BRANCH="${RELEASES_BRANCH:-releases}"
RAW="https://raw.githubusercontent.com/olimariansigma/Realistic-Plane-Crash"
NOTES="${1:?usage: publish_release.sh \"<notes>\"}"
[ -z "$(git -C "$PROJECT_DIR" status --porcelain)" ] \
  || { echo "PUBLISH FAIL: commit your changes first (the build number is the commit count)"; exit 1; }
L="$(cd "$PROJECT_DIR/../launcher" && pwd)"
P="$PROJECT_DIR/build/packs"
PACK_PLATFORMS="android windows" "$PROJECT_DIR/tools/export_packs.sh" "$NOTES" || exit 1
"$PROJECT_DIR/tools/build_launcher.sh" android windows || exit 1
FILES=("$P/manifest.json" "$P/crash-lab-android.pck" "$P/crash-lab-windows.pck"
       "$L/build/CrashLab.apk" "$L/build/CrashLab-Windows.zip")

# Nothing secret may leave: no keystore, no tokens or private keys in any file.
for f in "${FILES[@]}"; do
  if grep -aqE "res://keystore|debug\.keystore|BEGIN [A-Z ]*PRIVATE KEY|ghp_[A-Za-z0-9]{20}|github_pat_|AKIA[0-9A-Z]{16}|xox[baprs]-" "$f"; then
    echo "PUBLISH FAIL: $(basename "$f") contains something that looks like a key"; exit 1
  fi
done

field() { python3 -c "import json,sys;print(json.load(open(sys.argv[1])).get(sys.argv[2], 0))" "$1" "$2"; }
TAG="$(field "$P/manifest.json" tag)"
BUILD="$(field "$P/manifest.json" build)"
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
git -C "$W" init -q
git -C "$W" remote add origin "$(git -C "$PROJECT_DIR" remote get-url origin)"
if git -C "$W" fetch -q --depth 1 origin "$BRANCH" 2>/dev/null; then
  git -C "$W" checkout -q -b "$BRANCH" FETCH_HEAD
  if [ "$(field "$W/manifest.json" build)" -ge "$BUILD" ]; then
    echo "PUBLISH FAIL: build $BUILD is not newer than the published one (commit first)"; exit 1
  fi
else
  git -C "$W" checkout -q --orphan "$BRANCH"
fi
OLD_LAUNCHER=0
[ -f "$W/manifest.json" ] && OLD_LAUNCHER="$(field "$W/manifest.json" launcher_latest)"

rm -f "$W"/crash-lab-*.pck
for p in android windows; do cp "$P/crash-lab-$p.pck" "$W/crash-lab-$p-b$BUILD.pck"; done
python3 - "$P/manifest.json" "$W/manifest.json" <<'PY'
import json, sys
m = json.load(open(sys.argv[1]))
for p, pack in m["packs"].items():
    pack["file"] = "crash-lab-%s-b%d.pck" % (p, m["build"])
m["launcher_files"] = {"android": "launcher/CrashLab.apk", "windows": "launcher/CrashLab-Windows.zip"}
json.dump(m, open(sys.argv[2], "w"), indent="\t")
PY
NEW_LAUNCHER="$(field "$W/manifest.json" launcher_latest)"
if [ ! -f "$W/launcher/CrashLab.apk" ] || [ "$NEW_LAUNCHER" != "$OLD_LAUNCHER" ]; then
  mkdir -p "$W/launcher"
  cp "$L/build/CrashLab.apk" "$L/build/CrashLab-Windows.zip" "$W/launcher/"
fi
cat > "$W/README.md" <<EOF
# Aircraft Crash Lab: published builds

The launcher reads \`manifest.json\` here and downloads the game pack it names.

To install the launcher (once; it updates the game by itself after that):

- Android: [launcher/CrashLab.apk](launcher/CrashLab.apk) (installs over an earlier Aircraft Crash Lab)
- Windows: [launcher/CrashLab-Windows.zip](launcher/CrashLab-Windows.zip), unzip and run CrashLab.exe
  (unsigned: "More info", then "Run anyway")

Latest: $TAG. $NOTES
EOF
git -C "$W" add -A
git -C "$W" commit -q -m "Publish $TAG" -m "$NOTES" ${COMMIT_TRAILER:+-m "$COMMIT_TRAILER"} \
  || { echo "PUBLISH FAIL: commit"; exit 1; }
ok=0
for attempt in 1 2 3 4; do
  if git -C "$W" push -q origin "$BRANCH" 2>"$W/.push.log"; then ok=1; break; fi
  sleep $((2 ** attempt))
done
[ "$ok" = 1 ] || { echo "PUBLISH FAIL: push to $BRANCH"; cat "$W/.push.log"; exit 1; }
# The files must be served without a login (pinned to the commit: the branch
# URL can lag a few minutes behind the CDN).
SHA="$(git -C "$W" rev-parse HEAD)"
for _ in $(seq 20); do
  curl -fsSL "$RAW/$SHA/manifest.json" 2>/dev/null | grep -q "\"$TAG\"" && break
  sleep 3
done
curl -fsSL "$RAW/$SHA/manifest.json" | grep -q "\"$TAG\"" \
  || { echo "PUBLISH FAIL: $RAW/$SHA/manifest.json does not serve $TAG (is the repo public?)"; exit 1; }
curl -fsSI "$RAW/$SHA/crash-lab-android-b$BUILD.pck" >/dev/null \
  || { echo "PUBLISH FAIL: the Android pack is not downloadable"; exit 1; }
echo "PUBLISH PASS: $TAG on branch $BRANCH ($SHA)"
