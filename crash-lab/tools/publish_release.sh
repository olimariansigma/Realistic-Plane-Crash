#!/usr/bin/env bash
# Publishes a build as a GitHub release of the public game repo, where the
# launcher finds it (launcher.gd RELEASES_URL).
#   tools/publish_release.sh "<what's new>"
# Exports the Android and Windows game packs + manifest.json and the launcher
# (APK and Windows zip, so "latest" always carries a launcher to install), scans
# them for anything that looks like a key, then creates a GitHub release: as a
# draft first, published (and marked latest) only once every file is uploaded,
# so the launcher never sees a half-finished release.
# Env: RELEASES_REPO (default olimariansigma/Realistic-Plane-Crash). The release's tag
# points at the current commit, which must be pushed.
set -uo pipefail
source "$(dirname "$0")/_env.sh"
REPO="${RELEASES_REPO:-olimariansigma/Realistic-Plane-Crash}"
HEAD_SHA="$(git -C "$PROJECT_DIR" rev-parse HEAD)"
[ -n "$(git -C "$PROJECT_DIR" branch -r --contains "$HEAD_SHA" 2>/dev/null)" ] \
  || { echo "PUBLISH FAIL: push the current commit first (the release tag points at it)"; exit 1; }
[ -z "$(git -C "$PROJECT_DIR" status --porcelain)" ] \
  || { echo "PUBLISH FAIL: commit your changes first (the build number is the commit count)"; exit 1; }
NOTES="${1:?usage: publish_release.sh \"<notes>\"}"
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

TAG="$(python3 -c "import json,sys;print(json.load(open(sys.argv[1]))['tag'])" "$P/manifest.json")"
VERSION="$(python3 -c "import json,sys;print(json.load(open(sys.argv[1]))['version'])" "$P/manifest.json")"
if gh api "repos/$REPO/releases/tags/$TAG" >/dev/null 2>&1; then
  echo "PUBLISH FAIL: $TAG is already released (commit first: the build number is the commit count)"; exit 1
fi
BODY="$NOTES

---
Install once, then the launcher updates the game by itself:
- Android: CrashLab.apk (installs over an earlier Aircraft Crash Lab).
- Windows: CrashLab-Windows.zip, unzip and run CrashLab.exe (unsigned: More info > Run anyway).
The .pck files and manifest.json are for the launcher."
ID="$(gh api "repos/$REPO/releases" -f tag_name="$TAG" -f target_commitish="$HEAD_SHA" \
      -f name="Aircraft Crash Lab v$VERSION" \
      -f body="$BODY" -F draft=true --jq .id)" || { echo "PUBLISH FAIL: could not create the release"; exit 1; }
for f in "${FILES[@]}"; do
  name="$(basename "$f")"
  ok=0
  for attempt in 1 2 3 4; do
    if gh api -X POST "https://uploads.github.com/repos/$REPO/releases/$ID/assets?name=$name" \
         -H "Content-Type: application/octet-stream" --input "$f" --jq .name >/dev/null; then ok=1; break; fi
    sleep $((2 ** attempt))
  done
  [ "$ok" = 1 ] || { echo "PUBLISH FAIL: upload of $name (release $TAG left as a draft)"; exit 1; }
done
gh api -X PATCH "repos/$REPO/releases/$ID" -F draft=false -f make_latest=true --jq .html_url \
  || { echo "PUBLISH FAIL: could not publish the draft"; exit 1; }
# The launcher reads this exact URL: check it answers without a login.
curl -fsSL "https://github.com/$REPO/releases/latest/download/manifest.json" | grep -q "\"$TAG\"" \
  || { echo "PUBLISH FAIL: the public manifest URL does not serve $TAG (is the repo public?)"; exit 1; }
echo "PUBLISH PASS: $TAG"
