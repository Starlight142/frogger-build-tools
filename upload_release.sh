#!/usr/bin/env bash
# Publish Evolution X 11.13 (frogger) release assets to GitHub Releases.
# Usage: ./upload_release.sh [repo, default: Starlight142/frogger-evolutionx] [tag, default: v11.13-20261201]
set -euo pipefail

REPO="${1:-Starlight142/frogger-evolutionx}"
TAG="${2:-v11.13-20261201}"
TITLE="Evolution X 11.13 for Nothing Phone (4a) (frogger) - 2026-12-01"
REL_DIR="/run/media/zhuu/SSD500Gb/release-20261201"
ZIP="EvolutionX-16.0-20261201-frogger-11.13-Unofficial.zip"

if ! command -v gh >/dev/null 2>&1; then
  echo "Error: GitHub CLI (gh) is not installed." >&2
  echo "Install it first: sudo dnf install -y gh" >&2
  exit 1
fi

if ! gh auth status >/dev/null 2>&1; then
  echo "Error: Not logged in to GitHub CLI." >&2
  echo "Run: gh auth login" >&2
  exit 1
fi

# Create the repository if it does not exist yet
if ! gh repo view "$REPO" >/dev/null 2>&1; then
  echo "Repository $REPO not found. Creating public repository..."
  gh repo create "$REPO" --public --description "Unofficial Evolution X 11.13 builds for Nothing Phone (4a) (frogger)" --add-readme
fi

ASSETS=(
  "$REL_DIR/recovery.img"
  "$REL_DIR/boot.img"
  "$REL_DIR/init_boot.img"
  "$REL_DIR/${ZIP}.001"
  "$REL_DIR/${ZIP}.002"
  "$REL_DIR/SHA256SUMS.txt"
)

for f in "${ASSETS[@]}"; do
  if [ ! -s "$f" ]; then
    echo "Missing asset: $f" >&2
    exit 1
  fi
done

if gh release view "$TAG" --repo "$REPO" >/dev/null 2>&1; then
  echo "Release $TAG already exists on $REPO — uploading/clobbering assets..."
  gh release upload "$TAG" "${ASSETS[@]}" --repo "$REPO" --clobber
  gh release edit "$TAG" --repo "$REPO" --title "$TITLE" --notes-file "$REL_DIR/RELEASE_NOTES.md"
else
  echo "Creating release $TAG on $REPO and uploading assets (~3.4 GiB total)..."
  gh release create "$TAG" "${ASSETS[@]}" \
    --repo "$REPO" \
    --title "$TITLE" \
    --notes-file "$REL_DIR/RELEASE_NOTES.md"
fi

echo ""
echo "Published! Release URL:"
gh release view "$TAG" --repo "$REPO" --json url --jq .url
