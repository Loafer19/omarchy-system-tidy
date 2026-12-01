#!/usr/bin/env bash
# lib.sh — shared plumbing for a plugin's tools/render-previews.sh. Source it
# from the vendored copy; do not run it:
#
#   source "$root/vendor/yoyo-ui/preview/lib.sh"
#   yoyo_preview_init throttle          # skips (exit 0) without qs / Omarchy's shell
#   trap 'rm -rf "$tmp"' EXIT
#   yoyo_preview_stage "$root"          # plugin + Omarchy shell + the KeyboardPanel stub
#   cp "$root/tests/preview/shell.qml" "$cfg/shell.qml"
#   yoyo_preview_render preview.png shell.qml PREVIEW_TAB=limits
#
# What stays in the plugin: its harness QML, its fake data, which images to
# render, and any extra setup around a render. Needs the caller's `out`
# (output directory) and the usual `set -euo pipefail`.
#
# Sets: shell_dir (Omarchy's shell), tmp (scratch dir), cfg ($tmp/cfg, the
# Quickshell config dir: Commons, Ui and plugin/).

# `out` is the caller's output directory.
# shellcheck disable=SC2154
yoyo_preview_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

# yoyo_preview_init TMP_NAME [TOOL...]: qs and every TOOL must be installed,
# and Omarchy's shell (OMARCHY_PATH, default /usr/share/omarchy) must have
# Commons and Ui. Otherwise print a SKIP line and exit 0 (CI, other distros).
yoyo_preview_init() {
  local name=$1 tool
  shift
  for tool in qs "$@"; do
    command -v "$tool" >/dev/null 2>&1 || { echo "SKIP  render-previews (no $tool)"; exit 0; }
  done
  shell_dir=${OMARCHY_PATH:-/usr/share/omarchy}/shell
  [[ -d $shell_dir/Ui && -d $shell_dir/Commons ]] || { echo "SKIP  render-previews (no Omarchy shell at $shell_dir)"; exit 0; }
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/$name-previews.XXXXXX")
  cfg=$tmp/cfg
}

# yoyo_preview_stage ROOT [TAR_ARG...]: lay out $cfg. Commons is Omarchy's;
# Ui is Omarchy's except KeyboardPanel, which is a layer-shell window that
# cannot map offscreen, so a stub draws the same card in a plain Item. The
# plugin is copied to $cfg/plugin without .git and preview*.png; extra
# arguments go to tar (e.g. --exclude='./docs').
yoyo_preview_stage() {
  local root=$1 f
  shift
  mkdir -p "$cfg/plugin" "$cfg/Ui"
  ln -s "$shell_dir/Commons" "$cfg/Commons"
  for f in "$shell_dir"/Ui/*; do ln -s "$f" "$cfg/Ui/"; done
  rm -f "$cfg/Ui/KeyboardPanel.qml"
  cp "$yoyo_preview_dir/KeyboardPanel.qml" "$cfg/Ui/KeyboardPanel.qml"
  tar -C "$root" --exclude=.git --exclude='./preview*.png' "$@" -cf - . | tar -C "$cfg/plugin" -xf -
}

# yoyo_preview_render FILE ENTRY [VAR=VALUE ...]: run `qs -p $cfg/ENTRY`
# offscreen with PREVIEW_OUT=$out/FILE (plus the VAR=VALUE pairs in its
# environment, PREVIEW_SCALE for the scale, default 2) and check it saved.
# ENTRY "." means the config dir itself.
yoyo_preview_render() {
  local name=$1 file=$out/$1 entry=$cfg/$2 log=$tmp/${1//\//_}.log
  shift 2
  [[ $entry == "$cfg/." ]] && entry=$cfg
  env "$@" PREVIEW_OUT="$file" QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software \
    QT_SCALE_FACTOR="${PREVIEW_SCALE:-2}" timeout 40 qs -p "$entry" > "$log" 2>&1 || true
  if grep -q '^.*saved ' "$log" && [[ -s $file ]]; then
    echo "saved $file"
  else
    echo "FAIL  render $name" >&2; tail -n 20 "$log" >&2; return 1
  fi
}
