#!/usr/bin/env bash
# Fixture tests for scripts/backend.sh. Every command that could change the
# real system (pacman, pkexec, paccache, systemctl, docker, mise, journalctl,
# omarchy*) is a stub that only logs its argv, HOME is a temp dir and
# TIDY_ROOT points the read-only system paths at a fixture tree.
#   tests/backend.sh
# Stub bodies below are single-quoted scripts; their $vars are theirs.
# shellcheck disable=SC2016
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
backend=$here/../scripts/backend.sh
tmp=$(mktemp -d /tmp/tidy-test.XXXXXX)
trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
ok() { printf 'PASS  %s\n' "$1"; pass=$((pass + 1)); }
no() { printf 'FAIL  %s\n      %s\n' "$1" "${2:-}"; fail=$((fail + 1)); }
expect() { if [[ $2 == "$3" ]]; then ok "$1"; else no "$1" "got: $2 | want: $3"; fi; }
expect_has() { if [[ $2 == *"$3"* ]]; then ok "$1"; else no "$1" "missing: $3 in: $2"; fi; }
expect_lacks() { if [[ $2 != *"$3"* ]]; then ok "$1"; else no "$1" "unexpected: $3"; fi; }
exists() { if [[ -e "$2" ]]; then ok "$1"; else no "$1" "gone: $2"; fi; }
gone() { if [[ ! -e "$2" ]]; then ok "$1"; else no "$1" "still there: $2"; fi; }

bin=$tmp/bin; mkdir -p "$bin"
export CALLS=$tmp/calls.log FX=$tmp/fx
mkdir -p "$FX"
: > "$CALLS"
stub() { # stub NAME BODY — BODY runs after the argv is logged
  printf '#!/usr/bin/env bash\nprintf "%%s %%s\\n" "%s" "$*" >> "$CALLS"\n%s\n' "$1" "${2:-exit 0}" > "$bin/$1"
  chmod +x "$bin/$1"
}
stub pacman '
case "$1" in
  -Qeq) cat "$FX/explicit" ;;
  -Qtdq) cat "$FX/orphans" 2>/dev/null; [ -s "$FX/orphans" ] || exit 1 ;;
  -Ql) exit 0 ;;
  -Qq) cat "$FX/explicit" ;;
  -Q) grep -qx -- "$2" "$FX/explicit" || exit 1 ;;
esac'
stub expac 'shift 2; fmt=$1; shift; for p in "$@"; do s=$(grep -P "^$p\t" "$FX/sizes" | cut -f2); s=${s:-0.00 MiB}; if [ "$fmt" = "%n\t%m" ] || [ "$fmt" = "%n\\t%m" ]; then printf "%s\t%s\n" "$p" "$s"; else echo "$s"; fi; done'
# pkexec only logs, unless FX/pkexec-run says to run the root script (minus
# its env PATH=…, so the stubs below stay in reach).
stub pkexec '[ -f "$FX/pkexec.out" ] && cat "$FX/pkexec.out"
[ -f "$FX/pkexec-run" ] || exit 0
if [ "$1" = env ]; then shift; while [ "${1#*=}" != "$1" ]; do shift; done; fi
exec "$@"'
stub snapper 'case "$*" in
  "--csvout --no-headers list-configs --columns config") cat "$FX/snapper-configs" 2>/dev/null ;;
  "--jsonout list -a"|"--jsonout -c root list") cat "$FX/snapper.json" ;;
esac'
stub gio
stub xdg-open
stub setsid '[ "$1" = -f ] && shift; "$@"'
stub paccache 'cat "$FX/paccache" 2>/dev/null'
stub systemctl 'cat "$FX/systemctl.$1.$2" 2>/dev/null; exit 0'
stub docker '[ -f "$FX/docker-denied" ] && { echo "permission denied" >&2; exit 1; }
case "$1 $2" in
  "system df") cat "$FX/docker-df" 2>/dev/null ;;
  "images -f") cat "$FX/docker-dangling" 2>/dev/null ;;
esac'
stub mise
stub journalctl 'cat "$FX/journal" 2>/dev/null'
stub omarchy
stub omarchy-tui-remove
stub omarchy-agent-account-dispatch
stub pgrep 'for n in $(cat "$FX/running" 2>/dev/null); do [ "${!#}" = "$n" ] && exit 0; done; exit 1'
stub sudo 'echo "sudo must never be called" >&2; exit 99'

jq_real=$(command -v jq || true)
[[ -n "$jq_real" ]] && ln -s "$jq_real" "$bin/jq"
export PATH="$bin:/usr/bin:/bin"
export HOME=$tmp/home TIDY_ROOT=$tmp/root XDG_DATA_HOME='' XDG_CACHE_HOME=
mkdir -p "$HOME" "$TIDY_ROOT/usr/share/omarchy/install" "$TIDY_ROOT/var/log" "$TIDY_ROOT/etc"
[[ "$(command -v pkexec)" = "$bin/pkexec" ]] || { echo "stubs not first on PATH, refusing to run" >&2; exit 2; }
B() { bash "$backend" "$@"; }
# rc_of CMD… — CMD's exit status (output dropped), without tripping set -e.
rc_of() { local rc=0; "$@" >/dev/null 2>&1 || rc=$?; echo "$rc"; }
calls() { cat "$CALLS"; }
reset_calls() { : > "$CALLS"; }

# ---------------------------------------------------------------- packages
printf 'base\nhyprland\n' > "$TIDY_ROOT/usr/share/omarchy/install/omarchy-base.packages"
: > "$TIDY_ROOT/usr/share/omarchy/install/omarchy-other.packages"
printf '%s\n' base hyprland steam amd-ucode omarchy-settings v4l2loopback-dkms sudo linux-wifi-hotspot cmake > "$FX/explicit"
printf 'steam\t512.00 MiB\ncmake\t40.10 MiB\nsudo\t7.00 MiB\n' > "$FX/sizes"
printf '[2026-01-02T10:00:00+0200] [ALPM] installed steam (1.0-1)\n[2026-03-04T10:00:00+0200] [ALPM] installed steam-native (1)\n' > "$TIDY_ROOT/var/log/pacman.log"

echo "== protected packages"
list=$(B packages-list)
expect "defaults are not listed" "$(cut -f1 <<<"$list" | tr '\n' ' ')" "amd-ucode cmake linux-wifi-hotspot omarchy-settings steam sudo v4l2loopback-dkms "
expect "protected column" "$(awk -F'\t' '$5=="protected"{printf "%s ", $1}' <<<"$list")" "amd-ucode omarchy-settings sudo v4l2loopback-dkms "
expect "sizes from one expac call" "$(awk -F'\t' '$1=="steam"||$1=="cmake"{printf "%s=%s ", $1, $2}' <<<"$list")" "cmake=40.10 MiB steam=512.00 MiB "
expect "install date: exact name, last install" "$(awk -F'\t' '$1=="steam"{print $3}' <<<"$list")" "2026-01-02"
expect "unknown date" "$(awk -F'\t' '$1=="cmake"{print $3}' <<<"$list")" "unknown"
expect "user apps not protected" "$(awk -F'\t' '$5==""{printf "%s ", $1}' <<<"$list")" "cmake linux-wifi-hotspot steam "
for p in sudo omarchy amd-ucode linux mkinitcpio limine nvidia-dkms base owe omarchy-dev; do
  reset_calls
  rc=0; err=$(B packages-remove cmake "$p" 2>&1) || rc=$?
  expect "remove refuses $p (rc 2, no pkexec)" "$rc:$(calls)" "2:"
