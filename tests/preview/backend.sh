#!/usr/bin/env bash
# Fake backend for tools/render-previews.sh: fixed, made-up lists so the
# preview shows no real package names, paths or sizes. Read-only: every
# action verb is refused.
case "${1:-}" in
  packages-list) printf '%s\n' \
    'blender	412.6	2026-09-12		' 'libreoffice-fresh	388.1	2026-08-30		' \
    'obs-studio	96.4	2026-10-02		' 'inkscape	88.9	2026-09-18		' \
    'gimp	71.2	2026-09-18		' 'kdenlive	54.0	2026-10-05		' \
    'vlc	12.7	2026-07-21		' 'htop	0.4	2026-06-03		' ;;
  packages-orphans) printf 'python-example\t3.10\t2026-10-02\t\t\n' ;;
  packages-last-used) shift; for p in "$@"; do printf '%s\t%s\n' "$p" "3d ago"; done ;;
  packages-pacnew) printf 'mirrorlist.pacnew\t5203\t/etc/pacman.d/mirrorlist.pacnew\n' ;;
  agents-list) printf 'example\tExample CLI\t120\tnpm\n' ;;
  webapps-list|tui-list) ;;
  autostart-list) printf 'example-applet\tenabled\t/etc/xdg/autostart\tsystem\n' ;;
  systemd-list) printf 'example.service\tenabled\tservice\n' ;;
  cleanup-status) printf '%s\n' 'pacman	312' 'pacman-total	4210' 'coredump	1480' 'trash	240' \
    'docker	0' 'browser	1630' 'aur	520' 'dev-pip	0' 'dev-npm	412' 'dev-cargo	348' 'dev-go	0' \
    'dev-bun	1290' 'dev-yarn	0' 'dev-pnpm	0' 'dev-nuget	2870' 'dev-devtools-mcp	0' 'dev-orphans	nuget' \
    'dev-path-npm	/home/you/.npm/_cacache' 'dev-path-cargo	/home/you/.cargo/registry' 'dev-path-bun	/home/you/.bun/install/cache' 'dev-path-nuget	/home/you/.nuget/packages' \
    'agents	14' 'agents-running	' 'mise	410' 'mise-prunable	node@20.11.0 python@3.11.7' \
    'journal	64.0' 'journal-total	164.0' ;;
  snapshots-configs) echo root ;;
  snapshots-list) printf '%s\n' \
    'root	41	2026-11-30 09:12:44	1932735283	newest	4.6.0' \
    'root	40	2026-11-24 18:03:10	612368384		4.5.2' \
    'root	39	2026-11-12 08:40:51	288358400		4.5.1' \
    'root	38	2026-10-28 21:15:02	-1		before removing example-app' ;;
  bigfiles-list) printf '%s\n' \
    '6012954214	1764000000	/home/you/VMs/example.qcow2' \
    '2254857830	1763000000	/home/you/Downloads/example-linux.iso' \
    '1288490188	1761000000	/home/you/Videos/recording.mkv' \
    '524288000	1759000000	/home/you/Downloads/dataset.tar.zst' \
    '157286400	1757000000	/home/you/Music/live-set.flac' ;;
  leftovers-list) printf '%s\n' \
    '1181116006	1758000000	high	Example Chat	/home/you/.config/ExampleChat' \
    '734003200	1759000000	high	Example IDE	/home/you/.config/ExampleIDE' \
    '96468992	1762000000	medium		/home/you/.local/share/old-tool' \
    '12582912	1764500000	low		/home/you/.cache/something' ;;
  builddirs-list) printf '%s\n' \
    '9663676416	1761000000	/home/you/Work/example-player/target' \
    '3221225472	1760000000	/home/you/Work/demo-cli/target' ;;
  backups-list) printf '%s\n' \
    '4096	1764000000	omarchy	/home/you/.config/hypr/hyprland.lua.bak.1764000000' \
    '1843	1763000000	omarchy	/home/you/.config/omarchy/shell.json.bak.1763000000' \
    '286720	1762000000	plugin	/home/you/.config/omarchy/plugins/.example.plugin.bak.20261101120000' ;;
  *) echo "preview backend: refused ${1:-}" >&2; exit 1 ;;
esac
