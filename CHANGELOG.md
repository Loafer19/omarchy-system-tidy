# Changelog

## v1.7.2

The finding of the 1.7.1 review:

- **Build dirs move only the confirmed folder to the Trash.** `builddirs-clean` no longer runs `cargo clean`: that command also clears the separately configured build directory (`build.build-dir`, `CARGO_BUILD_BUILD_DIR`), which can point somewhere other than the `target/` folder you confirmed. Now only the selected, re-validated `target/` folder goes to the Trash with `gio trash`, so it can be restored. The checks right before the move are the same as in 1.7.1: the folder is in the build roots, a real folder named `target` with a real `Cargo.toml` beside it, no symlink, and nothing in it changed for 14 days, else exit 2 and "refresh the list". A failing `gio` is reported and exits non-zero. The confirm text says "Moves PROJECT/target to Trash". `cargo` is no longer needed for Build dirs.
- Tests: the cargo stub now behaves like cargo with `build-dir` set (it clears the target dir and the separate build dir), and the tests check that cargo is never run and the build dir stays; a failing `gio` is reported; the confirm text is checked.
## v1.7.1

Both findings of the 1.7.0 review, `scripts/backend.sh` only plus the row texts:

- **Dev caches follow the tool's real folder.** `dev_resolve` asks the tool where its cache is (`npm config get cache`, `go env GOMODCACHE GOCACHE`, `pip cache dir`, `yarn cache dir`, `pnpm store path`, `dotnet nuget locals all --list`, `CARGO_HOME`, `BUN_INSTALL_CACHE_DIR`) from `$HOME` with a timeout, and falls back to the default folder when the tool is missing or does not answer. `cleanup-status` prints the resolved folders (`dev-path-KEY`, `dev-skipped-KEY`) and the row shows them, so the size and the confirm text name the folders that will be cleaned.
- **The clean is bound to what was confirmed.** `cleanup-run dev-KEY PATH...` takes the confirmed folders, resolves again and refuses (exit 2) if they differ. The tool's command is pinned to its folder (`--cache-dir`, `GOMODCACHE`/`GOCACHE`, `CARGO_HOME`, `npm_config_cache`, …) and the folder checked once more (inside `$HOME`, no symlink, in the same role). A folder outside `$HOME` or behind a symlink is shown as skipped and never touched. With the tool gone, only the confirmed folders go to the Trash.
- **Tool failures are shown.** The tool's output and exit code are no longer sent to `/dev/null`: a failing command is reported with its exit code and last line, and the clean exits non-zero.
- **Build dirs are checked again before cleaning.** `build_stale` is the one test used by `builddirs-list` and by `builddirs-clean`: a real `target` folder in the build roots, a real `Cargo.toml` beside it, nothing in it changed for 14 days. A build that started after the list was made is refused (exit 2) with "refresh the list". The 50 MiB floor stays a filter of the list, a folder that shrank is as stale as before. A failing `cargo clean` is named in the result before what is left goes to the Trash (the age is not asked again then, as cargo's own deletions touch the folder).
- Tests: backend fixtures with stubs for every tool (custom paths, outside `$HOME`, symlinks, mismatch refusal, failing tools, the pinned command per tool) and for the build recheck (a fresh file, a touched folder, a removed `Cargo.toml`, a shrunk folder); parsers, rows and texts in the JS suites; the preview backend lists made-up resolved folders.

## v1.7.0

Leftovers of removed apps and stale dev caches, all inside `$HOME`, with no new password prompts:

- **Disk › Leftovers**: folders in `~/.config`, `~/.cache`, `~/.local/share` and `~/.var/app` whose app is gone (`leftovers-list`), with size, last change and a confidence: high (a known app, not installed, untouched for 30 days), medium (touched lately, or an unknown folder untouched for 180 days, **check** badge), low (unknown and touched lately, **unsure** badge, not in the total). Owners come from pacman (package names and the paths packages ship), `.desktop` files, Flatpaks, commands on `PATH` and in the per-user tool folders, and an alias table (Slack, VS Code, Discord, Chrome, Spotify, …). Desktop, Omarchy and shell folders are never listed. Trash is one folder at a time, after the usual two-step confirm (`leftovers-trash` checks the owner again); **o** opens the folder.
- **Disk › Build dirs**: Rust `target/` next to a `Cargo.toml`, untouched for 14 days, over 50 MiB, in `~/Work`, `~/projects`, `~/code` and the like, or the folders in `~/.config/yoyo.system-tidy/roots` (`builddirs-list`). Clean runs `cargo clean --offline` with `CARGO_TARGET_DIR` pinned to that folder; without cargo, or if it fails, the folder goes to the Trash.
- **Disk › Backups**: Omarchy's `FILE.bak.<unix time>` (config resets, the dock reset, the `monitors.lua` upgrade) and `plugins/.<id>.bak.<UTC time>` (plugin removal), plus plain `*.bak` in `~/.config` marked as maybe not Omarchy's (`backups-list`). Trash moves one to the Trash.
- **Cleanup**: the single "Dev tool caches" row is now one row per tool (pip, npm, Cargo, Go, Bun, Yarn, pnpm, NuGet, Chrome DevTools MCP), shown only when it has something. With the tool installed its own command clears the cache (`npm cache clean`, `bun pm cache rm`, `yarn cache clean`, `go clean -modcache`, `pnpm store prune`, `dotnet nuget locals all --clear`, `pip cache purge`); with the tool gone (NuGet: dotnet without an SDK) the row says so and the folders go to the Trash. Nothing in these rows is removed with `rm` any more.
- **Mise unused** names the versions `mise prune` would drop.
- The footer totals what Leftovers (high and medium), Build dirs and Backups would free.
- Tests: backend fixtures for every new verb (lists, refusals of symlinks, paths outside `$HOME` or the roots, installed apps, never pkexec or sudo), parsers, rows, texts and keys; the preview backend has made-up data for the new lists.

## v1.6.0

New **Disk** tab:

- **Snapshots**: snapper snapshots of every config, newest first, with date, size (btrfs quotas) and description. Snapper is detected without root (`snapshots-configs`); the list itself needs root, so it is read only when you pick **Read snapshots** (one pkexec prompt, `snapper --jsonout list -a`; a cancelled prompt keeps the row). Delete is the usual two-step confirm, then `snapshots-remove CONFIG N`: the number is checked, the list is read again as root and the delete refused for kept snapshots, then `snapper delete`. Kept, with a badge and no button: the newest of each config, the active and default ones, the one booted from (`rootflags=subvol=…/.snapshots/N/snapshot`) and snapshot 0. After a delete the row goes without asking for the password again.
- **Over 100 MiB** / **Over 1 GiB**: the largest files in `$HOME` (`bigfiles-list MIN_MIB`, 200 at most, one filesystem), skipping hidden folders and files right in `$HOME`, game installs (`~/Games`, `steamapps`), `.git` and `node_modules`. Trash moves the file with `gio trash` (restore it from the Trash); there is no hard delete. A click on the row or **o** opens its folder (`bigfiles-open`, `xdg-open`). Both refuse symlinks, anything outside `$HOME` and the skipped places.
- Footer shows **o** folder on file lists.
- Previews: `docs/snapshots.png` and `docs/large-files.png` (made-up data from `tests/preview/backend.sh`; `PREVIEW_FILTER` picks the chip).
- Tests: backend fixtures with stubbed `snapper`, `pkexec` (running the root script against the stubs), `gio`, `xdg-open`; parsers, rows, keys and texts in `tests/model.test.js` and `tests/ui.test.js`.

## v1.5.0

Omarchy 4.6:

- Agent CLIs: Omarchy 4.6 installs coding agents as packages (`claude-code`, `openai-codex`, `pi-coding-agent`, …). They are listed with their installed size and removed with `pacman -Rns` through pkexec after a snapshot, like any package, then their launcher goes and Omarchy's account dispatcher is refreshed. The package name comes from `omarchy-install-ai-cli --package` when it is there, else from the plugin's table. mise installs (4.5 and older) work as before. New in the list: Cursor CLI, Muse Code, Kimi, Qwen Code, DeepSeek Harness, MiniMax Code, Freebuff, Kilo, Devin CLI and Amp.
- Protected packages: `owe` (4.6 draws the desktop background and the lock screen's frames with it). Omarchy's own apps (`folio`, `omaview`, `plain`, `omawrite`, `signed`, `hype`, …) come with Omarchy, so the package list already leaves them out; removing one leaves a working system, so they are not protected.
- Vertical bars: the bar widget says it handles them (`bar.vertical`); the icon button already sizes itself there. Clears the marketplace warning `bar-widget-no-vertical-support`.

Also:

- The bar widget defaults to the right section (`barWidget.defaultSection`),
  like Throttle and Notification Center.
- This changelog.
- Releases are cut automatically from the version in `manifest.json` and this file (`.github/workflows/release.yml`).
- Preview rendering uses the shared kit vendored in `vendor/yoyo-ui/preview/` (omarchy-yoyo-ui v0.4.0): the offscreen `KeyboardPanel` stub and the render helpers are no longer copied into `tests/preview/`.

## v1.4.5

Fixed:

- `"IpcHandler ... registered but will not be used"` on multi-monitor setups.
  The bar builds the widget once per monitor, so the `yoyo.system-tidy` IPC
  target was registered once per bar. The target now lives in a headless
  `Service.qml` (loaded once, `keepLoaded`).
  `qs ipc call yoyo.system-tidy open|close|toggle` and
  `omarchy-shell shell toggle yoyo.system-tidy` still open the panel on the
  focused monitor.

## v1.4.4

New:

- omarchy-yoyo-ui v0.3.0: the footer separator and the wide panel width now
  come from the shared kit (`StatusFooter`, `Theme.panelWide`). No visible
  change beyond the kit's own polish.
- `preview.png` is rendered offscreen by `tools/render-previews.sh` from a
  read-only fake backend (`tests/preview/backend.sh`) with made-up packages
  and sizes, so no data from a real machine is in the image.
- CI (`.github/workflows/ci.yml`) runs `tests/run.sh` (vendored-UI check,
  ShellCheck, Model/UI/backend tests) on every push and pull request.
- `tools/lint.sh` leaves the vendored `tools/sync-ui.sh` to omarchy-yoyo-ui.

No behaviour change.

## v1.4.3

Changed (no behaviour change):

- `Panel.qml` split into a backend and per-tab components.
- Pure keyboard cursor (`Nav.js`) and row rules (`Rows.js`), with tests; one
  filter setter and one chip-cursor setter replace the copies.
- Theme tokens instead of hand-picked sizes in the panel; qmllint-clean
  `BarWidget`, unused imports dropped.
- Bash: ShellCheck-clean with every optional check, `[[ ]]` throughout.
- `tools/lint.sh` (ShellCheck + qmllint) now runs as part of `tests/run.sh`;
  new backend error-path tests (210 tests in total).

Fixed:

- A faint rule above the footer separates it from the list.

New:

- README: the Tests section explains what `tests/run.sh` runs, step by step.

## v1.4.2

Changed:

- Uses the shared [omarchy-yoyo-ui](https://github.com/Loafer19/omarchy-yoyo-ui)
  v0.2.0 (vendored, was v0.1.0).
- List rows now use the library `ActionRow` in button style; the two-step
  confirm (4 s auto-disarm) moved to the shared `ConfirmController`.
- The local `ActionListRow` component was removed (about 130 lines).
- Tests check the vendored copy with `tools/sync-ui.sh --check`.

## v1.4.1

Changed:

- Uses the shared [omarchy-yoyo-ui](https://github.com/Loafer19/omarchy-yoyo-ui)
  v0.1.0 (vendored): Theme, ChipRow, EmptyState, KeyHints, StatusFooter.
- No visual changes; status flash no longer clears a newer in-progress
  message.
- Tests check the vendored copy with `tools/sync-ui.sh --check`.

## v1.4.0

Safety and correctness release.

New:

- Two-step confirm for every destructive action (Enter/click arms, second
  confirms, Esc cancels).
- Protected packages: omarchy*, base, linux*, *-ucode, *-dkms, sudo,
  mkinitcpio, bootloader, snapper/btrfs and GPU drivers can't be removed
  from the UI or the backend.
- Agent caches only clear tmp/log/cache dirs; memories, history, databases
  and auth are kept, and running agents are skipped.
- Real reclaimable sizes for pacman cache and Docker; stable Cleanup order;
  Startup can Enable again and applies changes with `--now`.
- Footer status with key hints, “≈ X reclaimable” total, loading and empty
  states, Theme singleton.
- Tests (model + backend fixtures), README table of what each cleanup
  removes, MIT license in the manifest.

Fixed:

- Status colors use Commons.Color; Extra and Orphans are separate lists;
  a single IPC handler opens the panel on the focused monitor.

## v1.3.3

Changed:

- Move `ChipRow` / `ActionListRow` into `components/`.
- Restore the Extra chip label.
- Refresh only the active tab on open, switch, and after actions.
- Drop unused `orphans_*` keys from `cleanup-status`.
- Trim comments; tighten README.

## v1.3.2

New:

- Keyboard cursor: Tab cycles tabs; h/l chips; j/k rows; Enter acts.
- Lazy package last-used (fast list first, then fill in).
- Cleanup: Mise unused (`mise prune` + download cache); Clean disabled at
  0 MiB.

Changed:

- Package remove snapshots via `omarchy snapshot create`; drop the Orphans
  cross-link from Cleanup.

## v1.3.1

Fixed:

- False empty states, with per-list Loading….
- Failed status when pkexec is cancelled or stderr is empty.
- Safer coredump clear and pacnew path checks; pipefail-hardened status
  helpers.

Changed:

- Copy polish (Agent CLIs, Web Apps, cleanup notes); ChipRow /
  ActionListRow with fill-only hover.

## v1.3.0

New:

- Launchers tab: Web Apps + TUIs chips.
- Agent CLIs under Packages (mise uninstall; session data untouched).
- Agent caches in Cleanup (chat history and tmp; login stays).

Changed:

- Dim and disable action buttons while an action is in flight.

## v1.2.0

New:

- Pacnew chip for `.pacnew` / `.pacsave` / `.pacorig` under `/etc`.
- Merge Autostart + Services into one Startup tab.
- Loading state for the Packages list.

Fixed:

- Safer cache/trash clears (refuse symlinks); safer autostart disable
  (temp + rename).

## v1.1.0

New:

- Services tab for user-added systemd `--user` units.
- Extra / Orphans chips on Packages; last-used time; snapper before remove.
- Cleanup: Docker prune, browser cache, journal, AUR + dev tool caches,
  orphans summary.
- Theme-aware styling, MDI broom icon, refreshed screenshots.

## v1.0.0

Initial release of System Tidy for Omarchy.

- Bar broom widget with a tabbed audit panel.
- **Packages** — extras beyond Omarchy defaults, with size and install date.
- **Webapps** — remove `omarchy webapp` launchers.
- **Autostart** — disable `.desktop` startup entries.
- **Cleanup** — pacman cache and other reclaimable disk targets.
