#!/usr/bin/env bash
# Render the marketplace/README preview offscreen with made-up data:
#   tools/render-previews.sh [OUT_DIR]      (default: the repo root)
# Runs the real Panel.qml in Quickshell (QT_QPA_PLATFORM=offscreen) against
# tests/preview/backend.sh, a fake read-only backend, so nothing from this
# machine (packages, paths, sizes) ends up in the image. Needs qs and the
# Omarchy shell (Commons, Ui); skips cleanly without them. Colors follow the
# active Omarchy theme.
# tmp, cfg and out are shared with vendor/yoyo-ui/preview/lib.sh.
# shellcheck disable=SC2034,SC2154
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
out=$(mkdir -p "${1:-$root}" && cd "${1:-$root}" && pwd)
# Skip checks, the config dir (Omarchy's Commons and Ui, the KeyboardPanel stub,
# a copy of this plugin) and the offscreen qs run come from the vendored
# yoyo-ui preview kit (vendor/yoyo-ui/preview/lib.sh); the image is ours.
# shellcheck source=/dev/null
source "$root/vendor/yoyo-ui/preview/lib.sh"
yoyo_preview_init tidy
trap 'rm -rf "$tmp"' EXIT
yoyo_preview_stage "$root"
cp "$root/tests/preview/backend.sh" "$cfg/plugin/scripts/backend.sh"
cp "$root/tests/preview/shell.qml" "$cfg/shell.qml"

yoyo_preview_render preview.png . PREVIEW_TAB=cleanup
mkdir -p "$out/docs"
yoyo_preview_render docs/snapshots.png . PREVIEW_TAB=disk PREVIEW_FILTER=snapshots
yoyo_preview_render docs/large-files.png . PREVIEW_TAB=disk PREVIEW_FILTER=files
