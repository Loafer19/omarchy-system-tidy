#!/usr/bin/env bash
set -euo pipefail

# TIDY_ROOT only exists so tests/backend.sh can point the read-only system
# paths at a fixture tree; it is empty in normal use.
ROOT="${TIDY_ROOT:-}"
BASE_LIST="$ROOT/usr/share/omarchy/install/omarchy-base.packages"
OTHER_LIST="$ROOT/usr/share/omarchy/install/omarchy-other.packages"
PACMAN_LOG="$ROOT/var/log/pacman.log"

# Packages whose removal can leave the system unbootable, without sudo,
# without snapshots or without a desktop (owe: Omarchy 4.6 draws the desktop
# background and the lock screen's frames with it). Omarchy's own apps
# (folio, omaview, plain, omawrite, signed, ...) are not here: they come with
# Omarchy, so the package list leaves them out, and removing one leaves a
# working system. Never offered for removal and
# refused by packages-remove even if asked directly.
PROTECTED_RE='^(omarchy|omarchy-.+|omasnap|base|base-devel|filesystem|glibc|bash|coreutils|systemd|systemd-.+|dbus|dbus-.+|pacman|pacman-contrib|archlinux-keyring|expac|sudo|polkit|linux|linux-(lts|zen|hardened|rt)|linux(-lts|-zen|-hardened|-rt)?-headers|linux-firmware(-.+)?|.+-ucode|.+-dkms|dkms|mkinitcpio|mkinitcpio-.+|dracut|limine|limine-.+|grub|efibootmgr|snapper|snap-pac|btrfs-progs|cryptsetup|lvm2|plymouth|nvidia|nvidia-.+|lib32-nvidia-utils|mesa|lib32-mesa|vulkan-.+|hyprland|uwsm|quickshell|networkmanager|iwd|wpa_supplicant|greetd|sddm|pipewire|wireplumber|owe)$'

is_protected_pkg() {
  [[ "$1" =~ $PROTECTED_RE ]]
}

valid_pkg_name() {
  [[ "$1" =~ ^[a-zA-Z0-9@_+][a-zA-Z0-9@._+-]*$ ]]
}

defaults_set() {
  grep -hvE '^\s*#|^\s*$' "$BASE_LIST" "$OTHER_LIST" 2>/dev/null | sort -u || true
}

package_last_used() {
  local pkg="$1"
  local newest=0 atime f
  while IFS= read -r f; do
    [[ -f "$f" ]] || continue
    atime=$(stat -c %X "$f" 2>/dev/null || echo 0)
    [[ "$atime" -gt "$newest" ]] && newest=$atime
  done < <(pacman -Ql "$pkg" 2>/dev/null | awk '{print $2}' | grep -E '/s?bin/' || true)

  [[ "$newest" -eq 0 ]] && { echo "n/a"; return; }

  local days=$(( ($(date +%s) - newest) / 86400 ))
  [[ "$days" -le 0 ]] && echo "today" || echo "${days}d ago"
}

# last-used filled later via packages-last-used (pacman -Ql is slow).
# One expac call and one pass over pacman.log for the whole list (it used to
# be one expac + one grep of the whole log per package).
describe_packages() {
  local -a pkgs=()
  local pkg
  while read -r pkg; do
    [[ -n "$pkg" ]] && pkgs+=("$pkg")
  done
  [[ "${#pkgs[@]}" -eq 0 ]] && return 0
  local sizes dates
  sizes=$(expac -H M '%n\t%m' "${pkgs[@]}" 2>/dev/null || true)
  dates=$(printf '%s\n' "${pkgs[@]}" | awk '
    NR == FNR { want[$0] = 1; next }
    $3 == "installed" && ($4 in want) { d = $1; gsub(/^\[/, "", d); sub(/T.*/, "", d); last[$4] = d }
    END { for (p in last) printf "%s\t%s\n", p, last[p] }
  ' - "$PACMAN_LOG" 2>/dev/null || true)
  local size date prot
  for pkg in "${pkgs[@]}"; do
    size=$(awk -F'\t' -v p="$pkg" '$1 == p { print $2; exit }' <<<"$sizes")
    date=$(awk -F'\t' -v p="$pkg" '$1 == p { print $2; exit }' <<<"$dates")
    prot=""
    is_protected_pkg "$pkg" && prot="protected"
    printf '%s\t%s\t%s\t%s\t%s\n' "$pkg" "${size:-0}" "${date:-unknown}" "" "$prot"
  done
  return 0
}

packages_list() {
  local defaults installed
  defaults=$(defaults_set)
  installed=$(pacman -Qeq 2>/dev/null | sort -u || true)
  comm -23 <(echo "$installed") <(echo "$defaults") | describe_packages
}

packages_orphans() {
  (pacman -Qtdq 2>/dev/null || true) | sort -u | describe_packages
}

packages_last_used() {
  local pkg
  for pkg in "$@"; do
    [[ -z "$pkg" ]] && continue
    printf '%s\t%s\n' "$pkg" "$(package_last_used "$pkg")"
  done
  return 0
}

packages_remove() {
  [[ "$#" -eq 0 ]] && exit 0
  local pkg
  for pkg in "$@"; do
    if ! valid_pkg_name "$pkg"; then
      echo "refusing: invalid package name '$pkg'" >&2
      exit 2
    fi
    if is_protected_pkg "$pkg"; then
      echo "refusing: $pkg is a protected system package" >&2
      exit 2
    fi
  done
  # omarchy-snapshot (multi-config); snapper fallback. Failure must not block remove.
  # shellcheck disable=SC2016 # $1/$@ expand in the root shell, on purpose
  pkexec env PATH="/usr/share/omarchy/bin:/usr/bin:/bin:$PATH" \
    OMARCHY_PATH="${OMARCHY_PATH:-/usr/share/omarchy}" \
    bash -c '
      if command -v omarchy-snapshot >/dev/null 2>&1; then
        omarchy-snapshot create >/dev/null 2>&1 || true
      elif command -v snapper >/dev/null 2>&1; then
        snapper create -c number -d "$1" >/dev/null 2>&1 || true
      fi
      shift
      exec pacman -Rns --noconfirm -- "$@"
    ' _ "system-tidy: before removing $*" "$@"
}

# Listing is unprivileged; remove needs root (/etc).
packages_pacnew() {
  (find "$ROOT/etc" -xdev \( -name "*.pacnew" -o -name "*.pacsave" -o -name "*.pacorig" \) 2>/dev/null || true) | sort | while read -r f; do
    [[ -f "$f" ]] || continue
    printf '%s\t%s\t%s\n' "$(basename "$f")" "$(stat -c%s "$f" 2>/dev/null || echo 0)" "$f"
  done
  return 0
}

packages_pacnew_remove() {
  [[ "$#" -eq 0 ]] && exit 0
  # realpath + /etc + .pacnew|.pacsave|.pacorig (including nested under /etc).
  local resolved
  resolved=$(realpath -e -- "$1" 2>/dev/null) || exit 1
  case "$resolved" in
    "$ROOT"/etc/*) ;;
    *) exit 1 ;;
  esac
  case "$resolved" in
    *.pacnew | *.pacsave | *.pacorig) ;;
    *) exit 1 ;;
  esac
  pkexec rm -f -- "$resolved"
}

webapps_list() {
  (grep -l "Exec=omarchy-launch-webapp\|Exec=omarchy-webapp-handler" "$HOME/.local/share/applications/"*.desktop 2>/dev/null || true) \
    | (while read -r f; do basename "$f" .desktop; done; true) | sort
}

webapps_remove() {
  [[ "$#" -eq 0 ]] && exit 0
  omarchy webapp remove "$1"
}

# Same match as omarchy-tui-remove-all.
tui_list() {
  local f
  for f in "$HOME/.local/share/applications/"*.desktop; do
    [[ -f "$f" ]] || continue
    grep -q 'Exec=xdg-terminal-exec --app-id=TUI\.' "$f" 2>/dev/null || continue
    basename "$f" .desktop
  done | sort
}

tui_remove() {
  [[ "$#" -eq 0 ]] && exit 0
  # Avoid `omarchy tui remove`: "all" is mass-delete.
  omarchy-tui-remove "$1"
}

valid_entry_name() {
  case "$1" in
    "" | .* | -* | *..* | */* | *$'\n'*) return 1 ;;
    *) return 0 ;;
  esac
}

desktop_hidden() {
  grep -qiE '^[[:space:]]*Hidden[[:space:]]*=[[:space:]]*true[[:space:]]*$' "$1" 2>/dev/null
}

# name, enabled|disabled, dir it was read from, system|user (system = a
# vendor entry exists in /etc/xdg/autostart, whether or not overridden).
autostart_list() {
  local user_dir="$HOME/.config/autostart" sys_dir="$ROOT/etc/xdg/autostart"
  declare -A seen
  local d f name status origin
  for d in "$user_dir" "$sys_dir"; do
    [[ -d "$d" ]] || continue
    for f in "$d"/*.desktop; do
      [[ -f "$f" ]] || continue
      name=$(basename "$f" .desktop)
      [[ -n "${seen[$name]:-}" ]] && continue
      seen[$name]=1
      if desktop_hidden "$f"; then status="disabled"; else status="enabled"; fi
      origin="user"
      [[ -f "$sys_dir/$name.desktop" ]] && origin="system"
      printf '%s\t%s\t%s\t%s\n' "$name" "$status" "$d" "$origin"
    done
  done
  return 0
}

autostart_name_arg() {
  local name
  name=$(basename -- "$1")
  name=${name%.desktop}
  valid_entry_name "$name" || { echo "refusing: invalid autostart name" >&2; exit 2; }
  printf '%s' "$name"
}

autostart_disable() {
  [[ "$#" -eq 0 ]] && exit 0
  local name dir target tmp
  name=$(autostart_name_arg "$1") || exit 2
  dir="$HOME/.config/autostart"
  target="$dir/$name.desktop"
  if [[ -L "$target" ]]; then
    echo "refusing: $target is a symlink (managed elsewhere) — edit it there" >&2
    exit 3
  fi
  mkdir -p "$dir"
  # temp + rename so we never follow a symlink at $target.
  tmp=$(mktemp "$dir/.tidy-tmp.XXXXXX") || exit 1
  if [[ -f "$target" ]]; then
    if grep -qiE '^[[:space:]]*Hidden[[:space:]]*=' "$target"; then
      sed -E 's/^[[:space:]]*[Hh][Ii][Dd][Dd][Ee][Nn][[:space:]]*=.*/Hidden=true/' "$target" > "$tmp"
    else
      { cat "$target"; printf 'Hidden=true\n'; } > "$tmp"
    fi
  else
    # Override a vendor entry: a stub with only Hidden=true (no Exec=).
    printf '[Desktop Entry]\nType=Application\nName=%s\nHidden=true\n' "$name" > "$tmp"
  fi
  mv -f "$tmp" "$target"
}