done
expect_has "refusal says why" "$err" "protected system package"
reset_calls; expect "option-like names refused" "$(rc_of B packages-remove --):$(calls)" "2:"
reset_calls; expect "flag injection refused" "$(rc_of B packages-remove '-Rdd'):$(calls)" "2:"
reset_calls; B packages-remove steam cmake; expect_has "allowed remove goes through pkexec" "$(calls)" "pkexec env PATH="
expect_has "pacman args end with -- names" "$(calls)" "pacman -Rns --noconfirm -- \"\$@\""


# ---------------------------------------------------------------- agents
echo "== agent caches"
mk() { mkdir -p "$(dirname "$1")"; head -c 2000000 /dev/zero > "$1"; }
for f in .claude/cache/a .claude/paste-cache/b .claude/debug/c .claude/projects/-home-x/memory/MEMORY.md \
  .claude/projects/-home-x/s1.jsonl .claude/history.jsonl .claude/settings.json .claude/.credentials.json \
  .claude/plans/p.md .claude/file-history/f .claude/backups/b \
  .codex/tmp/t .codex/log/l .codex/memories_1.sqlite .codex/goals_1.sqlite .codex/state_5.sqlite-wal \
  .codex/sessions/2026/s.jsonl .codex/auth.json .codex/config.toml .codex/tmp/memories/keep \
  .cache/opencode/x .local/share/opencode/log/y .local/share/opencode/storage/z .local/share/opencode/auth.json; do
  mk "$HOME/$f"
done
st=$(B cleanup-status)
expect "agents size counts only caches" "$(awk -F'\t' '$1=="agents"' <<<"$st")" "$(printf 'agents\t16')"
expect "nothing running" "$(awk -F'\t' '$1=="agents-running"' <<<"$st")" "$(printf 'agents-running\t')"
echo codex > "$FX/running"
expect "running agent reported" "$(B cleanup-status | awk -F'\t' '$1=="agents-running"{print $2}')" "codex"
out=$(B cleanup-run agents)
expect "skip message" "$out" "tidy: skipped running codex"
exists "running codex tmp untouched" "$HOME/.codex/tmp/t"
gone "claude cache cleared" "$HOME/.claude/cache/a"
gone "claude debug cleared" "$HOME/.claude/debug/c"
gone "opencode cache cleared" "$HOME/.cache/opencode/x"
gone "opencode log cleared" "$HOME/.local/share/opencode/log/y"
for f in .claude/projects/-home-x/memory/MEMORY.md .claude/projects/-home-x/s1.jsonl .claude/history.jsonl \
  .claude/settings.json .claude/.credentials.json .claude/plans/p.md .claude/file-history/f .claude/backups/b \
  .codex/memories_1.sqlite .codex/goals_1.sqlite .codex/state_5.sqlite-wal .codex/sessions/2026/s.jsonl \
  .codex/auth.json .codex/config.toml .local/share/opencode/storage/z .local/share/opencode/auth.json; do
  exists "kept $f" "$HOME/$f"
done
: > "$FX/running"
out=$(B cleanup-run agents)
expect "no skip message when idle" "$out" ""
gone "codex tmp cleared when idle" "$HOME/.codex/tmp/t"
exists "memories dir inside a cache dir kept" "$HOME/.codex/tmp/memories/keep"
exists "codex memories still kept" "$HOME/.codex/memories_1.sqlite"

echo "== agent CLIs"
# claude: Omarchy 4.6's package; codex: a mise install (4.5); grok: a stub
# left behind; cursor-agent: nothing.
cp "$FX/explicit" "$FX/explicit.saved"
echo claude-code >> "$FX/explicit"
printf 'claude-code\t250.40 MiB\n' >> "$FX/sizes"
mk "$HOME/.local/share/mise/installs/codex/1.0/bin/codex"
mkdir -p "$HOME/.local/bin" "$HOME/.local/share/applications" "$HOME/.config/omarchy/defaults"
: > "$HOME/.local/bin/grok"
: > "$HOME/.local/share/applications/omarchy-agent-claude.desktop"
echo claude > "$HOME/.config/omarchy/defaults/agent"
list=$(B agents-list)
expect "agent CLIs: package, mise and stub" "$list" "$(printf 'claude\tClaude Code\t250\tpackage\ncodex\tCodex\t2\tmise\ngrok\tGrok\t0\tstub only')"
reset_calls; B agents-remove claude
expect_has "package agent removed with pacman through pkexec" "$(calls)" "pkexec env PATH="
expect_has "...naming its package" "$(calls)" " claude-code"
expect_has "...and its account dispatcher refreshed" "$(calls)" "omarchy-agent-account-dispatch claude"
gone "...its launcher removed" "$HOME/.local/share/applications/omarchy-agent-claude.desktop"
gone "...and the default agent cleared" "$HOME/.config/omarchy/defaults/agent"
reset_calls; B agents-remove codex
expect_lacks "mise agent: no pacman" "$(calls)" "pkexec"
expect_has "mise agent: mise unuse" "$(calls)" "mise unuse -g -y codex"
reset_calls; B agents-remove cursor-agent
expect "4.6-only agent not installed: only looked up" "$(calls)" "pacman -Q cursor-cli"
# Omarchy's installer names the package when it is there.
stub omarchy-install-ai-cli '[ "$1 $2" = "--package codex" ] && echo omarchy-codex-test'
echo omarchy-codex-test >> "$FX/explicit"
expect_has "package name from omarchy-install-ai-cli" "$(B agents-list)" "$(printf 'codex\tCodex\t0\tpackage')"
reset_calls; expect "...still protected when it is a system package" "$(rc_of B agents-remove codex)" "1"
expect_lacks "...so pacman never runs" "$(calls)" "pkexec"
rm -f "$bin/omarchy-install-ai-cli"
cp "$FX/explicit.saved" "$FX/explicit"


# ---------------------------------------------------------------- sizes
echo "== reclaimable sizes"
mkdir -p "$TIDY_ROOT/var/cache/pacman/pkg"; head -c 3000000 /dev/zero > "$TIDY_ROOT/var/cache/pacman/pkg/x.pkg.tar.zst"
printf '\n==> finished dry run: 49 candidates (disk space saved: 289.42 MiB)\n' > "$FX/paccache"
st=$(B cleanup-status)
v() { awk -F'\t' -v k="$1" '$1==k{print $2}' <<<"$st"; }
expect "pacman = paccache dry-run saving" "$(v pacman)" "289"
expect "pacman-total = whole cache" "$(v pacman-total)" "3"
expect_has "paccache dry run only" "$(calls)" "paccache -d -u -k0"
expect_lacks "paccache never -r in status" "$(calls)" "paccache -r"
printf '\n==> finished dry run: 3 candidates (disk space saved: 1.50 GiB)\n' > "$FX/paccache"
st=$(B cleanup-status); expect "GiB converted" "$(v pacman)" "1536"
printf '==> no candidate packages found for pruning\n' > "$FX/paccache"
st=$(B cleanup-status); expect "nothing to prune" "$(v pacman)" "0"
printf 'Images|1.2GB (50%%)\nContainers|512MB (100%%)\nLocal Volumes|9GB (90%%)\nBuild Cache|980.5kB\n' > "$FX/docker-df"
printf '100MB\n20MB\n' > "$FX/docker-dangling"
st=$(B cleanup-status); expect "docker = containers + build cache + dangling, no volumes" "$(v docker)" "633"
touch "$FX/docker-denied"
st=$(B cleanup-status); expect "docker socket denied -> 0 (was '00')" "$(v docker)" "0"
rm -f "$FX/docker-denied"

