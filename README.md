# System Tidy — cleanup for Omarchy

Bar widget that audits clutter and cleans it from one panel.

![Cleanup tab](preview.png)

## Tabs

- **Packages**
  - **Extra** — packages beyond the Omarchy defaults, largest first, with
    install date and last use. Remove runs `pacman -Rns` after an
    `omarchy-snapshot create` (snapper fallback).
  - **Orphans** — dependencies nothing needs any more (`pacman -Qdtq`).
  - **Pacnew** — `.pacnew`/`.pacsave`/`.pacorig` files under `/etc`. Merge
    them with `pacdiff` first; Remove only deletes the leftover file.
  - **Agent CLIs** — coding agents Omarchy installs (Pi, Claude Code, Codex,
    Grok, …): packages on Omarchy 4.6 (`claude-code`, `openai-codex`, …,
    removed with `pacman -Rns` after a snapshot), mise tools on 4.5 and
    older. Remove drops the tool and its launcher; sign-ins and history stay.
- **Cleanup** — see the table below. Sizes are what Clean would actually
  free; the footer shows the total.
- **Startup** — **Autostart** `.desktop` entries (user and system) and user
  **Services** (`~/.config/systemd/user/` only). Disable and Enable both work;
  systemd changes apply right away (`--now`).
- **Launchers** — Web Apps and TUIs added with `omarchy webapp|tui install`.
- **Disk**
  - **Snapshots** — snapper snapshots of every config, newest first, with
    date, size (when btrfs quotas are on) and description. Snapper keeps
    them root-only, so the list stays closed until you pick **Read
    snapshots** (one password prompt, read-only). Delete runs
    `snapper delete` through pkexec after the usual two-step confirm.
  - **Over 100 MiB** / **Over 1 GiB** — the largest files in your home
    folder (200 at most). Trash moves one to the Trash with `gio trash`, so
    it can be restored; nothing is deleted. A click on the row or **o**
    opens its folder.
  - **Leftovers**: folders in `~/.config`, `~/.cache`, `~/.local/share`
    and `~/.var/app` whose app is gone, with size, last change and how sure
    the guess is (see below). Trash moves one folder to the Trash; there is
    no "clean all". **o** opens the folder.
  - **Build dirs**: Rust `target/` folders next to a `Cargo.toml`, untouched
    for 14 days and over 50 MiB (the age is checked again right before the
    clean, a build that started since is refused), in `~/Work`, `~/work`, `~/projects`,
    `~/Projects`, `~/code`, `~/src`, `~/dev` and `~/repos`. List your own
    folders in `~/.config/yoyo.system-tidy/roots` (one per line, `~` works,
    `#` comments; it replaces the defaults). Clean moves
    exactly that `target/` folder to the Trash with `gio trash`, so it can
    be restored; `cargo` is never run, as `cargo clean` also clears a
    separately configured build directory, which can be outside the folder
    you confirmed. **o** opens the project.
  - **Backups**: what Omarchy leaves when it resets a config,
    `FILE.bak.<unix time>` next to it (`omarchy refresh …`, the dock reset,
    the `monitors.lua` upgrade), and `plugins/.<id>.bak.<UTC time>` from
    `omarchy plugin remove`; plain `*.bak` files in `~/.config` are listed
    too, marked as maybe not Omarchy's. Trash moves one to the Trash.

### How Leftovers decides

A folder is skipped when anything installed owns it: a package name, a
path a package ships (`usr/share/NAME`, `opt/NAME`, `usr/bin/NAME`, …,
read from the pacman database), a `.desktop` file (its name,
`StartupWMClass` or `Exec`), an installed Flatpak, a command on `PATH` or in
`~/.local/bin`, `~/.cargo/bin`, `~/.bun/bin`, `~/go/bin` or mise, or a known
alias (Slack is `slack-desktop`, Code is `visual-studio-code-bin`, `code`,
`vscodium`, …). Folders of the desktop, Omarchy and the shell (hypr, uwsm,
quickshell, walker, gtk, fontconfig, pipewire, keyrings, …) and the ones a
Cleanup row handles are never listed.

| Confidence | When | Shown as |
|---|---|---|
| high | a known app that is not installed, untouched for 30 days | no badge |
| medium | the same but touched lately, or an unknown folder untouched for 180 days | **check** badge |
| low | an unknown folder touched lately | **unsure** badge and a stronger warning, left out of the total |

Trash re-checks the owner first and refuses if the app is installed by now.

