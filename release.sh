#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT"

if [[ $# -lt 1 ]]; then
  echo "Usage: ./release.sh <version> [release-notes]" >&2
  echo "Example: ./release.sh 1.0.1 \"修复翻译换行并优化设置界面\"" >&2
  exit 1
fi

NEW_VERSION="${1#v}"
NOTES="${2:-Release v${NEW_VERSION}}"
TAG="v${NEW_VERSION}"
REPO="vancats/van-quick-bar"

if ! [[ "$NEW_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "Invalid version format: $NEW_VERSION (expected X.Y.Z)" >&2
  exit 1
fi

echo "$NEW_VERSION" > "$ROOT/VERSION"
echo "==> Building QuickBar v${NEW_VERSION} (self-test + zip + dmg)..."
"$ROOT/build.sh" --self-test --zip --dmg

ZIP_PATH="$ROOT/dist/QuickBar.zip"
SHA_PATH="$ROOT/dist/QuickBar.zip.sha256"
MANIFEST_PATH="$ROOT/dist/latest.json"
SHA256_VAL="$(awk '{print $1}' "$SHA_PATH")"

python3 - "$NEW_VERSION" "$TAG" "$NOTES" "$REPO" "$SHA256_VAL" "$MANIFEST_PATH" <<'PY'
import json, sys
ver, tag, notes, repo, sha, out = sys.argv[1:]
manifest = {
    "version": ver,
    "tag": tag,
    "notes": notes,
    "zipUrl": f"https://github.com/{repo}/releases/download/{tag}/QuickBar.zip",
    "sha256": sha,
}
with open(out, "w", encoding="utf-8") as f:
    json.dump(manifest, f, indent=2, ensure_ascii=False)
    f.write("\n")
PY
echo "Generated $MANIFEST_PATH"

# Commit VERSION if changed
if ! git diff --quiet VERSION; then
  git add VERSION
  git commit -m "chore: bump version to ${TAG}"
fi

# Ensure git working tree has no uncommitted tracked changes before tagging
if ! git diff --quiet; then
  echo "Working tree has uncommitted changes; please commit them before releasing." >&2
  exit 1
fi

if ! git rev-parse "$TAG" >/dev/null 2>&1; then
  git tag -a "$TAG" -m "$NOTES"
fi

echo "==> Pushing main and tag ${TAG}..."
git push origin main
git push origin "$TAG"

CRED="$(printf "protocol=https\nhost=github.com\n\n" | git credential fill)"
GH_PASS="$(printf "%s\n" "$CRED" | awk -F= '$1=="password"{print $2}')"
if [[ -z "$GH_PASS" ]]; then
  echo "Failed to read GitHub credential from macOS Keychain." >&2
  exit 1
fi

echo "==> Creating/updating GitHub Release ${TAG} on ${REPO}..."
PAYLOAD="$(python3 - "$TAG" "$NOTES" <<'PY'
import json, sys
print(json.dumps({
    "tag_name": sys.argv[1],
    "name": f"QuickBar {sys.argv[1]}",
    "body": sys.argv[2],
    "draft": False,
    "prerelease": False,
}, ensure_ascii=False))
PY
)"

TMP_JSON="$(mktemp)"
trap 'rm -f "$TMP_JSON"' EXIT

# Check if release already exists for tag
EXIST_CODE="$(curl -sS -o "$TMP_JSON" -w "%{http_code}" \
  -H "Authorization: Bearer $GH_PASS" \
  -H "Accept: application/vnd.github+json" \
  "https://api.github.com/repos/${REPO}/releases/tags/${TAG}")"

if [[ "$EXIST_CODE" == "200" ]]; then
  RELEASE_ID="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["id"])' "$TMP_JSON")"
  echo "Release ${TAG} already exists (id=${RELEASE_ID}), replacing assets..."
  # Delete existing assets with same names before re-uploading
  ASSET_IDS="$(python3 - "$TMP_JSON" <<'PY'
import json, sys
for a in json.load(open(sys.argv[1])).get("assets", []):
    if a.get("name") in ("QuickBar.zip", "QuickBar.zip.sha256", "latest.json"):
        print(a["id"])
PY
)"
  for aid in $ASSET_IDS; do
    curl -sS -X DELETE \
      -H "Authorization: Bearer $GH_PASS" \
      -H "Accept: application/vnd.github+json" \
      "https://api.github.com/repos/${REPO}/releases/assets/${aid}" >/dev/null
  done
else
  CREATE_CODE="$(curl -sS -o "$TMP_JSON" -w "%{http_code}" \
    -X POST \
    -H "Authorization: Bearer $GH_PASS" \
    -H "Accept: application/vnd.github+json" \
    "https://api.github.com/repos/${REPO}/releases" \
    -d "$PAYLOAD")"
  if [[ "$CREATE_CODE" != "201" ]]; then
    echo "Failed to create release (HTTP $CREATE_CODE):" >&2
    cat "$TMP_JSON" >&2
    exit 1
  fi
fi

UPLOAD_BASE="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["upload_url"].split("{")[0])' "$TMP_JSON")"

for asset in "$ZIP_PATH" "$SHA_PATH" "$MANIFEST_PATH"; do
  name="$(basename "$asset")"
  ctype="application/octet-stream"
  [[ "$name" == *.json ]] && ctype="application/json"
  echo "==> Uploading ${name}..."
  UP_CODE="$(curl -sS -o /dev/null -w "%{http_code}" \
    -X POST \
    -H "Authorization: Bearer $GH_PASS" \
    -H "Accept: application/vnd.github+json" \
    -H "Content-Type: ${ctype}" \
    --data-binary "@${asset}" \
    "${UPLOAD_BASE}?name=${name}")"
  if [[ "$UP_CODE" != "201" ]]; then
    echo "Failed to upload ${name} (HTTP ${UP_CODE})" >&2
    exit 1
  fi
done

HTML_URL="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["html_url"])' "$TMP_JSON")"
echo "Released ${TAG}: ${HTML_URL}"