# ---------------------------------------------------------------- startup
echo "== startup"
ua=$HOME/.config/autostart sa=$TIDY_ROOT/etc/xdg/autostart
mkdir -p "$ua" "$sa"
printf '[Desktop Entry]\nExec=/usr/bin/gnome-keyring-daemon\n' > "$sa/gnome-keyring-secrets.desktop"
printf '[Desktop Entry]\nExec=fcitx5\n' > "$sa/org.fcitx.Fcitx5.desktop"
printf '[Desktop Entry]\nExec=steam -silent\nhidden = TRUE\n' > "$ua/steam.desktop"
printf '[Desktop Entry]\nExec=mine\n' > "$HOME/real-mine.desktop"; ln -s "$HOME/real-mine.desktop" "$ua/mine.desktop"
list=$(B autostart-list)
expect "case/space-insensitive Hidden" "$(grep '^steam' <<<"$list" | cut -f2)" "disabled"
expect "vendor entry is system" "$(grep '^gnome-keyring-secrets' <<<"$list" | cut -f2,4)" "$(printf 'enabled\tsystem')"
B autostart-disable gnome-keyring-secrets
expect "disable vendor = stub override" "$(grep -c '^Exec' "$ua/gnome-keyring-secrets.desktop"):$(grep -c '^Hidden=true' "$ua/gnome-keyring-secrets.desktop")" "0:1"
expect "vendor file untouched" "$(cat "$sa/gnome-keyring-secrets.desktop")" "$(printf '[Desktop Entry]\nExec=/usr/bin/gnome-keyring-daemon')"
expect "listed disabled" "$(B autostart-list | grep '^gnome-keyring-secrets' | cut -f2)" "disabled"
B autostart-enable gnome-keyring-secrets
gone "enable drops our stub" "$ua/gnome-keyring-secrets.desktop"
expect "listed enabled again" "$(B autostart-list | grep '^gnome-keyring-secrets' | cut -f2)" "enabled"
B autostart-enable steam
expect "enable user entry keeps Exec, drops Hidden" "$(cat "$ua/steam.desktop")" "$(printf '[Desktop Entry]\nExec=steam -silent')"
B autostart-disable steam
expect "disable user entry appends Hidden" "$(tail -1 "$ua/steam.desktop")" "Hidden=true"
rc=0; err=$(B autostart-disable mine 2>&1) || rc=$?
expect "symlinked entry refused" "$rc" "3"
expect_has "symlink message" "$err" "symlink"
expect "symlink target untouched" "$(cat "$HOME/real-mine.desktop")" "$(printf '[Desktop Entry]\nExec=mine')"
B autostart-disable ../escape; gone "path in name is stripped to basename" "$HOME/.config/escape.desktop"
rm -f "$ua/escape.desktop"
for bad in .. .hidden -x; do expect "bad autostart name '$bad' refused" "$(rc_of B autostart-disable "$bad")" "2"; done

printf 'fluxd.service enabled enabled\nold.timer disabled enabled\nvendor.service enabled enabled\n' > "$FX/systemctl.--user.list-unit-files"
cat > "$bin/systemctl" <<'S'
#!/usr/bin/env bash
printf "systemctl %s\n" "$*" >> "$CALLS"
case "$*" in
  *list-unit-files*) cat "$FX/systemctl.--user.list-unit-files" ;;
  *"show vendor.service"*) echo /usr/lib/systemd/user/vendor.service ;;
  *"show "*) set -- $*; echo "$HOME/.config/systemd/user/$3" ;;
esac
exit 0
S
chmod +x "$bin/systemctl"
expect "systemd list: user units incl. disabled, no vendor" "$(B systemd-list | cut -f1,2 | tr '\t\n' ': ')" "fluxd.service:enabled old.timer:disabled "
reset_calls; B systemd-disable fluxd.service; expect_has "disable --now --" "$(calls)" "systemctl --user disable --now -- fluxd.service"
reset_calls; B systemd-enable old.timer; expect_has "enable --now --" "$(calls)" "systemctl --user enable --now -- old.timer"
reset_calls; expect "vendor unit refused" "$(rc_of B systemd-disable vendor.service):$(calls | grep -c disable || true)" "2:0"
reset_calls; expect "option-like unit refused" "$(rc_of B systemd-disable --global):$(calls)" "2:"


echo "== journal / browser"
printf 'Archived and active journals take up 171.4M in the file system.\n' > "$FX/journal"
st=$(B cleanup-status)
expect "journal reclaimable = size - 100 MiB" "$(v journal)" "71.4"
expect "journal total kept" "$(v journal-total)" "171.4"
printf 'Archived and active journals take up 80.0M in the file system.\n' > "$FX/journal"
st=$(B cleanup-status); expect "journal under 100 MiB -> 0" "$(v journal)" "0.0"
mk "$HOME/.cache/google-chrome/Default/Cache/x"; mk "$HOME/.cache/BraveSoftware/Brave-Browser/Default/Cache/y"
mk "$HOME/.cache/mozilla/firefox/abc.default/cache2/entries/z"; mk "$HOME/.config/google-chrome/Default/Cookies"
st=$(B cleanup-status); expect "browser counts chrome+brave+firefox" "$(v browser)" "6"
echo chrome > "$FX/running"
out=$(B cleanup-run browser)
expect "running chrome skipped" "$out" "tidy: skipped running chrome"
exists "chrome cache kept while running" "$HOME/.cache/google-chrome/Default/Cache/x"
gone "brave cache cleared" "$HOME/.cache/BraveSoftware/Brave-Browser"
gone "firefox cache2 cleared" "$HOME/.cache/mozilla/firefox/abc.default/cache2/entries"
exists "firefox profile dir kept" "$HOME/.cache/mozilla/firefox/abc.default/cache2"
exists "chrome profile (cookies) never touched" "$HOME/.config/google-chrome/Default/Cookies"
: > "$FX/running"


# ---------------------------------------------------------------- disk
echo "== snapshots"
reset_calls; expect "no snapper config: nothing listed, no pkexec" "$(B snapshots-list):$(calls | grep -c pkexec || true)" ":0"
printf 'root\n' > "$FX/snapper-configs"
cat > "$FX/snapper.json" <<'EOF'
{"root":[
 {"number":0,"default":false,"active":false,"date":"","used-space":null,"description":"current"},
 {"number":3,"default":false,"active":false,"date":"2026-11-01 10:00:00","used-space":1048576,"description":"before update"},
 {"number":4,"default":true,"active":false,"date":"2026-11-02 10:00:00","used-space":null,"description":"default one"},
 {"number":5,"default":false,"active":false,"date":"2026-11-03 10:00:00","used-space":2048,"description":"booted\tone"},
 {"number":6,"default":false,"active":true,"date":"2026-11-04 10:00:00","used-space":4096,"description":"mounted"},
 {"number":7,"default":false,"active":false,"date":"2026-11-05 10:00:00","used-space":8192,"description":"newest"}
]}
EOF
mkdir -p "$TIDY_ROOT/proc"
echo "BOOT_IMAGE=/vmlinuz root=/dev/mapper/root rootflags=subvol=@/.snapshots/5/snapshot rw" > "$TIDY_ROOT/proc/cmdline"
cp "$FX/snapper.json" "$FX/pkexec.out"
reset_calls; list=$(B snapshots-list)
expect "snapshots listed through one pkexec" "$(calls | grep pkexec)" "pkexec snapper --jsonout list -a"
expect "snapshot 0 is not listed" "$(cut -f2 <<<"$list" | tr '\n' ' ')" "3 4 5 6 7 "
expect "keep reasons: default, booted (cmdline), active, newest" "$(cut -f5 <<<"$list" | tr '\n' ',')" ",default,booted,booted,newest,"
expect "unknown size is -1" "$(awk -F'\t' '$2==4{print $4}' <<<"$list")" "-1"
expect "description keeps one line" "$(awk -F'\t' '$2==5{print $6}' <<<"$list")" "booted one"
rm -f "$FX/pkexec.out"
for bad in "root 0" "root -1" "root 3x" "nope 3" "root" "../x 3"; do
  reset_calls
  # shellcheck disable=SC2086 # split on purpose
  expect "snapshots-remove refuses '$bad' (rc 2, no pkexec)" "$(rc_of B snapshots-remove $bad):$(calls | grep -c pkexec || true)" "2:0"