autostart_enable() {
  [[ "$#" -eq 0 ]] && exit 0
  local name dir target tmp
  name=$(autostart_name_arg "$1") || exit 2
  dir="$HOME/.config/autostart"
  target="$dir/$name.desktop"
  if [[ -L "$target" ]]; then
    echo "refusing: $target is a symlink (managed elsewhere) — edit it there" >&2
    exit 3
  fi
  [[ -f "$target" ]] || exit 0   # vendor entry with no override is already enabled
  # Our own override stub (no Exec=) over a vendor entry: just drop it.
  if ! grep -qE '^[[:space:]]*Exec[[:space:]]*=' "$target" && [[ -f "$ROOT/etc/xdg/autostart/$name.desktop" ]]; then
    rm -f -- "$target"
    return 0
  fi
  tmp=$(mktemp "$dir/.tidy-tmp.XXXXXX") || exit 1
  grep -viE '^[[:space:]]*Hidden[[:space:]]*=' "$target" > "$tmp" || true
  mv -f "$tmp" "$target"
}

valid_unit_name() {
  [[ "$1" =~ ^[A-Za-z0-9_][A-Za-z0-9:_.@-]*\.(service|timer|socket|path)$ ]]
}

user_unit_path() {
  systemctl --user show "$1" -p FragmentPath --value 2>/dev/null || true
}

# Only units in ~/.config/systemd/user/ — never vendor session units.
systemd_user_list() {
  command -v systemctl >/dev/null 2>&1 || return 0
  local unit state path
  while read -r unit state _; do
    [[ -z "$unit" ]] && continue
    valid_unit_name "$unit" || continue
    path=$(user_unit_path "$unit")
    case "$path" in
      "$HOME"/.config/systemd/user/*) ;;
      *) continue ;;
    esac
    printf '%s\t%s\t%s\n' "$unit" "$state" "${unit##*.}"
  done < <(systemctl --user list-unit-files --state=enabled,disabled --no-legend --no-pager 2>/dev/null)
  return 0
}

systemd_user_guard() {
  valid_unit_name "$1" || { echo "refusing: invalid unit name" >&2; exit 2; }
  case "$(user_unit_path "$1")" in
    "$HOME"/.config/systemd/user/*) ;;
    *) echo "refusing: $1 is not a unit in ~/.config/systemd/user" >&2; exit 2 ;;
  esac
}

systemd_user_disable() {
  [[ "$#" -eq 0 ]] && exit 0
  systemd_user_guard "$1"
  systemctl --user disable --now -- "$1"
}

systemd_user_enable() {
  [[ "$#" -eq 0 ]] && exit 0
  systemd_user_guard "$1"
  systemctl --user enable --now -- "$1"
}

dir_size_mb() {
  du -sm "$1" 2>/dev/null | cut -f1 || true
}

# Refuse symlinked dirs; find clears children including dotfiles.
safe_clear_dir() {
  local d="$1"
  [[ -L "$d" ]] && return 0
  [[ -d "$d" ]] || return 0
  find "$d" -mindepth 1 -maxdepth 1 -exec rm -rf -- {} + 2>/dev/null || true
  return 0
}

# safe_clear_dir as root (expand inside pkexec, not the user shell).
pkexec_safe_clear_dir() {
  local d="$1"
  # shellcheck disable=SC2016 # $1 expands in the root shell, on purpose
  pkexec bash -c '
    d=$1
    [ -L "$d" ] && exit 0
    [ -d "$d" ] || exit 0
    find "$d" -mindepth 1 -maxdepth 1 -exec rm -rf -- {} +
  ' _ "$d"
}

# "1.2GB", "512MB (40%)", "980.5kB", "0B" -> MiB on stdout (sums all lines).
docker_sizes_to_mb() {
  awk '
    {
      v = $1
      if (v == "") next
      n = v + 0
      u = v; sub(/^[0-9.]+/, "", u)
      if (u == "TB") total += n * 1024 * 1024
      else if (u == "GB") total += n * 1024
      else if (u == "MB") total += n
      else if (u == "kB" || u == "KB") total += n / 1024
      else if (u == "B") total += n / 1024 / 1024
    }
    END { printf "%.0f\n", total + 0 }
  '
}

# What `docker system prune -f` frees: stopped containers, build cache and
# dangling images (not every unused image — that needs -a, which we don't
# run). Prints 0 when docker is missing or the socket isn't reachable.
docker_size_mb() {
  command -v docker >/dev/null 2>&1 || { echo 0; return; }
  local df dangling
  df=$(docker system df --format '{{.Type}}|{{.Reclaimable}}' 2>/dev/null) || { echo 0; return; }
  dangling=$(docker images -f dangling=true --format '{{.Size}}' 2>/dev/null || true)
  {
    awk -F'|' '$1 != "Images" && $1 != "Local Volumes" { print $2 }' <<<"$df"
    printf '%s\n' "$dangling"
  } | docker_sizes_to_mb
}

# What `paccache -r -u -k0` would delete: cached packages that are no longer
# installed. paccache's own dry run is unprivileged.
pacman_reclaimable_mb() {
  command -v paccache >/dev/null 2>&1 || { echo 0; return; }
  local out
  out=$(paccache -d -u -k0 -c "$ROOT/var/cache/pacman/pkg" 2>/dev/null || true)
  awk '
    match($0, /disk space saved: [0-9.]+ [KMGT]?i?B/) {
      s = substr($0, RSTART + 18, RLENGTH - 18); split(s, p, " ")
      n = p[1] + 0; u = p[2]
      if (u == "TiB") n *= 1024 * 1024; else if (u == "GiB") n *= 1024
      else if (u == "KiB") n /= 1024; else if (u == "B") n /= 1024 * 1024
      found = n
    }
    END { printf "%.0f\n", found + 0 }
  ' <<<"$out"
}

# Page caches only (never profiles, cookies or logins).
browser_cache_dirs() {
  local cache="${XDG_CACHE_HOME:-$HOME/.cache}" d
  printf '%s\n' "chrome|$cache/google-chrome" "chromium|$cache/chromium" \
    "brave|$cache/BraveSoftware" "vivaldi-bin|$cache/vivaldi"
  for d in "$cache"/mozilla/firefox/*/cache2; do
    [[ -d "$d" ]] && printf 'firefox|%s\n' "$d"
  done
  return 0
}

browser_cache_mb() {
  local total=0 proc d size
  while IFS='|' read -r proc d; do
    size=$(dir_size_mb "$d")
    total=$((total + ${size:-0}))
  done < <(browser_cache_dirs)
  echo "$total"
}

browser_cache_clean() {
  local proc d skipped=""
  while IFS='|' read -r proc d; do
    [[ -d "$d" ]] || continue
    if pgrep -x "$proc" >/dev/null 2>&1; then
      [[ " $skipped " == *" $proc "* ]] || skipped="$skipped $proc"
      continue
    fi
    safe_clear_dir "$d"
  done < <(browser_cache_dirs)
  skipped="${skipped# }"
  [[ -n "$skipped" ]] && echo "tidy: skipped running ${skipped// /, }"
  return 0
}

aur_cache_mb() {
  local total=0 d size
  for d in "$HOME/.cache/yay" "$HOME/.cache/paru"; do
    size=$(dir_size_mb "$d")
    total=$((total + ${size:-0}))
  done
  echo "$total"
}