![Disk › Snapshots](docs/snapshots.png)

![Disk › Large files](docs/large-files.png)

## What each cleanup removes

| Row | Removes | Keeps |
|---|---|---|
| Pacman cache | Cached packages that are no longer installed (`paccache -r -u -k0`) | Cache of every installed package, so downgrades still work |
| AUR build cache | `~/.cache/yay`, `~/.cache/paru` | — |
| pip / npm / Cargo / Go / Bun / Yarn / pnpm / NuGet / Chrome DevTools MCP | One row per tool, shown when it has something. With the tool installed its own command: `pip cache purge`, `npm cache clean --force` (+ `~/.npm/_npx` to Trash), `go clean -cache -modcache`, `bun pm cache rm`, `yarn cache clean` (+ the Berry cache to Trash), `pnpm store prune`, `dotnet nuget locals all --clear`. Cargo's registry and the DevTools MCP cache go to the Trash. With the tool gone (NuGet: dotnet without an SDK) the row says so and its folders go to the Trash | Installed tools, project files, `~/.npm/_logs`, `~/.nuget/NuGet/NuGet.Config` |
| Agent caches | Temp, log and cache dirs only: Claude `cache`, `paste-cache`, `shell-snapshots`, `session-env`, `telemetry`, `statsig`, `debug`, `plugins/cache`; Codex `.tmp`, `tmp`, `log`; omp/Copilot `logs`; opencode cache and log | Memories, goals, `projects/*/memory`, sessions, history, auth, config, settings, any `*.sqlite`. An agent that is running is skipped |
| Mise unused | `mise prune` (versions no config uses, named in the row) + `mise cache clear` | Versions any config still uses |
| Docker | `docker system prune -f`: stopped containers, dangling images, unused networks, build cache | Tagged images, volumes (no `-a`, no `--volumes`) |
| Browser cache | Page caches of Chrome, Chromium, Brave, Vivaldi and Firefox (`cache2`). A running browser is skipped | Profiles, cookies, logins, history |
| Coredumps | `/var/lib/systemd/coredump/*` | — |
| Journal logs | Vacuums the journal down to 100 MiB (row shows only the part above that) | The newest 100 MiB of logs |
| Trash | `~/.local/share/Trash` | — |

## Safety

- Every destructive action asks twice: the first **Enter** (or click) arms
  the row and says what will happen, the second confirms. **Esc**, moving
  away, or 4 seconds of nothing cancels. Re-enabling a startup item runs
  straight away.
- Cleanup rows that cannot be undone (agent caches, trash) carry an
  **irreversible** badge. Package removal takes a snapshot first.
- Core system packages are marked **protected** and have no Remove button;
  `backend.sh packages-remove` refuses them too. The list covers Omarchy
  itself, base/glibc/bash/coreutils, systemd, dbus, pacman/expac, sudo/polkit,
  kernels, headers, firmware, microcode, DKMS modules, mkinitcpio/dracut,
  boot loaders, snapper/btrfs, cryptsetup/lvm2, GPU drivers (nvidia, mesa,
  vulkan), Hyprland/uwsm/Quickshell, networking, display managers and
  PipeWire. It lives in `PROTECTED_RE` in `scripts/backend.sh` (mirrored in
  `Model.js`; a test keeps them identical).
- Snapshots that are always kept, with a badge and no Delete button: the
  newest one of each config, the active (mounted) and default ones, the one
  the system booted from (`rootflags=subvol=…/.snapshots/N/snapshot`) and
  snapshot 0, the running system. `backend.sh snapshots-remove` reads the
  list again as root and refuses them too.
- The large-file finder skips every hidden folder and file right in your
  home folder (caches, Trash, app config and state, agent sessions and
  logins, package and tool stores), game installs (`~/Games`, Steam
  `steamapps`), `.git` and `node_modules` anywhere, and other filesystems; it never follows symlinks. `bigfiles-trash` only takes
  a regular file inside that set and only calls `gio trash`.
- Dev caches, Leftovers, Build dirs and Backups stay in your home folder:
  no pkexec, no sudo, no symlinks followed (a symlinked folder, file or
  parent is refused), and nothing is removed with `rm`: the owning tool
  clears its own cache, everything else goes to the Trash (`gio trash`).
  Each backend verb checks the path again (right root, right name, still
  orphaned) before it acts.