done
touch "$FX/pkexec-run"
for n in 4 5 6 7 9; do
  reset_calls; rc=$(rc_of B snapshots-remove root "$n")
  expect "kept or missing snapshot $n refused as root, no delete" "$rc:$(calls | grep -c 'snapper -c root delete' || true)" "2:0"
done
reset_calls; out=$(B snapshots-remove root 3)
expect_has "deletable snapshot deleted with snapper" "$(calls)" "snapper -c root delete 3"
expect "delete reports" "$out" "tidy: deleted snapshot 3"
rm -f "$FX/pkexec-run"

echo "== large files"
mkdir -p "$HOME/Games/Heroic/x" "$HOME/lib/steamapps/common" "$HOME/Downloads" "$HOME/.cache/big" "$HOME/proj/.git" "$HOME/proj/node_modules" "$HOME/.local/share/Trash/files" "$HOME/.config/app"
for f in Downloads/big.iso Downloads/small.txt .cache/big/blob proj/.git/pack proj/node_modules/blob .local/share/Trash/files/old .config/app/db "Downloads/two words.mkv"; do : > "$HOME/$f"; done
truncate -s 3M "$HOME/Games/Heroic/x/pak" "$HOME/lib/steamapps/common/pak"
truncate -s 3M "$HOME/Downloads/big.iso" "$HOME/.cache/big/blob" "$HOME/proj/.git/pack" "$HOME/proj/node_modules/blob" "$HOME/.local/share/Trash/files/old" "$HOME/.config/app/db"
truncate -s 2M "$HOME/Downloads/two words.mkv"
truncate -s 1K "$HOME/Downloads/small.txt"
ln -s "$HOME/Downloads/big.iso" "$HOME/link.iso"
list=$(B bigfiles-list 1)
expect "large files: biggest first, stores, games and links skipped" "$(cut -f3 <<<"$list" | sed "s#$HOME/##" | tr '\n' '|')" "Downloads/big.iso|Downloads/two words.mkv|"
expect "size in bytes" "$(head -1 <<<"$list" | cut -f1)" "3145728"
expect "threshold" "$(B bigfiles-list 3 | wc -l)" "1"
reset_calls; expect "bad threshold refused" "$(rc_of B bigfiles-list 0)$(rc_of B bigfiles-list x)" "22"
reset_calls; out=$(B bigfiles-trash "$HOME/Downloads/two words.mkv")
expect "trash goes through gio trash" "$(calls)" "gio trash -- $HOME/Downloads/two words.mkv"
expect "trash reports" "$out" "tidy: moved two words.mkv to Trash"
exists "never deleted by tidy itself" "$HOME/Downloads/two words.mkv"
for bad in "$HOME/Games/Heroic/x/pak" "$HOME/lib/steamapps/common/pak" "$HOME/link.iso" "$HOME/.cache/big/blob" "$HOME/proj/.git/pack" "$HOME/.config/app/db" "$HOME/Downloads" "$tmp/calls.log" "$HOME/nope" "$HOME/Downloads/../../calls.log"; do
  reset_calls; expect "trash refuses ${bad#"$tmp"/} (rc 2, no gio)" "$(rc_of B bigfiles-trash "$bad"):$(calls)" "2:"
done
reset_calls; B bigfiles-open "$HOME/Downloads/big.iso"
expect "open folder: the containing folder, detached" "$(calls | grep ^setsid)" "setsid -f xdg-open $HOME/Downloads"
reset_calls; expect "open refuses outside home" "$(rc_of B bigfiles-open /etc/passwd):$(calls)" "2:"

# ---------------------------------------------------------------- 1.7.0: home only
# Dev caches, leftovers, build folders and backups: everything in $HOME,
# never pkexec or sudo, removals through the tool or gio trash (a stub that
# only logs, so the files stay and later sizes do not change).
reset_calls
old() { find "$1" -exec touch -d "$2" {} +; }
have_sys() { PATH=/usr/bin:/bin command -v "$1" >/dev/null 2>&1; }

echo "== dev caches"
# Every tool is a stub that logs its argv (and the environment variable that
# pins its folder) and answers the path query; FX files steer the answers:
# npm-cache, go-env, nuget-list, yarn-version, sdks; tool-fail makes a clean
# fail, query-fail makes the path query fail.
for f in .npm/_cacache/x .npm/_npx/y .npm/_logs/kept .nuget/packages/a .local/share/NuGet/v3-cache/b \
  .local/share/NuGet/plugins-cache/p .cache/chrome-devtools-mcp/c .cargo/registry/d go/pkg/mod/e .cache/go-build/f \
  .cache/pip/g .cache/yarn/v6/h .yarn/berry/cache/i .local/share/pnpm/store/v10/j; do
  mk "$HOME/$f"
done
stub npm 'if [ "$1 $2 $3" = "config get cache" ]; then
  [ -f "$FX/query-fail" ] && exit 1
  cat "$FX/npm-cache" 2>/dev/null || echo "$HOME/.npm"; exit 0
fi
if [ "$1 $2" = "cache clean" ] && [ -f "$FX/tool-fail" ]; then echo "npm error EACCES: permission denied" >&2; exit 3; fi'
stub pip 'if [ "$1 $2" = "cache dir" ]; then echo "$HOME/.cache/pip"; exit 0; fi
printf "env PIP_CACHE_DIR=%s\n" "$PIP_CACHE_DIR" >> "$CALLS"
[ -f "$FX/tool-fail" ] && { echo "ERROR: pip cache disabled" >&2; exit 2; }; exit 0'
stub go 'if [ "$1" = env ]; then cat "$FX/go-env" 2>/dev/null || printf "%s\n%s\n" "$HOME/go/pkg/mod" "$HOME/.cache/go-build"; exit 0; fi
printf "env GOMODCACHE=%s GOCACHE=%s\n" "$GOMODCACHE" "$GOCACHE" >> "$CALLS"'
stub yarn 'case "$1 $2" in
  "--version ") cat "$FX/yarn-version" 2>/dev/null || echo 1.22.22 ;;
  "cache dir") echo "$HOME/.cache/yarn/v6" ;;
  "config get") echo "$HOME/.yarn/berry/cache" ;;
esac'
stub pnpm 'case "$1 $2" in "store path") echo "$HOME/.local/share/pnpm/store/v10" ;; esac'
stub cargo
stub dotnet 'case "$1" in
  --list-sdks) cat "$FX/sdks" 2>/dev/null ;;
  nuget) [ "$4" = --list ] && cat "$FX/nuget-list" 2>/dev/null
    [ "$4" = --clear ] && printf "nuget-env %s %s %s\n" "$NUGET_PACKAGES" "$NUGET_HTTP_CACHE_PATH" "$NUGET_PLUGINS_CACHE_PATH" >> "$CALLS" ;;
esac; exit 0'
devp() { B cleanup-status | awk -F'\t' -v k="dev-path-$1" '$1==k{print $2}'; }
devskip() { B cleanup-status | awk -F'\t' -v k="dev-skipped-$1" '$1==k{print $2}'; }
rel() { sed "s#$HOME/##" | tr '\n' ' '; }
clean() { # KEY [PATH...]  (stdout in $out, stderr in $err, status in $rc)
  rc=0; out=$(B cleanup-run "dev-$1" "${@:2}" 2>"$tmp/err") || rc=$?; err=$(cat "$tmp/err")
}