journal_size_mb() {
  local out
  out=$(journalctl --disk-usage 2>/dev/null | grep -oE '[0-9.]+[KMG]' | head -1 | awk '
    {
      unit = substr($0, length($0), 1)
      num = substr($0, 1, length($0) - 1)
      if (unit == "G") print num * 1024
      else if (unit == "M") print num
      else if (unit == "K") print num / 1024
      else print 0
    }
  ' || true)
  echo "${out:-0}"
}

# id|display|mise_pkg|stub|install_dirname|package — the agents
# omarchy-default-agent knows. Omarchy 4.6 installs each as a package from its
# repository (omarchy-install-ai-cli, which this table follows); 4.5 and older
# used mise ("-": no mise build).
agent_catalog() {
  cat <<'EOF'
pi|Pi|pi|pi|pi|pi-coding-agent
omp|Oh My Pi|github:can1357/oh-my-pi|omp|github-can1357-oh-my-pi|oh-my-pi
opencode|OpenCode|opencode|opencode|opencode|opencode
ori|Ori|github:OpenRouterLabs/ori-releases|ori|github-OpenRouterLabs-ori-releases|openrouter-ori
claude|Claude Code|claude|claude|claude|claude-code
codex|Codex|codex|codex|codex|openai-codex
grok|Grok|npm:@xai-official/grok|grok|npm-xai-official-grok|grok-cli
agy|Antigravity|antigravity-cli|agy|antigravity-cli|antigravity-cli
copilot|GitHub Copilot|copilot|copilot|copilot|github-copilot-cli
crush|Crush|crush|crush|crush|crush-bin
cursor-agent|Cursor CLI|-|cursor-agent|-|cursor-cli
muse|Muse Code|-|muse|-|muse-code
kimi|Kimi|-|kimi|-|kimi-code
qwen|Qwen Code|-|qwen|-|qwen-code
dsh|DeepSeek Harness|-|dsh|-|deepseek-dsh
mcode|MiniMax Code|-|mcode|-|minimax-code
freebuff|Freebuff|-|freebuff|-|freebuff
kilo|Kilo|-|kilo|-|kilocode-cli
devin|Devin CLI|-|devin|-|devin-cli
amp|Amp|-|amp|-|amp-cli
EOF
}

# The agent's package: what Omarchy's own installer says (4.6), else the
# table's. Prints nothing when it is not installed.
agent_package() {
  local id="$1" fallback="$2" pkg=""
  if command -v omarchy-install-ai-cli >/dev/null 2>&1; then
    pkg=$(timeout 5 omarchy-install-ai-cli --package "$id" 2>/dev/null | head -n 1 || true)
  fi
  valid_pkg_name "$pkg" || pkg=$fallback
  [[ "$pkg" != "-" ]] && valid_pkg_name "$pkg" || return 0
  pacman -Q "$pkg" >/dev/null 2>&1 && printf '%s' "$pkg"
  return 0
}

# Installed size of PKG in whole MB (expac's "40.10 MiB").
package_size_mb() {
  expac -H M '%m' "$1" 2>/dev/null | awk '
    { v = $1 + 0; u = $2
      if (u == "KiB") v /= 1024; else if (u == "GiB") v *= 1024; else if (u == "B") v /= 1048576
      printf "%d\n", v + 0.5; exit }
    END { if (NR == 0) print 0 }'
}

agent_install_path() {
  local hint="$1" pkg="$2"
  local installs="$HOME/.local/share/mise/installs"
  local candidates=("$hint") c
  case "$pkg" in
    npm:*)
      candidates+=("npm-${pkg#npm:}" "npm-${pkg#npm:@}")
      ;;
    github:*)
      candidates+=("github-${pkg#github:}" "${pkg#github:}")
      ;;
    *)
      candidates+=("$pkg")
      ;;
  esac
  for c in "${candidates[@]}"; do
    c=${c//\//-}
    c=${c//@/}
    c=${c//:/-}
    [[ -n "$c" ]] || continue
    [[ -d "$installs/$c" ]] && { echo "$installs/$c"; return 0; }
  done
  return 1
}

agents_list() {
  local id name pkg stub install_dir apkg size detail has_stub path package
  while IFS='|' read -r id name pkg stub install_dir apkg; do
    [[ -z "$id" ]] && continue
    package=$(agent_package "$id" "$apkg")
    if [[ -n "$package" ]]; then
      printf '%s\t%s\t%s\t%s\n' "$id" "$name" "$(package_size_mb "$package")" "package"
      continue
    fi
    has_stub=0
    path=""
    [[ -e "$HOME/.local/bin/$stub" ]] && has_stub=1
    [[ "$pkg" != "-" ]] && path=$(agent_install_path "$install_dir" "$pkg" || true)
    [[ "$has_stub" -eq 0 ]] && [[ -z "$path" ]] && continue

    size=0
    if [[ -n "$path" ]]; then
      size=$(dir_size_mb "$path")
      detail="mise"
    else
      detail="stub only"
    fi
    printf '%s\t%s\t%s\t%s\n' "$id" "$name" "${size:-0}" "$detail"
  done < <(agent_catalog)
  return 0
}

# Removes the agent's CLI: its package (4.6, through packages-remove: pkexec
# and a snapshot first) or its mise install (4.5 and older), and the
# launcher Omarchy made for it. Sign-ins, sessions and settings stay.
agents_remove() {
  [[ "$#" -eq 0 ]] && exit 0
  local id="$1" pkg stub apkg matched=0 package
  local aid amise astub aapkg
  while IFS='|' read -r aid _ amise astub _ aapkg; do
    if [[ "$aid" = "$id" ]]; then
      pkg=$amise; stub=$astub; apkg=$aapkg; matched=1
      break
    fi
  done < <(agent_catalog)
  [[ "$matched" -eq 1 ]] || exit 1

  package=$(agent_package "$id" "$apkg")
  if [[ -n "$package" ]]; then
    (packages_remove "$package") || exit 1
    rm -f "$HOME/.local/share/applications/omarchy-agent-$id.desktop"
    # Omarchy's account dispatcher for the agent goes with the command.
    if command -v omarchy-agent-account-dispatch >/dev/null 2>&1; then
      omarchy-agent-account-dispatch "$id" >/dev/null 2>&1 || true
    fi
  fi
  if [[ "$pkg" != "-" ]] && command -v mise >/dev/null 2>&1; then
    mise unuse -g -y "$pkg" >/dev/null 2>&1 || true
    mise uninstall --all -y "$pkg" >/dev/null 2>&1 || true
  fi
  rm -f "$HOME/.local/bin/$stub"

  local def="$HOME/.config/omarchy/defaults/agent"
  if [[ -f "$def" ]] && [[ "$(tr -d '[:space:]' < "$def")" = "$id" ]]; then
    rm -f "$def"
  fi
}

# Agent caches: only temp files, logs and re-downloadable caches.
# Never touched: sessions/transcripts (resume), memories*, goals*, any
# *.sqlite state, projects/*/memory, history, plans, auth and config.
# Format: agent|process-name|path (process-name is what pgrep looks for).
agents_cache_paths() {
  local share="${XDG_DATA_HOME:-$HOME/.local/share}"
  local cache="${XDG_CACHE_HOME:-$HOME/.cache}"
  cat <<EOF
claude|claude|$HOME/.claude/cache
claude|claude|$HOME/.claude/paste-cache
claude|claude|$HOME/.claude/shell-snapshots
claude|claude|$HOME/.claude/session-env
claude|claude|$HOME/.claude/telemetry
claude|claude|$HOME/.claude/statsig
claude|claude|$HOME/.claude/debug
claude|claude|$HOME/.claude/plugins/cache
codex|codex|$HOME/.codex/.tmp
codex|codex|$HOME/.codex/tmp
codex|codex|$HOME/.codex/log
omp|omp|$HOME/.omp/logs
copilot|copilot|$HOME/.copilot/logs
opencode|opencode|$cache/opencode
opencode|opencode|$share/opencode/log
EOF
}

# A path whose last component looks like memory/goals/state is never cleared,
# whatever the list above says.
agent_path_is_precious() {
  case "${1##*/}" in
    memor* | goal* | *.sqlite* | auth* | config* | settings* | credentials* | projects | sessions | history*) return 0 ;;
    *) return 1 ;;
  esac
}

agent_running() {
  pgrep -x "$1" >/dev/null 2>&1 && return 0
  pgrep -f -- "(^|/)$1( |\$)" >/dev/null 2>&1
}

agents_running_list() {
  local running="" agent proc _path
  while IFS='|' read -r agent proc _path; do
    [[ " $running " == *" $agent "* ]] && continue
    agent_running "$proc" && running="$running $agent"
  done < <(agents_cache_paths)
  echo "${running# }"
}

agents_cache_mb() {
  local total=0 size agent proc path
  while IFS='|' read -r agent proc path; do
    [[ -n "$path" ]] && [[ -d "$path" ]] && [[ ! -L "$path" ]] || continue
    agent_path_is_precious "$path" && continue
    size=$(dir_size_mb "$path")
    total=$((total + ${size:-0}))
  done < <(agents_cache_paths)
  echo "$total"
}

agents_cache_clean() {
  local agent proc path skipped=""
  while IFS='|' read -r agent proc path; do
    [[ -n "$path" ]] || continue
    [[ " $skipped " == *" $agent "* ]] && continue
    if agent_running "$proc"; then
      skipped="$skipped $agent"
      continue
    fi
    [[ -L "$path" ]] && continue
    agent_path_is_precious "$path" && continue
    [[ -d "$path" ]] || continue
    find "$path" -mindepth 1 -maxdepth 1 ! -name 'memor*' ! -name 'goal*' ! -name '*.sqlite*' \
      ! -name 'auth*' ! -name 'config*' -exec rm -rf -- {} + 2>/dev/null || true
  done < <(agents_cache_paths)
  skipped="${skipped# }"
  [[ -n "$skipped" ]] && echo "tidy: skipped running ${skipped// /, }"
  return 0
}

# tool@version of every install `mise prune` would delete (the same list
# `mise prune --dry-run` acts on), one per line.
mise_prunable() {
  command -v mise >/dev/null 2>&1 || return 0
  local tool ver
  while read -r tool ver _; do
    [[ -z "${tool:-}" ]] || [[ -z "${ver:-}" ]] && continue
    [[ "$tool" == "#"* ]] && continue
    printf '%s@%s\n' "$tool" "$ver"
  done < <(mise ls --prunable --installed --no-header 2>/dev/null || true)
}

# ~/.cache/mise + versions `mise prune` would delete.
mise_unused_mb() {
  command -v mise >/dev/null 2>&1 || { echo 0; return; }
  local total=0 size path tv
  size=$(dir_size_mb "${XDG_CACHE_HOME:-$HOME/.cache}/mise")
  total=$((total + ${size:-0}))
  while read -r tv; do
    [[ -n "$tv" ]] || continue
    path=$(mise where "$tv" 2>/dev/null || true)
    [[ -n "$path" ]] || continue
    size=$(dir_size_mb "$path")
    total=$((total + ${size:-0}))
  done < <(mise_prunable)
  echo "$total"
}

mise_unused_clean() {
  command -v mise >/dev/null 2>&1 || return 0
  mise prune -y >/dev/null 2>&1 || true
  mise cache clear >/dev/null 2>&1 || true
  return 0
}