- Dev caches are measured where the tool really keeps them: the backend asks
  the tool (`npm config get cache`, `go env GOMODCACHE GOCACHE`, `pip cache
  dir`, `yarn cache dir`, `pnpm store path`, `dotnet nuget locals all
  --list`, `CARGO_HOME`, `BUN_INSTALL_CACHE_DIR`) with a timeout, and falls
  back to the default folder when it cannot answer. The row shows those
  folders and the confirm text names them. The clean is bound to them: it
  takes the confirmed folders, resolves again and refuses if they differ,
  then runs the tool's command pinned to that folder (a flag or an
  environment variable). A folder outside your home or behind a symlink is
  shown as skipped and never touched. A tool that fails is reported with its
  exit code and last line, not hidden.
- Startup refuses to edit symlinked entries and never deletes vendor
  `.desktop` files — it writes a `Hidden=true` override in
  `~/.config/autostart` instead.

## Keys

**Tab** tabs · **h/l** filters · **j/k** rows · **Enter** act / confirm ·
**o** open the folder (large files) · **Esc** cancel / close. The footer always shows the keys that apply now.

## Requirements

- Omarchy (Quickshell bar)
- `pacman-contrib` (paccache, pacdiff) and `expac` (package sizes)
- Optional: `docker`, `mise`; `snapper` and `jq` for Disk › Snapshots,
  `gio` (glib2) and `xdg-open` for large files, leftovers, build folders,
  backups and build folders
- Package and pacnew removal, pacman cache, coredumps, journal and
  snapshots (reading and deleting) go through `pkexec`.

## Open from a keybinding

```bash
omarchy shell shell toggle yoyo.system-tidy
```

On several monitors this opens the panel on the focused one. The legacy
`qs ipc call yoyo.system-tidy toggle` target (also `open` / `close`) still
works and does the same; it is registered once by the plugin's headless
service, not by each monitor's bar.

## Tests

```bash
tests/run.sh
```

It runs, in order: `tools/sync-ui.sh --check` (vendored UI untouched),
`tools/lint.sh` (ShellCheck with `.shellcheckrc` and `qmllint`; each is
skipped with a note if not installed), the pure-JS tests for `Model.js`,
`Nav.js` and `Rows.js` (`node tests/*.test.js`) and the backend tests.

The backend tests run against stubbed `pacman`, `expac`, `pkexec`,
`paccache`, `systemctl`, `docker`, `mise`, `journalctl`, `gio`, `npm`, `go`,
`cargo` and `dotnet` in a temporary `HOME` (a `sudo` stub fails the run if
anything calls it); they never touch the real system. CI (`.github/workflows/ci.yml`)
runs the same `tests/run.sh` on Ubuntu for every push and pull request.

Previews (`preview.png`) are rendered offscreen, never from a real session:

```bash
tools/render-previews.sh          # needs qs and the Omarchy shell
```

It runs the real panel in Quickshell (`QT_QPA_PLATFORM=offscreen`) against
`tests/preview/backend.sh`, a read-only fake backend with made-up packages and
sizes, so no data from your machine ends up in the image. The offscreen
`KeyboardPanel` stand-in and the render plumbing come from the vendored
yoyo-ui kit (`vendor/yoyo-ui/preview/`).

## Shared UI

Theme, chips, empty states and the footer come from
[omarchy-yoyo-ui](https://github.com/Loafer19/omarchy-yoyo-ui), vendored in
`vendor/yoyo-ui/` (pinned commit in `vendor/yoyo-ui/VERSION`). Don't edit it
by hand (`tools/sync-ui.sh --check` fails); update with
`tools/sync-ui.sh <tag>`.

## Install

```bash
omarchy plugin add https://github.com/Loafer19/omarchy-system-tidy --enable
```

## Uninstall

```bash
omarchy plugin remove yoyo.system-tidy
```

## Releasing

Releases are automatic. To ship a change: bump `version` in `manifest.json`,
add a `## vX.Y.Z` section on top of [CHANGELOG.md](CHANGELOG.md) (move the
`## Unreleased` entries into it) and merge to `master`.
[`release.yml`](.github/workflows/release.yml) then tags that commit `vX.Y.Z`
and publishes a GitHub release with the section as its notes. A push whose
version is already tagged releases nothing, and nothing is tagged by hand.

## Changelog

See [CHANGELOG.md](CHANGELOG.md) and the
[Releases](https://github.com/Loafer19/omarchy-system-tidy/releases) page.

## License

MIT — see [LICENSE](LICENSE).