st=$(B cleanup-status)
expect "per-tool rows" "$(awk -F'\t' '$1 ~ /^dev-[a-z-]+$/ && $1 !~ /^dev-(orphans|path|skipped)/ { printf "%s=%s ", substr($1, 5), $2 }' <<<"$st")" \
  "pip=2 npm=4 cargo=2 go=4 bun=0 yarn=4 pnpm=2 nuget=6 devtools-mcp=2 "
expect "the old combined dev row is gone" "$(v dev)" ""
expect "npm: the folders it asked npm for" "$(devp npm | rel)" ".npm/_cacache .npm/_npx "
expect "go: module and build cache from go env" "$(devp go | rel)" "go/pkg/mod .cache/go-build "
expect "pip, pnpm, yarn 1 resolved by their tools" "$(devp pip | rel)|$(devp pnpm | rel)|$(devp yarn | rel)" ".cache/pip |.local/share/pnpm/store/v10 |.cache/yarn/v6 .yarn/berry/cache "
expect "cargo and devtools-mcp: fixed folders" "$(devp cargo | rel)|$(devp devtools-mcp | rel)" ".cargo/registry |.cache/chrome-devtools-mcp "
expect "nothing skipped so far" "$(devskip go)$(devskip npm)" ""

echo "-- tool gone: leftovers, Trash"
if have_sys bun; then echo "SKIP  bun is installed system-wide, tool-gone check skipped"
else
  mk "$HOME/.bun/install/cache/z"
  st=$(B cleanup-status)
  expect "bun gone (and dotnet without an SDK): orphans" "$(v dev-orphans)" "bun nuget"
  mapfile -t P < <(devp bun); reset_calls; clean bun "${P[@]}"
  expect "bun gone: its cache to Trash, no tool run" "$(calls | grep -c -e '^bun ' || true):$(calls | grep gio)" "0:gio trash -- $HOME/.bun/install/cache"
  expect "bun message" "$out" "tidy: moved the bun leftovers to Trash"
fi
mapfile -t P < <(devp nuget); reset_calls; clean nuget "${P[@]}"
expect "NuGet, no SDK: packages and data folder to Trash" "$(calls | grep gio | rel)" "gio trash -- .nuget/packages gio trash -- .local/share/NuGet "
expect_lacks "...dotnet never asked to clear" "$(calls)" "dotnet nuget"
exists "NuGet config folder untouched" "$HOME/.nuget"
stub bun 'if [ "$1 $2" = "pm cache" ] && [ -z "${3:-}" ]; then echo "$HOME/.bun/install/cache"; exit 0; fi
printf "env BUN_INSTALL_CACHE_DIR=%s\n" "$BUN_INSTALL_CACHE_DIR" >> "$CALLS"'

echo "-- tool present: its own command, pinned to the confirmed folder"
mapfile -t P < <(devp npm); reset_calls; clean npm "${P[@]}"
expect_has "npm cache clean on exactly that folder" "$(calls)" "npm cache clean --force --cache $HOME/.npm"
expect "...and the npx folder to Trash, nothing else" "$(calls | grep gio)" "gio trash -- $HOME/.npm/_npx"
expect "npm message" "$out" "tidy: npm cleared its cache"
mapfile -t P < <(devp pip); reset_calls; clean pip "${P[@]}"
expect_has "pip purge, pinned by PIP_CACHE_DIR" "$(calls)" "env PIP_CACHE_DIR=$HOME/.cache/pip"
expect_has "...pip cache purge" "$(calls)" "pip cache purge"
mapfile -t P < <(devp go); reset_calls; clean go "${P[@]}"
expect_has "go: modcache pinned" "$(calls)" "env GOMODCACHE=$HOME/go/pkg/mod GOCACHE="
expect_has "...go clean -modcache" "$(calls)" "go clean -modcache"
expect_has "go: build cache pinned" "$(calls)" "env GOMODCACHE= GOCACHE=$HOME/.cache/go-build"
expect_has "...go clean -cache" "$(calls)" "go clean -cache"
mapfile -t P < <(devp bun); reset_calls; clean bun "${P[@]}"
expect_has "bun: pinned by BUN_INSTALL_CACHE_DIR" "$(calls)" "env BUN_INSTALL_CACHE_DIR=$HOME/.bun/install/cache"
expect_has "...bun pm cache rm" "$(calls)" "bun pm cache rm"
mapfile -t P < <(devp pnpm); reset_calls; clean pnpm "${P[@]}"
expect_has "pnpm store prune with its store dir" "$(calls)" "pnpm store prune --store-dir $HOME/.local/share/pnpm/store/v10"
mapfile -t P < <(devp yarn); reset_calls; clean yarn "${P[@]}"
expect_has "yarn 1: cache clean on its folder" "$(calls)" "yarn cache clean --cache-folder $HOME/.cache/yarn/v6"
expect "...the Berry global cache to Trash" "$(calls | grep gio)" "gio trash -- $HOME/.yarn/berry/cache"
echo 3.6.4 > "$FX/yarn-version"
expect "yarn Berry: only its cache folder" "$(devp yarn | rel)" ".yarn/berry/cache "
mapfile -t P < <(devp yarn); reset_calls; clean yarn "${P[@]}"
expect "yarn Berry: Trash, no clean command" "$(calls | grep -c 'yarn cache clean' || true):$(calls | grep gio)" "0:gio trash -- $HOME/.yarn/berry/cache"
rm -f "$FX/yarn-version"
echo "8.0.100 [/usr/share/dotnet/sdk]" > "$FX/sdks"
printf '%s\n' "global-packages: $HOME/.nuget/packages" "info : http-cache: $HOME/.local/share/NuGet/v3-cache" \
  "plugins-cache: $HOME/.local/share/NuGet/plugins-cache" "temp: $tmp/outside/scratch" > "$FX/nuget-list"
mk "$tmp/outside/scratch/s"
st=$(B cleanup-status)
expect "NuGet with an SDK is no orphan" "$(v dev-orphans | grep -c nuget || true)" "0"
expect "NuGet: the folders dotnet lists inside home" "$(devp nuget | rel)" ".nuget/packages .local/share/NuGet/v3-cache .local/share/NuGet/plugins-cache "
expect "...the one outside home is skipped, not measured" "$(devskip nuget | sed "s#$tmp/##")" "outside/scratch"
mapfile -t P < <(devp nuget); reset_calls; clean nuget "${P[@]}"
expect "NuGet: one clear per listed folder" "$(calls | grep -o 'nuget locals [a-z-]* --clear' | tr '\n' ',')" "nuget locals global-packages --clear,nuget locals http-cache --clear,nuget locals plugins-cache --clear,"
expect_has "...each pinned by its environment variable to the confirmed folder" "$(calls | grep '^nuget-env' | rel)" "nuget-env .nuget/packages  "
expect_has "...(http cache)" "$(calls | grep '^nuget-env' | rel)" "nuget-env  .local/share/NuGet/v3-cache "
expect_lacks "...never temp (outside home), never all, nothing to Trash" "$(calls)" "locals temp"
expect_lacks "...not all" "$(calls)" "locals all --clear"
expect "...no Trash" "$(calls | grep -c gio || true)" "0"
exists "outside folder untouched" "$tmp/outside/scratch/s"
rm -f "$FX/sdks" "$FX/nuget-list"
mapfile -t P < <(devp cargo); reset_calls; clean cargo "${P[@]}"
expect "cargo: registry to Trash (no cache command)" "$(calls | grep gio)" "gio trash -- $HOME/.cargo/registry"
expect "cargo message" "$out" "tidy: moved the cargo cache to Trash"
mapfile -t P < <(devp devtools-mcp); reset_calls; clean devtools-mcp "${P[@]}"
expect "devtools-mcp to Trash" "$(calls | grep gio)" "gio trash -- $HOME/.cache/chrome-devtools-mcp"

