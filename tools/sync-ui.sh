#!/usr/bin/env bash
# sync-ui.sh — vendor omarchy-yoyo-ui into this plugin (vendor/yoyo-ui/).
#
# Copy this file to <plugin>/tools/sync-ui.sh. It always works on the plugin
# root (the parent of the directory it lives in). The library's ui/ lands in
# vendor/yoyo-ui/, its preview/ (KeyboardPanel stub, lib.sh for
# tools/render-previews.sh) in vendor/yoyo-ui/preview/.
#
#   tools/sync-ui.sh <ref>            vendor <ref> (tag such as v0.1.0, or a commit)
#   tools/sync-ui.sh --check          fail if vendor/yoyo-ui was edited by hand
#   tools/sync-ui.sh --check-upstream like --check, and also compare the files
#                                     with the pinned commit upstream (network)
#
# YOYO_UI_REPO overrides the source (URL or local path); default is
# https://github.com/Loafer19/omarchy-yoyo-ui.git
set -euo pipefail

repo=${YOYO_UI_REPO:-https://github.com/Loafer19/omarchy-yoyo-ui.git}
root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
dest="$root/vendor/yoyo-ui"

die() { echo "sync-ui: $*" >&2; exit 1; }

# sha256 of every vendored file except VERSION / MANIFEST, sorted, relative paths.
manifest() {
  (cd "$1" && find . -type f ! -name VERSION ! -name MANIFEST -printf '%P\n' | LC_ALL=C sort |
    while IFS= read -r f; do sha256sum -- "$f"; done)
}

# stage SRC DIR: what gets vendored from a checkout: ui/ at the top, preview/
# (absent before v0.4.0) under preview/.
stage() {
  mkdir -p "$2"
  cp -R "$1/ui/." "$2/"
  if [ -d "$1/preview" ]; then mkdir -p "$2/preview"; cp -R "$1/preview/." "$2/preview/"; fi
}

fetch() { # fetch REF DIR -> checks REF out in DIR (needs ui/)
  git clone --quiet --no-checkout -- "$repo" "$2" 2>/dev/null || die "cannot clone $repo"
  git -C "$2" -c advice.detachedHead=false checkout --quiet "$1" 2>/dev/null || die "no such ref: $1"
  [ -f "$2/ui/qmldir" ] || die "$1 has no ui/qmldir"
}

check() {
  if ! { [ -f "$dest/VERSION" ] && [ -f "$dest/MANIFEST" ]; }; then
    die "vendor/yoyo-ui is missing or was not created by sync-ui.sh"
  fi
  if ! diff -u "$dest/MANIFEST" <(manifest "$dest") >&2; then
    die "vendor/yoyo-ui differs from its MANIFEST: it was edited by hand. Change omarchy-yoyo-ui upstream and re-run tools/sync-ui.sh <ref>."
  fi
  echo "sync-ui: vendor/yoyo-ui OK ($(sed -n 's/^ref //p' "$dest/VERSION") $(sed -n 's/^commit //p' "$dest/VERSION" | cut -c1-12))"
}

case "${1:-}" in
  ""|-h|--help) sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
  --check) check ;;
  --check-upstream)
    check
    commit=$(sed -n 's/^commit //p' "$dest/VERSION")
    tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
    fetch "$commit" "$tmp/src"
    stage "$tmp/src" "$tmp/staged"
    diff -u <(manifest "$tmp/staged") "$dest/MANIFEST" >&2 || die "vendor/yoyo-ui does not match upstream commit $commit"
    echo "sync-ui: matches upstream $commit" ;;
  -*) die "unknown option $1" ;;
  *)
    ref=$1
    tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
    fetch "$ref" "$tmp/src"
    commit=$(git -C "$tmp/src" rev-parse HEAD)
    rm -rf "$dest"
    stage "$tmp/src" "$dest"
    printf 'ref %s\ncommit %s\nrepo %s\n' "$ref" "$commit" "$repo" > "$dest/VERSION"
    manifest "$dest" > "$dest/MANIFEST"
    echo "sync-ui: vendored $ref ($commit) into vendor/yoyo-ui"
    check ;;
esac