cleanup_status() {
  printf 'pacman\t%s\n' "$(pacman_reclaimable_mb)"
  printf 'pacman-total\t%s\n' "$(dir_size_mb "$ROOT/var/cache/pacman/pkg/")"
  printf 'coredump\t%s\n' "$(dir_size_mb "$ROOT/var/lib/systemd/coredump/")"
  printf 'trash\t%s\n' "$(dir_size_mb "$HOME/.local/share/Trash/")"
  printf 'docker\t%s\n' "$(docker_size_mb)"
  printf 'browser\t%s\n' "$(browser_cache_mb)"
  printf 'aur\t%s\n' "$(aur_cache_mb)"
  dev_cache_status
  printf 'agents\t%s\n' "$(agents_cache_mb)"
  printf 'agents-running\t%s\n' "$(agents_running_list)"
  printf 'mise\t%s\n' "$(mise_unused_mb)"
  printf 'mise-prunable\t%s\n' "$(mise_prunable | tr '\n' ' ' | sed 's/ $//')"
  # Clean vacuums to 100 MiB, so only what is above that is reclaimable.
  local journal
  journal=$(journal_size_mb)
  printf 'journal\t%s\n' "$(awk -v j="$journal" 'BEGIN { r = j - 100; printf "%.1f\n", (r > 0 ? r : 0) }')"
  printf 'journal-total\t%s\n' "$journal"
}

cleanup_run() {
  case "$1" in
    pacman) pkexec paccache -r -u -k0 ;;
    coredump) pkexec_safe_clear_dir /var/lib/systemd/coredump ;;
    trash)
      safe_clear_dir "$HOME/.local/share/Trash/files"
      safe_clear_dir "$HOME/.local/share/Trash/info"
      ;;
    docker) docker system prune -f ;;
    browser) browser_cache_clean ;;
    aur)
      safe_clear_dir "$HOME/.cache/yay"
      safe_clear_dir "$HOME/.cache/paru"
      ;;
    dev-pip|dev-npm|dev-cargo|dev-go|dev-bun|dev-yarn|dev-pnpm|dev-nuget|dev-devtools-mcp)
      dev_target=${1#dev-}
      shift
      dev_cache_clean "$dev_target" "$@" ;;
    agents) agents_cache_clean ;;
    mise) mise_unused_clean ;;
    journal) pkexec journalctl --vacuum-size=100M ;;
    *) exit 1 ;;
  esac
}

# ---------------------------------------------------------------- disk
# Snapper snapshots. Listing them needs root (/.snapshots is root-only), so
# snapshots-list asks for the password once (pkexec snapper list) and only
# reads; snapshots-configs (unprivileged) says whether snapper is set up.
# Kept, never deleted: snapshot 0 (the running system), the newest one of
# each config, the active (mounted) and default ones, and the one the
# kernel booted from (rootflags=subvol=…/.snapshots/N/snapshot).
# shellcheck disable=SC2016 # jq variables, not shell ones
SNAP_JQ='
  to_entries[] | .key as $c
  | (.value | map(select(.number != 0))) as $l
  | ($l | map(.number) | max) as $max
  | $l[]
  | [$c, (.number | tostring), (.date // ""), ((.["used-space"] // -1) | tostring),
     (if .number == $max then "newest"
      elif (.active == true) or ($c == "root" and .number == $booted) then "booted"
      elif .default == true then "default"
      else "" end),
     ((.description // "") | gsub("[\t\n\r]"; " "))]
  | @tsv'

snapshots_configs() {
  command -v snapper >/dev/null 2>&1 || return 0
  snapper --csvout --no-headers list-configs --columns config 2>/dev/null | grep -E '^[A-Za-z0-9_.-]+$' || true
}

# The root snapshot the kernel booted from, else -1.
snapshot_booted() {
  local n
  n=$(tr ' ' '\n' < "$ROOT/proc/cmdline" 2>/dev/null | sed -nE 's#^rootflags=(.*,)?subvol=/?@?/?\.snapshots/([0-9]+)/snapshot(,.*)?$#\2#p' | head -1)
  echo "${n:--1}"
}

valid_snap_config() {
  [[ "$1" =~ ^[A-Za-z0-9_.-]+$ ]] && snapshots_configs | grep -qxF -- "$1"
}

# config \t number \t date \t used bytes (-1 unknown) \t kept-because \t description
snapshots_list() {
  command -v snapper >/dev/null 2>&1 || return 0
  [[ -n "$(snapshots_configs)" ]] || return 0
  local json
  json=$(pkexec snapper --jsonout list -a) || exit 1
  printf '%s' "$json" | jq -r --argjson booted "$(snapshot_booted)" "$SNAP_JQ"
}

# snapshots-remove CONFIG NUMBER: checks the keep rules again as root, on a
# fresh list, then snapper delete.
snapshots_remove() {
  [[ "$#" -eq 0 ]] && exit 0
  local cfg="$1" num="${2:-}"
  if ! valid_snap_config "$cfg"; then
    echo "refusing: unknown snapper config '$cfg'" >&2
    exit 2
  fi
  if [[ ! "$num" =~ ^[1-9][0-9]{0,8}$ ]]; then
    echo "refusing: invalid snapshot number '$num'" >&2
    exit 2
  fi
  # shellcheck disable=SC2016 # $1.. expand in the root shell, on purpose
  pkexec env PATH="/usr/bin:/bin" bash -c '
    set -euo pipefail
    cfg=$1 num=$2 booted=$3 filter=$4
    kept=$(snapper --jsonout -c "$cfg" list | jq -r --argjson booted "$booted" "$filter" \
      | awk -F "\t" -v n="$num" "\$2 == n { k = (\$5 == \"\" ? \"ok\" : \$5) } END { print (k == \"\" ? \"missing\" : k) }")
    case $kept in
      ok) exec snapper -c "$cfg" delete "$num" ;;
      missing) echo "refusing: snapshot $num of $cfg not found" >&2; exit 2 ;;
      *) echo "refusing: snapshot $num of $cfg is kept ($kept)" >&2; exit 2 ;;
    esac
  ' _ "$cfg" "$num" "$(snapshot_booted)" "$SNAP_JQ"
  echo "tidy: deleted snapshot $num"
}

# Large files in $HOME. Skipped: every hidden folder and file right in
# $HOME (caches, Trash, app config and state, agent sessions and logins,
# package and tool stores: trashing a file there breaks the app rather than
# freeing something you own), game installs (~/Games, where Heroic and
# Lutris put them, and Steam libraries: a missing file breaks the game),
# .git and node_modules anywhere, other filesystems, and names with a tab
# or newline.
# bigfiles-list [MIN_MIB]  ->  bytes \t mtime (s) \t path, biggest first (200 max)
bigfiles_list() {
  local min="${1:-100}" home
  [[ "$min" =~ ^[1-9][0-9]{0,6}$ ]] || { echo "refusing: invalid size '$min'" >&2; exit 2; }
  home=$(realpath -e -- "$HOME") || return 0
  find "$home" -xdev \( -path "$home/.*" -o -path "$home/Games" -o -name steamapps -o -name .git -o -name node_modules \) -prune -o \
    -type f -size +"$((min * 1024 - 1))"k ! -name $'*\n*' ! -name $'*\t*' -printf '%s\t%T@\t%p\n' 2>/dev/null \
    | awk -F '\t' '{ sub(/\..*/, "", $2); print $1 "\t" $2 "\t" $3 }' | sort -t $'\t' -k1,1nr | head -200 || true
}

# A file the finder may touch: a real (not symlinked) regular file under
# $HOME, outside the skipped stores. Prints its resolved path.
bigfile_target() {
  local f="$1" home resolved
  home=$(realpath -e -- "$HOME") || return 1
  [[ -L "$f" ]] && return 1
  resolved=$(realpath -e -- "$f" 2>/dev/null) || return 1
  [[ "$resolved" == "$home"/* && -f "$resolved" ]] || return 1
  [[ "$resolved" == "$home"/.* || "$resolved" == "$home"/Games/* || "$resolved" == */steamapps/* ]] && return 1
  [[ "$resolved" == */.git/* || "$resolved" == */node_modules/* ]] && return 1
  printf '%s\n' "$resolved"
}

# Moves to Trash (gio trash: restore it from the Trash), never deletes.
bigfiles_trash() {
  [[ "$#" -eq 0 ]] && exit 0
  local target
  target=$(bigfile_target "$1") || { echo "refusing: not a large file in your home folder" >&2; exit 2; }
  command -v gio >/dev/null 2>&1 || { echo "gio is missing, nothing was moved" >&2; exit 1; }
  gio trash -- "$target"
  echo "tidy: moved $(basename -- "$target") to Trash"
}

# Opens the folder that holds the file in the file manager.
bigfiles_open() {
  [[ "$#" -eq 0 ]] && exit 0
  local target
  target=$(bigfile_target "$1") || { echo "refusing: not a large file in your home folder" >&2; exit 2; }
  setsid -f xdg-open "$(dirname -- "$target")" >/dev/null 2>&1 < /dev/null
}

# ---------------------------------------------------------------- home only
# Everything below (dev caches, leftovers, build folders, Omarchy backups)
# stays in $HOME: it never runs as root, never follows a symlink, and
# removes through the owning tool or moves to the Trash (gio trash), so a
# wrong guess can be restored.

home_real() { realpath -e -- "$HOME" 2>/dev/null; }

# A real (not symlinked) file or folder strictly inside $HOME, given by its
# resolved path (lists print resolved paths, so a symlinked parent or ..
# does not match). Prints it.
home_target() {
  local p="$1" home resolved
  [[ "$p" == /* ]] || return 1
  [[ "$p" == *$'\n'* || "$p" == *$'\t'* ]] && return 1
  [[ -L "$p" ]] && return 1
  home=$(home_real) || return 1
  resolved=$(realpath -e -- "$p" 2>/dev/null) || return 1
  [[ "$resolved" == "$p" && "$resolved" == "$home"/* ]] || return 1
  printf '%s\n' "$resolved"
}

# Moves a validated path to the Trash.
trash_home() {
  command -v gio >/dev/null 2>&1 || { echo "gio is missing, nothing was moved" >&2; return 1; }
  gio trash -- "$1"
}

# Newest change (seconds) anywhere under a path, never following links.
newest_mtime() {
  find "$1" -xdev -printf '%T@\n' 2>/dev/null | awk '{ sub(/\..*/, "", $1); if ($1 + 0 > m) m = $1 + 0 } END { printf "%d\n", m + 0 }'
}

bytes_of() {
  du -sk -- "$1" 2>/dev/null | awk '{ printf "%d\n", $1 * 1024 }'
}

open_dir() {
  setsid -f xdg-open "$1" >/dev/null 2>&1 < /dev/null
}

# ---------------------------------------------------------------- dev caches
# One Cleanup row per tool. Where a cache lives is the tool's own business
# (npm config, GOMODCACHE, PIP_CACHE_DIR, ...), so each tool is asked, with a
# read-only query run from $HOME, and the answer is what the row measures,
# what the confirm shows and what Clean may touch: cleanup-run takes the
# folders you confirmed, asks again and refuses if they are not exactly the
# same. A folder that resolves outside $HOME or through a symlink is shown as
# skipped and never touched. With the tool installed its own command clears
# the cache, pinned to the confirmed folder (flag or environment variable,
# so it cannot act on another one); with the tool gone (NuGet: dotnet
# without an SDK) the folders are leftovers and go to the Trash. A tool that
# fails is reported with its exit code and last line, never hidden.
DEV_KEYS="pip npm cargo go bun yarn pnpm nuget devtools-mcp"

# The command that owns a row's cache ("-": none, Trash only).
dev_tool_of() {
  case "$1" in
    nuget) echo dotnet ;;
    devtools-mcp) echo - ;;
    *) echo "$1" ;;
  esac
}