echo "-- the confirmed folders are the ones that are cleaned"
mapfile -t OLD < <(devp npm)
reset_calls; clean npm
expect "no folders given: refused (rc 2), nothing cleaned" "$rc:$(calls | grep -c -e 'cache clean' -e gio || true)" "2:0"
expect_has "...says to refresh" "$err" "no confirmed cache folders"
for bad in "$HOME/.npm" "$HOME/.npm/_cacache" "$HOME/.npm/_logs" /etc "$HOME/.npm/_cacache $HOME/.npm/_npx $HOME/.npm/_logs"; do
  read -r -a badv <<<"$bad"
  reset_calls; clean npm "${badv[@]}"
  expect "other folders than the resolved ones refused: ${bad//$HOME\//} (rc 2)" "$rc:$(calls | grep -c -e 'cache clean' -e gio || true)" "2:0"
done
expect_has "...says they changed" "$err" "cache folders changed since the list was read"
echo "$HOME/custom/npmc" > "$FX/npm-cache"
mk "$HOME/custom/npmc/_cacache/x"; mk "$HOME/custom/npmc/_npx/y"
expect "npm relocated: the status follows the tool" "$(devp npm | rel)" "custom/npmc/_cacache custom/npmc/_npx "
reset_calls; clean npm "${OLD[@]}"
expect "the old (shown) folders refused after the move (rc 2, nothing cleaned)" "$rc:$(calls | grep -c -e 'cache clean' -e gio || true)" "2:0"
mapfile -t P < <(devp npm); reset_calls; clean npm "${P[@]}"
expect_has "relocated: npm cleared with its real folder" "$(calls)" "npm cache clean --force --cache $HOME/custom/npmc"
expect "...npx of the real folder to Trash" "$(calls | grep gio)" "gio trash -- $HOME/custom/npmc/_npx"
expect_lacks "...the default ~/.npm never touched" "$(calls)" "$HOME/.npm"
rm -f "$FX/npm-cache"
touch "$FX/query-fail"
expect "npm query fails: falls back to the default folders" "$(devp npm | rel)" ".npm/_cacache .npm/_npx "
mapfile -t P < <(devp npm); reset_calls; clean npm "${P[@]}"
expect_has "...still pinned to them" "$(calls)" "npm cache clean --force --cache $HOME/.npm"
rm -f "$FX/query-fail"

echo "-- outside home and symlinks are never touched"
printf '%s\n%s\n' "$tmp/outside/mod" "$HOME/.cache/go-build" > "$FX/go-env"
mk "$tmp/outside/mod/m"
st=$(B cleanup-status)
expect "go: a module cache outside home is skipped" "$(devp go | rel)|$(devskip go | sed "s#$tmp/##")" ".cache/go-build |outside/mod"
expect "...and not measured" "$(v dev-go)" "2"
mapfile -t P < <(devp go); reset_calls; clean go "${P[@]}"
expect_has "go: only the build cache is cleaned" "$(calls)" "go clean -cache"
expect_lacks "...never -modcache" "$(calls)" "go clean -modcache"
exists "outside module cache untouched" "$tmp/outside/mod/m"
reset_calls; clean go "$tmp/outside/mod"
expect "naming the outside folder is refused (rc 2)" "$rc:$(calls | grep -c -e 'go clean' -e gio || true)" "2:0"
rm -f "$FX/go-env"
mv "$HOME/.cache/chrome-devtools-mcp" "$tmp/mcp-real"; ln -s "$tmp/mcp-real" "$HOME/.cache/chrome-devtools-mcp"
st=$(B cleanup-status)
expect "symlinked cache: not measured, listed as skipped" "$(v dev-devtools-mcp):$(devp devtools-mcp):$(devskip devtools-mcp | rel)" "0::.cache/chrome-devtools-mcp "
reset_calls; clean devtools-mcp "$HOME/.cache/chrome-devtools-mcp"
expect "symlinked cache never trashed (rc 2)" "$rc:$(calls | grep -c gio || true)" "2:0"
rm "$HOME/.cache/chrome-devtools-mcp"; mv "$tmp/mcp-real" "$HOME/.cache/chrome-devtools-mcp"

echo "-- a failing tool is reported, not hidden"
touch "$FX/tool-fail"
mapfile -t P < <(devp npm); reset_calls; clean npm "${P[@]}"
expect "npm fails: rc 1" "$rc" "1"
expect_has "...exit code and its last line on stderr" "$err" "tidy: npm failed (exit 3): npm error EACCES: permission denied"
expect "...and nothing else is moved after it" "$(calls | grep -c gio || true)" "0"
expect "...no success message" "$out" ""
mapfile -t P < <(devp pip); clean pip "${P[@]}"
expect "pip fails: rc 1 and its message" "$rc:$err" "1:tidy: pip failed (exit 2): ERROR: pip cache disabled"
rm -f "$FX/tool-fail"
reset_calls; expect "unknown dev cache refused" "$(rc_of B cleanup-run dev-everything):$(calls)" "1:"
rm -f "$bin/npm" "$bin/pip" "$bin/go" "$bin/yarn" "$bin/pnpm" "$bin/bun" "$bin/dotnet" "$bin/cargo"
rm -rf "${tmp:?}/outside"

echo "== mise prunable"
stub mise 'case "$1" in
  ls) cat "$FX/mise-prunable" 2>/dev/null ;;
  where) echo "$HOME/.local/share/mise/installs/${2%@*}/${2#*@}" ;;
esac'
printf 'node  18.0.0\npython 3.10.2\n' > "$FX/mise-prunable"
mk "$HOME/.local/share/mise/installs/node/18.0.0/bin/node"
st=$(B cleanup-status)
expect "mise-prunable lists what prune would drop" "$(v mise-prunable)" "node@18.0.0 python@3.10.2"
expect "mise size counts those installs" "$(v mise)" "2"
rm -f "$FX/mise-prunable"
expect "nothing prunable" "$(B cleanup-status | awk -F'\t' '$1=="mise-prunable"{print $2}')" ""

echo "== leftovers"
lo=$TIDY_ROOT/var/lib/pacman/local
mkdir -p "$lo/foobar-1" "$TIDY_ROOT/usr/share/applications" "$TIDY_ROOT/var/lib/flatpak/app/org.installed.App" "$HOME/.local/bin"
printf '%%FILES%%\nusr/\nusr/share/foobar-app/\nusr/share/foobar-app/x\n' > "$lo/foobar-1/files"
printf '[Desktop Entry]\nName=Code\nExec=/usr/bin/code --unity\nStartupWMClass=Code\n' > "$TIDY_ROOT/usr/share/applications/code.desktop"
: > "$HOME/.local/bin/mytool"; chmod +x "$HOME/.local/bin/mytool"
for f in .config/Slack/a .config/Code/a .config/FooBar-App/a .config/discord/a .config/hypr/a .config/mytool/a \
  .config/oldthing/a .cache/mystery-tool/a .cache/yay/a .var/app/com.example.Gone/a .var/app/org.installed.App/a \
  .local/share/Trash/files/a "linkdir-real/a"; do
  mk "$HOME/$f"
done
mkdir -p "$HOME/.config/tiny"; : > "$HOME/.config/tiny/a"
ln -s "$HOME/linkdir-real" "$HOME/.config/linked"
old "$HOME/.config/Slack" "60 days ago"; old "$HOME/.config/oldthing" "200 days ago"
cp "$FX/explicit" "$FX/explicit.saved"; echo vesktop >> "$FX/explicit"
list=$(B leftovers-list 1)
names=$(awk -F'\t' '{ n = $5; sub(".*/", "", n); printf "%s=%s ", n, $3 }' <<<"$list" | tr ' ' '\n' | sort | tr '\n' ' ')
expect "leftovers: orphans only, with confidence" "$names" "Slack=high com.example.Gone=medium mystery-tool=low oldthing=medium "
expect "known app named" "$(awk -F'\t' '$5 ~ /Slack$/ { print $4 }' <<<"$list")" "Slack"
expect "unknown folder has no app" "$(awk -F'\t' '$5 ~ /mystery-tool$/ { print "[" $4 "]" }' <<<"$list")" "[]"
expect "size in bytes, mtime of the newest file" "$(awk -F'\t' '$5 ~ /Slack$/ { print ($1 >= 2000000), ($2 < systime() - 50 * 86400) }' <<<"$list")" "1 1"
reset_calls; out=$(B leftovers-trash "$HOME/.config/Slack")
expect "leftover to Trash" "$(calls | grep -v '^pacman')" "gio trash -- $HOME/.config/Slack"
expect "trash reports" "$out" "tidy: moved .config/Slack to Trash"
reset_calls; rc=0; err=$(B leftovers-trash "$HOME/.config/Code" 2>&1) || rc=$?
expect "installed app refused (rc 2, no gio)" "$rc:$(calls | grep -c gio || true)" "2:0"
expect_has "...and says why" "$err" "belongs to an installed app"
for bad in "$HOME/.config/hypr" "$HOME/.cache/yay" "$HOME/.config/linked" "$HOME/.config/Slack/a" "$HOME/.config" \
  "$tmp/calls.log" "$HOME/.config/../.config/Slack" "$HOME/nope" "$HOME/.config/discord" "relative/.config/Slack"; do
  reset_calls; expect "leftovers-trash refuses ${bad#"$tmp"/} (rc 2, no gio)" "$(rc_of B leftovers-trash "$bad"):$(calls | grep -c gio || true)" "2:0"
done
reset_calls; B leftovers-open "$HOME/.config/Slack"
expect "open: the folder itself" "$(calls | grep ^setsid)" "setsid -f xdg-open $HOME/.config/Slack"
reset_calls; expect "open refuses a symlink" "$(rc_of B leftovers-open "$HOME/.config/linked"):$(calls)" "2:"
cp "$FX/explicit.saved" "$FX/explicit"

echo "== build dirs"
for f in Work/oldproj/target/debug/big Work/fresh/target/debug/big Work/notrust/target/big Other/proj/target/debug/big; do mk "$HOME/$f"; done
for p in Work/oldproj Work/fresh Other/proj; do : > "$HOME/$p/Cargo.toml"; done
old "$HOME/Work/oldproj/target" "30 days ago"; old "$HOME/Work/notrust/target" "30 days ago"; old "$HOME/Other/proj/target" "30 days ago"
list=$(B builddirs-list 1)
expect "build: old target next to Cargo.toml, default roots only" "$(cut -f3 <<<"$list" | sed "s#$HOME/##")" "Work/oldproj/target"
expect "size threshold" "$(B builddirs-list 50)" ""
mkdir -p "$HOME/.config/yoyo.system-tidy"; printf '# my roots\n~/Other/\n%s/Games\n' "$tmp" > "$HOME/.config/yoyo.system-tidy/roots"
expect "roots file replaces the defaults, outside-home roots ignored" "$(B builddirs-list 1 | cut -f3 | sed "s#$HOME/##")" "Other/proj/target"
rm "$HOME/.config/yoyo.system-tidy/roots"
# As cargo clean really behaves with build.build-dir set: it clears the
# target dir and the separate build dir, wherever that is.
stub cargo 'printf "cargo-env %s\n" "$CARGO_TARGET_DIR" >> "$CALLS"; rm -r -- "$CARGO_TARGET_DIR"; [ -n "${CARGO_BUILD_BUILD_DIR:-}" ] && rm -rf -- "$CARGO_BUILD_BUILD_DIR"; exit 0'
mkdir -p "$HOME/scratch/build-oldproj/debug"; printf 'x' > "$HOME/scratch/build-oldproj/debug/kept"
mkdir -p "$HOME/Work/oldproj/.cargo"; printf '[build]\nbuild-dir = "%s/scratch/build-oldproj"\n' "$HOME" > "$HOME/Work/oldproj/.cargo/config.toml"
reset_calls; out=$(CARGO_BUILD_BUILD_DIR="$HOME/scratch/build-oldproj" B builddirs-clean "$HOME/Work/oldproj/target")
expect "only the selected folder goes to Trash" "$(calls | grep ^gio)" "gio trash -- $HOME/Work/oldproj/target"
expect "...and the move is reported" "$out" "tidy: moved oldproj/target to Trash"
expect_lacks "...cargo is never run (it would also clear its build dir)" "$(calls)" "cargo"
exists "...a separately configured build dir stays" "$HOME/scratch/build-oldproj/debug/kept"
exists "...project files stay" "$HOME/Work/oldproj/.cargo/config.toml"
rm -rf "$HOME/Work/oldproj/.cargo" "$HOME/scratch"

echo "-- the stale check is made again right before cleaning"
fresh_target() { mk "$HOME/Work/oldproj/target/debug/big"; old "$HOME/Work/oldproj/target" "30 days ago"; }
fresh_target; expect "listed" "$(B builddirs-list 1 | cut -f3 | sed "s#$HOME/##")" "Work/oldproj/target"
mk "$HOME/Work/oldproj/target/debug/new-build-output"
expect "a build wrote into it after the list: gone from the list" "$(B builddirs-list 1)" ""
reset_calls; rc=0; err=$(B builddirs-clean "$HOME/Work/oldproj/target" 2>&1) || rc=$?
expect "...and refused when cleaned (rc 2, no cargo, no gio)" "$rc:$(calls)" "2:"
expect_has "...says it is no longer stale" "$err" "no longer a stale build"
exists "...nothing deleted" "$HOME/Work/oldproj/target/debug/big"
fresh_target
truncate -s 1K "$HOME/Work/oldproj/target/debug/big"; old "$HOME/Work/oldproj/target" "30 days ago"
expect "a folder that shrank is still stale: still cleaned, the size floor is only the list's" "$(B builddirs-clean "$HOME/Work/oldproj/target" | tail -1)" "tidy: moved oldproj/target to Trash"
fresh_target
rm "$HOME/Work/oldproj/Cargo.toml"
reset_calls; expect "Cargo.toml gone since: refused (rc 2)" "$(rc_of B builddirs-clean "$HOME/Work/oldproj/target"):$(calls)" "2:"
: > "$HOME/Work/oldproj/Cargo.toml"
fresh_target
touch "$HOME/Work/oldproj/target/debug"
reset_calls; expect "only the folder itself touched lately: refused too (rc 2)" "$(rc_of B builddirs-clean "$HOME/Work/oldproj/target"):$(calls)" "2:"
fresh_target
stub gio 'exit 1'
reset_calls; expect "gio fails: reported, non-zero exit" "$(rc_of B builddirs-clean "$HOME/Work/oldproj/target")" "1"
stub gio
fresh_target
reset_calls; out=$(B builddirs-clean "$HOME/Work/oldproj/target")
expect "still stale: only that folder to Trash" "$(calls | grep -E '^(gio|cargo)')" "gio trash -- $HOME/Work/oldproj/target"
ln -s "$HOME/Work/oldproj/target" "$HOME/Work/linked-target"
mkdir -p "$HOME/Work/linkproj"; : > "$HOME/Work/linkproj/Cargo.toml"; ln -s "$HOME/Work/oldproj/target" "$HOME/Work/linkproj/target"
for bad in "$HOME/Other/proj/target" "$HOME/Work/notrust/target" "$HOME/Work/oldproj" "$HOME/Work/linkproj/target" \
  "$HOME/Work/oldproj/target/debug" "$tmp/target" "$HOME/Work/../Work/oldproj/target"; do
  reset_calls; expect "builddirs-clean refuses ${bad#"$tmp"/} (rc 2, no cargo, no gio)" "$(rc_of B builddirs-clean "$bad"):$(calls)" "2:"