dev_tool_present() {
  case "$1" in
    -) return 1 ;;
    dotnet)
      command -v dotnet >/dev/null 2>&1 || return 1
      [[ -n "$(dotnet --list-sdks 2>/dev/null)" ]]
      ;;
    *) command -v "$1" >/dev/null 2>&1 ;;
  esac
}

# One read-only tool query from $HOME: no stdin, no network downloads of a
# package manager through corepack, no first-run files, 15 s at most.
dev_query() {
  (
    cd "$HOME" 2>/dev/null || exit 1
    export COREPACK_ENABLE_NETWORK=0 COREPACK_ENABLE_DOWNLOAD_PROMPT=0
    export DOTNET_NOLOGO=1 DOTNET_CLI_TELEMETRY_OPTOUT=1 DOTNET_SKIP_FIRST_TIME_EXPERIENCE=1
    timeout 15 "$@" </dev/null 2>/dev/null
  )
}

dev_first() { dev_query "$@" | head -n1 | tr -d '\r' || true; }

# role<TAB>path of where a cache lives without asking the tool (its default,
# honouring the environment variables the tool itself reads). present=1
# keeps NuGet's two folders apart, present=0 takes its whole data folder.
dev_defaults() { # KEY PRESENT
  local c="${XDG_CACHE_HOME:-$HOME/.cache}" d="${XDG_DATA_HOME:-$HOME/.local/share}"
  local npm="${npm_config_cache:-$HOME/.npm}" gopath="${GOPATH:-$HOME/go}"
  case "$1" in
    pip) printf 'cache\t%s\n' "${PIP_CACHE_DIR:-$c/pip}" ;;
    npm) printf 'cache\t%s\nnpx\t%s\n' "$npm/_cacache" "$npm/_npx" ;;
    cargo) printf 'registry\t%s\n' "${CARGO_HOME:-$HOME/.cargo}/registry" ;;
    go) printf 'modcache\t%s\ngocache\t%s\n' "${GOMODCACHE:-${gopath%%:*}/pkg/mod}" "${GOCACHE:-$c/go-build}" ;;
    bun) printf 'cache\t%s\n' "${BUN_INSTALL_CACHE_DIR:-${BUN_INSTALL:-$HOME/.bun}/install/cache}" ;;
    yarn) printf 'cache\t%s\nberry\t%s\n' "$c/yarn" "$HOME/.yarn/berry/cache" ;;
    pnpm) printf 'store\t%s\n' "$d/pnpm/store" ;;
    nuget)
      printf 'global-packages\t%s\n' "${NUGET_PACKAGES:-$HOME/.nuget/packages}"
      if [[ "$2" -eq 1 ]]; then
        printf 'http-cache\t%s\nplugins-cache\t%s\n' "$d/NuGet/v3-cache" "$d/NuGet/plugins-cache"
      else
        printf 'data\t%s\n' "$d/NuGet"
      fi
      ;;
    devtools-mcp) printf 'cache\t%s\n' "$c/chrome-devtools-mcp" ;;
    *) return 0 ;;
  esac
}

# Can the tool's own command clear this role (only then it is not Trash)?
dev_role_has_command() { # KEY ROLE
  case "$1:$2" in
    pip:cache|npm:cache|go:modcache|go:gocache|bun:cache|yarn:cache|pnpm:store) return 0 ;;
    nuget:global-packages|nuget:http-cache|nuget:plugins-cache|nuget:temp) return 0 ;;
    *) return 1 ;;
  esac
}

# What a row's cache is, line by line, tab separated:
#   meta  present  0|1          the tool is installed (and has an SDK for dotnet)
#   tool  ROLE  PATH            cleared by the tool's command, pinned to PATH
#   trash ROLE  PATH            moved to the Trash
#   skipped ROLE PATH           outside $HOME or behind a symlink: never touched
# Folders that do not exist are left out. The tool's answer wins over the
# default, a missing or failed answer falls back to the default.
dev_resolve() {
  local key="$1" tool present=0 berry=0 role path kind line ver
  local -A found=() seen=()
  local -a roles=() q=()
  tool=$(dev_tool_of "$key")
  dev_tool_present "$tool" && present=1
  printf 'meta\tpresent\t%s\n' "$present"
  if [[ "$present" -eq 1 ]]; then
    case "$key" in
      pip) found[cache]=$(dev_first pip cache dir) ;;
      npm)
        path=$(dev_first npm config get cache)
        if [[ "$path" == /* ]]; then found[cache]="${path%/}/_cacache"; found[npx]="${path%/}/_npx"; fi
        ;;
      go)
        mapfile -t q < <(dev_query go env GOMODCACHE GOCACHE | tr -d '\r')
        found[modcache]=${q[0]:-}; found[gocache]=${q[1]:-}
        ;;
      bun) found[cache]=$(dev_first bun pm cache) ;;
      yarn)
        ver=$(dev_first yarn --version)
        if [[ "$ver" == 1.* ]]; then
          found[cache]=$(dev_first yarn cache dir)
        elif [[ -n "$ver" ]]; then
          berry=1
          found[cache]=$(dev_first yarn config get cacheFolder)
        fi
        ;;
      pnpm) found[store]=$(dev_first pnpm store path) ;;
      nuget)
        while IFS= read -r line; do
          line=${line#info : }
          [[ "$line" =~ ^([a-z-]+):\ (/.*)$ ]] && found[${BASH_REMATCH[1]}]=${BASH_REMATCH[2]}
        done < <(dev_query dotnet nuget locals all --list | tr -d '\r')
        ;;
      *) ;;
    esac
  fi
  while IFS=$'\t' read -r role path; do
    roles+=("$role")
    [[ -n "${found[$role]:-}" ]] || found[$role]=$path
  done < <(dev_defaults "$key" "$present")
  [[ "$key" == nuget && -n "${found[temp]:-}" ]] && roles+=(temp)
  for role in "${roles[@]}"; do
    path=${found[$role]:-}
    [[ "$path" == /* && "$path" != *$'\t'* && "$path" != *$'\n'* ]] || continue
    while [[ "$path" == */ && "$path" != / ]]; do path=${path%/}; done
    [[ -z "${seen[$path]:-}" ]] || continue
    seen[$path]=1
    [[ -e "$path" || -L "$path" ]] || continue
    if [[ ! -d "$path" ]] || ! home_target "$path" >/dev/null; then
      printf 'skipped\t%s\t%s\n' "$role" "$path"
      continue
    fi
    kind=trash
    # Yarn Berry's folder has no clean command that takes a path: Trash.
    if [[ "$present" -eq 1 && "$berry" -eq 0 ]] && dev_role_has_command "$key" "$role"; then kind=tool; fi
    printf '%s\t%s\t%s\n' "$kind" "$role" "$path"
  done
}

dev_paths_mb() { # PATH...
  local total=0 d size
  for d in "$@"; do
    size=$(dir_size_mb "$d")
    total=$((total + ${size:-0}))
  done
  echo "$total"
}

# dev-KEY<TAB>MiB per tool, dev-path-KEY<TAB>PATH for every folder the row
# would touch, dev-skipped-KEY<TAB>PATH for those it refuses, then
# dev-orphans<TAB>keys whose tool is gone. The tools are asked in parallel.
dev_cache_status() {
  local work key kind role path present tool orphans="" mb
  local -a paths skipped
  work=$(mktemp -d "${TMPDIR:-/tmp}/tidy-dev.XXXXXX")
  for key in $DEV_KEYS; do
    dev_resolve "$key" > "$work/$key" 2>/dev/null &
  done
  wait
  for key in $DEV_KEYS; do
    paths=(); skipped=(); present=0
    while IFS=$'\t' read -r kind role path; do
      case "$kind" in
        meta) present=$path ;;
        tool|trash) paths+=("$path") ;;
        skipped) skipped+=("$path") ;;
        *) ;;
      esac
    done < "$work/$key"
    mb=0
    [[ "${#paths[@]}" -gt 0 ]] && mb=$(dev_paths_mb "${paths[@]}")
    printf 'dev-%s\t%s\n' "$key" "$mb"
    for path in "${paths[@]}"; do printf 'dev-path-%s\t%s\n' "$key" "$path"; done
    for path in "${skipped[@]}"; do printf 'dev-skipped-%s\t%s\n' "$key" "$path"; done
    tool=$(dev_tool_of "$key")
    if [[ "$tool" != "-" && "$mb" -gt 0 && "$present" -eq 0 ]]; then orphans+="${orphans:+ }$key"; fi
    rm -f "$work/$key"
  done
  rmdir "$work" 2>/dev/null || true
  printf 'dev-orphans\t%s\n' "$orphans"
}