done
fresh_target
reset_calls; B builddirs-open "$HOME/Work/oldproj/target"
expect "open: the project folder" "$(calls | grep ^setsid)" "setsid -f xdg-open $HOME/Work/oldproj"

echo "== backups"
c=$HOME/.config
mkdir -p "$c/omarchy/plugins/.yoyo.gone.bak.20261101120000" "$c/omarchy/plugins/yoyo.system-tidy" "$c/app"
for f in hypr/hyprland.lua.bak.1753814289 hypr/hyprland.lua omarchy/shell.json.bak.1764000000 app/old.bak \
  omarchy/plugins/yoyo.system-tidy/x.bak.1753814289 omarchy/plugins/.yoyo.gone.bak.20261101120000/manifest.json; do
  printf 'x' > "$c/$f"
done
ln -s "$c/hypr/hyprland.lua" "$c/link.bak.1753814289"
touch -d "2026-10-01 12:00:00" "$c/app/old.bak"
list=$(B backups-list)
expect "backups: newest first, kinds" "$(awk -F'\t' '{ p = $4; sub("^.*/\\.config/", "", p); printf "%s=%s ", p, $3 }' <<<"$list")" \
  "omarchy/plugins/.yoyo.gone.bak.20261101120000=plugin app/old.bak=bak omarchy/shell.json.bak.1764000000=omarchy hypr/hyprland.lua.bak.1753814289=omarchy "
expect "time from the stamp" "$(awk -F'\t' '$4 ~ /hyprland.lua.bak/ { print $2 }' <<<"$list")" "1753814289"
expect "plugin time from its UTC stamp" "$(awk -F'\t' '$3 == "plugin" { print $2 }' <<<"$list")" "$(date -u -d '2026-11-01 12:00:00' +%s)"
reset_calls; out=$(B backups-trash "$c/hypr/hyprland.lua.bak.1753814289")
expect "backup to Trash" "$(calls)" "gio trash -- $c/hypr/hyprland.lua.bak.1753814289"
expect "trash reports" "$out" "tidy: moved hyprland.lua.bak.1753814289 to Trash"
reset_calls; B backups-trash "$c/omarchy/plugins/.yoyo.gone.bak.20261101120000" >/dev/null
expect "plugin backup folder to Trash" "$(calls)" "gio trash -- $c/omarchy/plugins/.yoyo.gone.bak.20261101120000"
for bad in "$c/hypr/hyprland.lua" "$c/omarchy/plugins/yoyo.system-tidy/x.bak.1753814289" "$c/link.bak.1753814289" \
  "$c/omarchy/plugins/yoyo.system-tidy" "$HOME/x.bak.1753814289" "$tmp/y.bak.1753814289" "$c/hypr/../hypr/hyprland.lua.bak.1753814289"; do
  : > "$HOME/x.bak.1753814289"; : > "$tmp/y.bak.1753814289"
  reset_calls; expect "backups-trash refuses ${bad#"$tmp"/} (rc 2, no gio)" "$(rc_of B backups-trash "$bad"):$(calls)" "2:"
done
reset_calls; B backups-open "$c/omarchy/shell.json.bak.1764000000"
expect "open: the containing folder" "$(calls | grep ^setsid)" "setsid -f xdg-open $c/omarchy"

reset_calls
for verb in leftovers-list builddirs-list backups-list; do B "$verb" 1 >/dev/null 2>&1 || true; done
expect "new lists never ask for a password" "$(calls | grep -c -e pkexec -e '^sudo' || true)" "0"
reset_calls; expect "bad size refused" "$(rc_of B leftovers-list 0)$(rc_of B leftovers-list x)$(rc_of B builddirs-list 0)" "222"

# ---------------------------------------------------------------- error paths
echo "== error paths"
reset_calls; rc=0; err=$(B bogus-command 2>&1) || rc=$?
expect "unknown command: rc 1, nothing run" "$rc:$(calls)" "1:"
expect "unknown command named" "$err" "unknown command: bogus-command"
reset_calls; expect "no command: rc 1" "$(rc_of B):$(calls)" "1:"
for verb in packages-remove packages-pacnew-remove agents-remove webapps-remove tui-remove \
  autostart-disable autostart-enable systemd-disable systemd-enable snapshots-remove bigfiles-trash bigfiles-open \
  leftovers-trash leftovers-open builddirs-clean builddirs-open backups-trash backups-open; do
  reset_calls; expect "$verb without a target is a no-op" "$(rc_of B "$verb"):$(calls)" "0:"
done
reset_calls; expect "cleanup-run without a target fails, nothing run" "$(rc_of B cleanup-run | sed 's/[1-9][0-9]*/fail/'):$(calls)" "fail:"
reset_calls; expect "unknown cleanup target refused" "$(rc_of B cleanup-run everything):$(calls)" "1:"
reset_calls; expect "invalid package name refused" "$(rc_of B packages-remove 'a b'):$(calls)" "2:"
reset_calls; expect "unknown agent id refused, mise untouched" "$(rc_of B agents-remove no-such-agent):$(calls)" "1:"

mkdir -p "$TIDY_ROOT/etc/pacman.d" "$TIDY_ROOT/srv"
: > "$TIDY_ROOT/etc/pacman.d/mirrorlist.pacnew"; : > "$TIDY_ROOT/etc/pacman.conf"; : > "$TIDY_ROOT/srv/x.pacnew"
ln -s "$TIDY_ROOT/srv/x.pacnew" "$TIDY_ROOT/etc/link.pacnew"
reset_calls; expect "pacnew outside /etc refused" "$(rc_of B packages-pacnew-remove "$TIDY_ROOT/srv/x.pacnew"):$(calls)" "1:"
reset_calls; expect "pacnew symlink out of /etc refused" "$(rc_of B packages-pacnew-remove "$TIDY_ROOT/etc/link.pacnew"):$(calls)" "1:"
reset_calls; expect "non-.pacnew file in /etc refused" "$(rc_of B packages-pacnew-remove "$TIDY_ROOT/etc/pacman.conf"):$(calls)" "1:"
reset_calls; expect "missing pacnew refused" "$(rc_of B packages-pacnew-remove "$TIDY_ROOT/etc/nope.pacnew"):$(calls)" "1:"
reset_calls; expect "dot-dot escape refused" "$(rc_of B packages-pacnew-remove "$TIDY_ROOT/etc/../srv/x.pacnew"):$(calls)" "1:"
reset_calls; B packages-pacnew-remove "$TIDY_ROOT/etc/pacman.d/mirrorlist.pacnew"
expect "nested /etc pacnew removed via pkexec rm" "$(calls)" "pkexec rm -f -- $TIDY_ROOT/etc/pacman.d/mirrorlist.pacnew"

printf '\nRESULT  %d passed, %d failed\n' "$pass" "$fail"
[[ "$fail" -eq 0 ]]