# Runs the tool's own command from $HOME and says so when it fails (exit
# code and its last line on stderr); nothing is thrown away.
dev_run() { # LABEL CMD...
  local label="$1" out rc=0 last
  shift
  out=$(cd "$HOME" && COREPACK_ENABLE_NETWORK=0 COREPACK_ENABLE_DOWNLOAD_PROMPT=0 timeout 600 "$@" </dev/null 2>&1) || rc=$?
  if [[ "$rc" -ne 0 ]]; then
    last=$(tail -n1 <<<"$out" | tr -d '\r')
    echo "tidy: $label failed (exit $rc)${last:+: $last}" >&2
    return 1
  fi
}

dev_trash_one() { # ROLE PATH
  local target
  target=$(home_target "$2") && [[ -d "$target" ]] || { echo "tidy: $2 is no longer a folder in your home folder" >&2; return 1; }
  # Go's module cache is read-only, which a move across filesystems trips on.
  [[ "$1" == modcache ]] && chmod -R u+w -- "$target" 2>/dev/null
  trash_home "$target" || { echo "tidy: could not move $2 to Trash" >&2; return 1; }
}

# dev_cache_clean KEY PATH...: PATH... are the folders the confirm showed.
dev_cache_clean() {
  local key="$1" kind role path present=0 ran=0 moved=0 want got p
  shift
  case " $DEV_KEYS " in *" $key "*) ;; *) exit 1 ;; esac
  [[ "$#" -gt 0 ]] || { echo "refusing: no confirmed cache folders, refresh the list" >&2; exit 2; }
  local -A rkind=() rpath=()
  local -a order=()
  while IFS=$'\t' read -r kind role path; do
    case "$kind" in
      meta) present=$path ;;
      tool|trash) rkind[$role]=$kind; rpath[$role]=$path; order+=("$role") ;;
      *) ;;
    esac
  done < <(dev_resolve "$key")
  want=$(printf '%s\n' "$@" | sort)
  got=$(for role in "${order[@]}"; do printf '%s\n' "${rpath[$role]}"; done | sort)
  if [[ "$want" != "$got" ]]; then
    echo "refusing: the cache folders changed since the list was read, refresh it" >&2
    exit 2
  fi
  for role in "${order[@]}"; do
    p=${rpath[$role]}
    [[ "${rkind[$role]}" == tool ]] || continue
    ran=1
    case "$key:$role" in
      pip:cache) dev_run pip env PIP_CACHE_DIR="$p" pip cache purge ;;
      npm:cache) dev_run npm npm cache clean --force --cache "${p%/_cacache}" ;;
      go:modcache) dev_run go env GOMODCACHE="$p" go clean -modcache ;;
      go:gocache) dev_run go env GOCACHE="$p" go clean -cache ;;
      bun:cache) dev_run bun env BUN_INSTALL_CACHE_DIR="$p" bun pm cache rm ;;
      yarn:cache) dev_run yarn yarn cache clean --cache-folder "$p" ;;
      pnpm:store) dev_run pnpm pnpm store prune --store-dir "$p" ;;
      nuget:global-packages) dev_run dotnet env NUGET_PACKAGES="$p" dotnet nuget locals global-packages --clear ;;
      nuget:http-cache) dev_run dotnet env NUGET_HTTP_CACHE_PATH="$p" dotnet nuget locals http-cache --clear ;;
      nuget:plugins-cache) dev_run dotnet env NUGET_PLUGINS_CACHE_PATH="$p" dotnet nuget locals plugins-cache --clear ;;
      nuget:temp) dev_run dotnet env NUGET_SCRATCH="$p" dotnet nuget locals temp --clear ;;
      *) echo "tidy: no command for $key $role" >&2; exit 1 ;;
    esac || exit 1
  done
  for role in "${order[@]}"; do
    [[ "${rkind[$role]}" == trash ]] || continue
    dev_trash_one "$role" "${rpath[$role]}" || exit 1
    moved=1
  done
  if [[ "$ran" -eq 1 ]]; then echo "tidy: $key cleared its cache"
  elif [[ "$present" -eq 0 && "$(dev_tool_of "$key")" != "-" ]]; then echo "tidy: moved the $key leftovers to Trash"
  elif [[ "$moved" -eq 1 ]]; then echo "tidy: moved the $key cache to Trash"
  else echo "refusing: nothing to clean for $key" >&2; exit 2; fi
}

# ---------------------------------------------------------------- leftovers
# Folders in ~/.config, ~/.cache, ~/.local/share and ~/.var/app whose app is
# gone. A folder is owned (and never listed) when one of its names matches
# an installed package, a path a package ships (usr/share/NAME, opt/NAME,
# usr/bin/NAME, ...), a .desktop file (name, StartupWMClass, Exec), an
# installed Flatpak, a command on PATH or in ~/.local/bin, ~/.cargo/bin,
# mise and the like, or an alias of a known app (Slack is slack-desktop).
LEFTOVER_ROOTS=(.config .cache .local/share .var/app)

# The desktop, Omarchy, the shell and base tools, whose folders rarely match
# a package name, in any root (lower case).
LEFTOVER_KEEP_RE='^(omarchy|omarchy-.*|yoyo\..*|hypr|hyprland|hyprpaper|hyprlock|hypridle|uwsm|quickshell|waybar|walker|elephant|mako|swayosd|swaybg|kitty|alacritty|ghostty|foot|systemd|environment\.d|autostart|gtk-[0-9.]+|gtk|gnome|dconf|fontconfig|fonts|icons|themes|applications|mime|mimeapps\.list|menus|desktop-directories|xdg-desktop-portal.*|xdg|user-dirs\.dirs|user-dirs\.locale|pulse|pipewire|wireplumber|keyrings|trash|recently-used\.xbel|sounds|thumbnails|mesa_shader_cache|mesa_shader_cache_db|nvidia|radv_builtin_shaders.*|qt[56]ct|qtproject|kde.*|kdeglobals|kconf_update|ibus|fcitx5?|session|gstreamer-1\.0|vulkan|containers|flatpak|dbus-1|gvfs-metadata|tracker3|zsh|bash|fish|nvim|starship|direnv|lazygit|lazydocker|btop|fastfetch|mise|uv|nautilus|evince|imv|mpv|ffmpegthumbnailer|go|bun|npm|node|node-gyp|electron|chromium-flags\.conf|.*-flags\.conf|ms-playwright|history|sh|vim|wget|curl|git|gh|ssh|gnupg|pki|password-store|libvirt|virt-manager|docker|nix|snap|plasma.*|baloo.*|akonadi.*|xfce4|lxqt|cosmic|sway|i3|wayland|x11|xorg)$'

# Folders a Cleanup row already measures and clears (root-relative, lower
# case).
LEFTOVER_CLEANUP_RE='^(\.cache/(yay|paru|pip|mise|go-build|yarn|pnpm|chrome-devtools-mcp|opencode|mozilla|google-chrome|chromium|bravesoftware|vivaldi)|\.local/share/(trash|mise|pnpm|nuget|opencode))$'

# name (lower case)|App name|owner names (package, Flatpak id, command)
leftover_aliases() {
  cat <<'ALIASES'
slack|Slack|slack slack-desktop slack-electron slack-desktop-wayland com.slack.slack
code|VS Code|code visual-studio-code-bin visual-studio-code-insiders-bin code-oss vscodium vscodium-bin com.visualstudio.code
code - oss|Code OSS|code code-oss com.visualstudio.code-oss
code-oss|Code OSS|code code-oss
vscodium|VSCodium|vscodium vscodium-bin codium com.vscodium.codium
cursor|Cursor|cursor cursor-bin cursor-appimage
discord|Discord|discord discord-canary discord-ptb vesktop com.discordapp.discord
vesktop|Vesktop|vesktop vesktop-bin dev.vencord.vesktop
google-chrome|Google Chrome|google-chrome google-chrome-beta google-chrome-unstable com.google.chrome
spotify|Spotify|spotify spotify-launcher com.spotify.client
obsidian|Obsidian|obsidian md.obsidian.obsidian
telegramdesktop|Telegram|telegram-desktop telegram-desktop-bin org.telegram.desktop
signal|Signal|signal-desktop signal-desktop-beta org.signal.signal
zoom|Zoom|zoom us.zoom.zoom
zoomus.conf|Zoom|zoom us.zoom.zoom
teams-for-linux|Teams for Linux|teams-for-linux teams-for-linux-bin com.github.ismaelmartinez.teams_for_linux
microsoft-edge|Microsoft Edge|microsoft-edge-stable-bin microsoft-edge-beta-bin com.microsoft.edge
bravesoftware|Brave|brave brave-bin brave-browser com.brave.browser
vivaldi|Vivaldi|vivaldi vivaldi-snapshot com.vivaldi.vivaldi
1password|1Password|1password 1password-beta com.onepassword.onepassword
bitwarden|Bitwarden|bitwarden bitwarden-bin com.bitwarden.desktop
postman|Postman|postman postman-bin com.getpostman.postman
dbeaverdata|DBeaver|dbeaver dbeaver-ce io.dbeaver.dbeaverce
jetbrains|JetBrains IDEs|intellij-idea-community-edition intellij-idea-ultimate-edition pycharm-community-edition pycharm-professional webstorm phpstorm goland rider clion rustrover datagrip jetbrains-toolbox
typora|Typora|typora
notion-app|Notion|notion-app notion-app-electron
whatsapp-for-linux|WhatsApp|whatsapp-for-linux
steam|Steam|steam steam-native-runtime com.valvesoftware.steam
heroic|Heroic|heroic-games-launcher heroic-games-launcher-bin com.heroicgameslauncher.hgl
lutris|Lutris|lutris net.lutris.lutris
libreoffice|LibreOffice|libreoffice-fresh libreoffice-still org.libreoffice.libreoffice
gimp|GIMP|gimp org.gimp.gimp
inkscape|Inkscape|inkscape org.inkscape.inkscape
obs-studio|OBS Studio|obs-studio com.obsproject.studio
blender|Blender|blender org.blender.blender
kdenlive|Kdenlive|kdenlive org.kde.kdenlive
audacity|Audacity|audacity org.audacityteam.audacity
thunderbird|Thunderbird|thunderbird org.mozilla.thunderbird
figma-linux|Figma|figma-linux figma-linux-bin io.github.figma_linux.figma_linux
localsend|LocalSend|localsend localsend-bin org.localsend.localsend_app
ALIASES
}

leftover_lc() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }

# Lower-case names that count as installed, one per line (deduplicated).
leftover_owner_index() {
  local d f
  {
    pacman -Qq 2>/dev/null || true
    # Paths installed packages ship: usr/share/NAME, usr/lib/NAME, opt/NAME,
    # etc/NAME, usr/bin/NAME (the files lists in the local database).
    # shellcheck disable=SC2016 # awk fields, not shell ones
    for f in "$ROOT"/var/lib/pacman/local/*/files; do
      [[ -f "$f" ]] && printf '%s\n' "$f"
    done | xargs -r -d '\n' awk -F/ '
      $1 == "usr" && ($2 == "share" || $2 == "lib" || $2 == "lib32" || $2 == "bin" || $2 == "libexec") && $3 != "" { print $3 }
      ($1 == "opt" || $1 == "etc") && $2 != "" { print $2 }
      $1 == "etc" && $2 == "xdg" && $3 != "" { print $3 }
    ' 2>/dev/null || true
    for d in "$ROOT/usr/share/applications" "$HOME/.local/share/applications" \
      "$ROOT/var/lib/flatpak/exports/share/applications" "$HOME/.local/share/flatpak/exports/share/applications"; do
      [[ -d "$d" ]] || continue
      for f in "$d"/*.desktop; do
        [[ -f "$f" ]] || continue
        f=${f##*/}; f=${f%.desktop}
        printf '%s\n' "$f" "${f##*.}"
      done
      awk -F= '
        $1 == "StartupWMClass" { print $2 }
        $1 == "Exec" { split($2, a, " "); n = split(a[1], b, "/"); print b[n] }
      ' "$d"/*.desktop 2>/dev/null || true
    done
    for d in "$ROOT/var/lib/flatpak/app" "$HOME/.local/share/flatpak/app"; do
      [[ -d "$d" ]] || continue
      for f in "$d"/*; do
        [[ -d "$f" ]] || continue
        f=${f##*/}
        printf '%s\n' "$f" "${f##*.}"
      done
    done
    # Commands: PATH plus the per-user tool homes, and mise's tools.
    local IFS=:
    for d in $PATH "$HOME/.local/bin" "$HOME/.cargo/bin" "$HOME/.bun/bin" "$HOME/go/bin" \
      "$HOME/.local/share/mise/shims" "$HOME/.local/share/mise/installs"; do
      [[ -d "$d" ]] || continue
      find "$d" -maxdepth 1 -mindepth 1 -printf '%f\n' 2>/dev/null || true
    done
  } | tr '[:upper:]' '[:lower:]' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//' | awk 'NF && !seen[$0]++'
}

# Ownership of one folder name. Prints "owned", or "known|App" (a known app
# that is not installed), or "unknown". Needs the index file in $1.
leftover_owner() {
  local index="$1" name="$2" root="$3" lc base n alias app owners o
  lc=$(leftover_lc "$name")
  lc=${lc#.}
  local -a names=("$lc" "${lc// /-}" "${lc%.conf}")
  # Reverse-DNS ids (Flatpak, Electron) also by their last part.
  if [[ "$lc" =~ ^[a-z0-9_-]+(\.[a-z0-9_-]+){2,}$ ]]; then names+=("${lc##*.}"); fi
  for base in "${lc%-desktop}" "${lc%-bin}" "${lc%-electron}"; do names+=("$base"); done
  for n in "${names[@]}"; do
    [[ -n "$n" ]] && grep -qxF -- "$n" "$index" && { echo owned; return; }
  done
  while IFS='|' read -r alias app owners; do
    [[ "$alias" == "$lc" ]] || continue
    for o in $owners; do
      grep -qxF -- "$o" "$index" && { echo owned; return; }
    done
    echo "known|$app"
    return
  done < <(leftover_aliases)
  if [[ "$root" == .var/app && "$lc" =~ ^[a-z0-9_-]+(\.[a-z0-9_-]+){2,}$ ]]; then
    echo "known|$name"
    return
  fi
  echo unknown
}

leftover_skipped() { # ROOT NAME
  local lc
  lc=$(leftover_lc "$2")
  [[ "$lc" =~ $LEFTOVER_KEEP_RE ]] && return 0
  [[ "${lc#.}" =~ $LEFTOVER_KEEP_RE ]] && return 0
  [[ "$1/$lc" =~ $LEFTOVER_CLEANUP_RE ]]
}

# Confidence: high = a known app that is not installed and its folder is
# untouched for 30 days; medium = the same but touched lately, or an
# unknown folder untouched for 180 days; low = an unknown folder touched
# lately (no Trash total, a stronger warning).
leftover_confidence() { # OWNER MTIME
  local now age
  now=$(date +%s)
  age=$(((now - $2) / 86400))
  case "$1" in
    known*) if [[ "$age" -ge 30 ]]; then echo high; else echo medium; fi ;;
    *) if [[ "$age" -ge 180 ]]; then echo medium; else echo low; fi ;;
  esac
}

# leftovers-list [MIN_MIB]  ->  bytes \t mtime \t confidence \t app \t path
leftovers_list() {
  local min="${1:-1}" home index rel root d name owner mtime bytes app
  [[ "$min" =~ ^[1-9][0-9]{0,6}$ ]] || { echo "refusing: invalid size '$min'" >&2; exit 2; }
  home=$(home_real) || return 0
  index=$(mktemp "${TMPDIR:-/tmp}/tidy-owners.XXXXXX")
  leftover_owner_index > "$index"
  for rel in "${LEFTOVER_ROOTS[@]}"; do
    root="$home/$rel"
    [[ -d "$root" && ! -L "$root" ]] || continue
    for d in "$root"/* "$root"/.[!.]*; do
      [[ -d "$d" && ! -L "$d" ]] || continue
      name=${d##*/}
      [[ "$name" == *$'\n'* || "$name" == *$'\t'* ]] && continue
      leftover_skipped "$rel" "$name" && continue
      owner=$(leftover_owner "$index" "$name" "$rel")
      [[ "$owner" == owned ]] && continue
      bytes=$(bytes_of "$d")
      [[ "${bytes:-0}" -ge $((min * 1048576)) ]] || continue
      mtime=$(newest_mtime "$d")
      app=""; [[ "$owner" == known* ]] && app=${owner#known|}
      printf '%s\t%s\t%s\t%s\t%s\n' "$bytes" "$mtime" "$(leftover_confidence "$owner" "$mtime")" "$app" "$d"
    done
  done | sort -t $'\t' -k1,1nr | head -200 || true
  rm -f "$index"
}

# A folder leftovers-trash may move: a real folder right inside one of the
# roots, not kept, and still without an owner. Prints its path.
leftover_target() {
  local target home rel parent name index owner
  target=$(home_target "$1") || return 1
  [[ -d "$target" ]] || return 1
  home=$(home_real) || return 1
  parent=${target%/*}; name=${target##*/}
  for rel in "${LEFTOVER_ROOTS[@]}"; do
    [[ "$parent" == "$home/$rel" ]] || continue
    leftover_skipped "$rel" "$name" && return 1
    index=$(mktemp "${TMPDIR:-/tmp}/tidy-owners.XXXXXX")
    leftover_owner_index > "$index"
    owner=$(leftover_owner "$index" "$name" "$rel")
    rm -f "$index"
    [[ "$owner" == owned ]] && return 3
    printf '%s\n' "$target"
    return 0
  done
  return 1
}

leftovers_trash() {
  [[ "$#" -eq 0 ]] && exit 0
  local target rc=0
  target=$(leftover_target "$1") || rc=$?
  if [[ "$rc" -eq 3 ]]; then echo "refusing: it belongs to an installed app" >&2; exit 2; fi
  [[ "$rc" -eq 0 ]] || { echo "refusing: not a leftover folder in your home folder" >&2; exit 2; }
  trash_home "$target" || exit 1
  echo "tidy: moved ${target#"$(home_real)"/} to Trash"
}

leftovers_open() {
  [[ "$#" -eq 0 ]] && exit 0
  local target
  target=$(home_target "$1") && [[ -d "$target" ]] || { echo "refusing: not a folder in your home folder" >&2; exit 2; }
  open_dir "$target"
}

# ---------------------------------------------------------------- build dirs
# Rust target/ folders next to a Cargo.toml, untouched for 14 days, inside
# the roots listed in ~/.config/yoyo.system-tidy/roots (one folder per line,
# ~ allowed, # comments) or, without that file, ~/Work, ~/work, ~/projects,
# ~/Projects, ~/code, ~/src, ~/dev and ~/repos.
BUILD_MAX_AGE_DAYS=14
BUILD_MIN_MIB=50   # the list's default floor: a display filter, not a safety rule

build_roots() {
  local home file line p
  home=$(home_real) || return 0
  file="$home/.config/yoyo.system-tidy/roots"
  {
    if [[ -f "$file" && ! -L "$file" ]]; then
      while IFS= read -r line || [[ -n "$line" ]]; do
        line=${line%%#*}
        line=$(sed 's/^[[:space:]]*//; s/[[:space:]]*$//' <<<"$line")
        [[ -n "$line" ]] || continue
        [[ "$line" == "~" ]] && line=$home
        [[ "$line" == \~/* ]] && line="$home/${line#\~/}"
        while [[ "$line" == */ && "$line" != / ]]; do line=${line%/}; done
        printf '%s\n' "$line"
      done < "$file"
    else
      for p in Work work projects Projects code src dev repos; do printf '%s\n' "$home/$p"; done
    fi
  } | while IFS= read -r p; do
    p=$(home_target "$p") && [[ -d "$p" ]] && printf '%s\n' "$p"
  done | awk '!seen[$0]++'
}

# The one test a target/ folder must pass to be listed and, again, right
# before it is cleaned: a real folder named target, a real Cargo.toml beside
# it and nothing in it changed for BUILD_MAX_AGE_DAYS (a build running now,
# or one that just finished, is not stale). The listing also hides folders
# under MIN_MIB; cleaning passes 0, as a folder that shrank is as stale as
# before. Prints bytes and the newest change (seconds); fails otherwise.
build_stale() { # TARGET MIN_MIB
  local t="$1" min="$2" proj mtime bytes cutoff
  [[ -d "$t" && ! -L "$t" && "${t##*/}" == target && "$t" != *$'\t'* ]] || return 1
  proj=${t%/target}
  [[ -f "$proj/Cargo.toml" && ! -L "$proj/Cargo.toml" ]] || return 1
  cutoff=$(($(date +%s) - BUILD_MAX_AGE_DAYS * 86400))
  mtime=$(newest_mtime "$t")
  [[ "$mtime" -le "$cutoff" ]] || return 1
  bytes=$(bytes_of "$t")
  [[ "${bytes:-0}" -ge $((min * 1048576)) ]] || return 1
  printf '%s\t%s\n' "$bytes" "$mtime"
}

# builddirs-list [MIN_MIB]  ->  bytes \t mtime \t target path
builddirs_list() {
  local min="${1:-$BUILD_MIN_MIB}" root t stale
  [[ "$min" =~ ^[1-9][0-9]{0,6}$ ]] || { echo "refusing: invalid size '$min'" >&2; exit 2; }
  while IFS= read -r root; do
    find "$root" -xdev \( -name .git -o -name node_modules \) -prune -o -type d -name target -print -prune 2>/dev/null || true
  done < <(build_roots) | awk '!seen[$0]++' | while IFS= read -r t; do
    stale=$(build_stale "$t" "$min") || continue
    printf '%s\t%s\n' "$stale" "$t"
  done | sort -t $'\t' -k1,1nr | head -200 || true
}

# A target/ folder builddirs-clean may clear. Prints its path.
builddir_target() {
  local target root
  target=$(home_target "$1") || return 1
  [[ -d "$target" && "${target##*/}" == target ]] || return 1
  [[ -f "${target%/target}/Cargo.toml" && ! -L "${target%/target}/Cargo.toml" ]] || return 1
  while IFS= read -r root; do
    [[ "$target" == "$root"/* ]] && { printf '%s\n' "$target"; return 0; }
  done < <(build_roots)
  return 1
}

# cargo clean on exactly that folder (CARGO_TARGET_DIR pins it, offline, no
# toolchain downloads); whatever is left, or no cargo, goes to the Trash.
# The list may be minutes old: the folder is in the roots, has its
# Cargo.toml and has been still for 14 days, checked again now with the
# listing's own test (a build started since, or a Cargo.toml gone, refuse). A failing cargo
# is said in the result before the fallback moves what is left (the age is
# not asked again then: cargo's own deletions touch the folder).
builddirs_clean() {
  [[ "$#" -eq 0 ]] && exit 0
  local target proj out rc=0 last why=""
  target=$(builddir_target "$1") || { echo "refusing: not a Rust target folder in your build roots" >&2; exit 2; }
  build_stale "$target" 0 >/dev/null || {
    echo "refusing: ${target%/target} is no longer a stale build (changed in the last $BUILD_MAX_AGE_DAYS days or no Cargo.toml), refresh the list" >&2
    exit 2
  }
  proj=${target%/target}
  if command -v cargo >/dev/null 2>&1; then
    out=$(cd "$proj" && CARGO_TARGET_DIR="$target" RUSTUP_AUTO_INSTALL=0 timeout 600 cargo clean --offline --manifest-path "$proj/Cargo.toml" </dev/null 2>&1) || rc=$?
    if [[ "$rc" -eq 0 && ! -e "$target" ]]; then echo "tidy: cargo clean in ${proj##*/}"; return 0; fi
    last=$(tail -n1 <<<"$out" | tr -d '\r')
    why="cargo clean failed (exit $rc)${last:+: $last}, "
    [[ -d "$target" ]] || { echo "tidy: $why""nothing left to move" >&2; exit 1; }
  fi
  trash_home "$target" || exit 1
  echo "tidy: ${why}moved ${proj##*/}/target to Trash"
}

builddirs_open() {
  [[ "$#" -eq 0 ]] && exit 0
  local target
  target=$(builddir_target "$1") || { echo "refusing: not a Rust target folder in your build roots" >&2; exit 2; }
  open_dir "${target%/target}"
}

# ---------------------------------------------------------------- backups
# What Omarchy leaves when it resets a config: FILE.bak.<unix time> next to
# it (omarchy-refresh-config, omarchy-refresh-dock, the monitors.lua
# upgrade) and, for a plugin folder without git, plugins/.<id>.bak.<UTC
# YYYYMMDDHHMMSS>[-N] (omarchy-plugin-remove). Plain *.bak files in
# ~/.config are listed too, as "bak" (maybe not Omarchy's).
BACKUP_STAMP_RE='\.bak\.[0-9]{10}$'
BACKUP_PLUGIN_RE='^\..+\.bak\.[0-9]{14}(-[0-9]+)?$'

backup_kind() { # resolved path -> omarchy | plugin | bak, or fails
  local p="$1" cfg name
  cfg="$(home_real)/.config"
  [[ "$p" == "$cfg"/* ]] || return 1
  name=${p##*/}
  if [[ "${p%/*}" == "$cfg/omarchy/plugins" && "$name" =~ $BACKUP_PLUGIN_RE ]]; then echo plugin; return 0; fi
  [[ -f "$p" ]] || return 1
  # Never inside a plugin's own folder.
  [[ "$p" == "$cfg/omarchy/plugins/"*/* ]] && return 1
  if [[ "$name" =~ $BACKUP_STAMP_RE ]]; then echo omarchy; return 0; fi
  if [[ "$name" == ?*.bak ]]; then echo bak; return 0; fi
  return 1
}

# backups-list  ->  bytes \t time (s) \t kind \t path
backups_list() {
  local cfg p kind when stamp
  cfg="$(home_real)/.config"
  [[ -d "$cfg" && ! -L "$cfg" ]] || return 0
  {
    find "$cfg" -xdev -maxdepth 4 -path "$cfg/omarchy/plugins/*" -prune -o -type f \( -name '*.bak.*' -o -name '*.bak' \) -print 2>/dev/null || true
    find "$cfg/omarchy/plugins" -mindepth 1 -maxdepth 1 -name '.*.bak.*' \( -type f -o -type d \) -print 2>/dev/null || true
  } | while IFS= read -r p; do
    [[ -L "$p" || "$p" == *$'\t'* ]] && continue
    kind=$(backup_kind "$p") || continue
    case "$kind" in
      omarchy) when=${p##*.} ;;
      plugin)
        stamp=${p##*.bak.}; stamp=${stamp%%-*}
        when=$(date -u -d "${stamp:0:4}-${stamp:4:2}-${stamp:6:2} ${stamp:8:2}:${stamp:10:2}:${stamp:12:2}" +%s 2>/dev/null || echo 0)
        ;;
      *) when=$(stat -c %Y -- "$p" 2>/dev/null || echo 0) ;;
    esac
    printf '%s\t%s\t%s\t%s\n' "$(bytes_of "$p")" "$when" "$kind" "$p"
  done | sort -t $'\t' -k2,2nr | head -200 || true
}

backup_target() {
  local target
  target=$(home_target "$1") || return 1
  backup_kind "$target" >/dev/null || return 1
  printf '%s\n' "$target"
}

backups_trash() {
  [[ "$#" -eq 0 ]] && exit 0
  local target
  target=$(backup_target "$1") || { echo "refusing: not an Omarchy backup in ~/.config" >&2; exit 2; }
  trash_home "$target" || exit 1
  echo "tidy: moved ${target##*/} to Trash"
}

backups_open() {
  [[ "$#" -eq 0 ]] && exit 0
  local target
  target=$(backup_target "$1") || { echo "refusing: not an Omarchy backup in ~/.config" >&2; exit 2; }
  open_dir "${target%/*}"
}

cmd="${1:-}"
shift || true
case "$cmd" in
  packages-list) packages_list ;;
  packages-orphans) packages_orphans ;;
  packages-last-used) packages_last_used "$@" ;;
  packages-remove) packages_remove "$@" ;;
  packages-pacnew) packages_pacnew ;;
  packages-pacnew-remove) packages_pacnew_remove "$@" ;;
  agents-list) agents_list ;;
  agents-remove) agents_remove "$@" ;;
  webapps-list) webapps_list ;;
  webapps-remove) webapps_remove "$@" ;;
  tui-list) tui_list ;;
  tui-remove) tui_remove "$@" ;;
  autostart-list) autostart_list ;;
  autostart-disable) autostart_disable "$@" ;;
  autostart-enable) autostart_enable "$@" ;;
  systemd-list) systemd_user_list ;;
  systemd-disable) systemd_user_disable "$@" ;;
  systemd-enable) systemd_user_enable "$@" ;;
  cleanup-status) cleanup_status ;;
  cleanup-run) cleanup_run "$@" ;;
  snapshots-configs) snapshots_configs ;;
  snapshots-list) snapshots_list ;;
  snapshots-remove) snapshots_remove "$@" ;;
  bigfiles-list) bigfiles_list "$@" ;;
  bigfiles-trash) bigfiles_trash "$@" ;;
  bigfiles-open) bigfiles_open "$@" ;;
  leftovers-list) leftovers_list "$@" ;;
  leftovers-trash) leftovers_trash "$@" ;;
  leftovers-open) leftovers_open "$@" ;;
  builddirs-list) builddirs_list "$@" ;;
  builddirs-clean) builddirs_clean "$@" ;;
  builddirs-open) builddirs_open "$@" ;;
  backups-list) backups_list ;;
  backups-trash) backups_trash "$@" ;;
  backups-open) backups_open "$@" ;;
  *) echo "unknown command: $cmd" >&2; exit 1 ;;
esac
