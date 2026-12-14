.pragma library
.import "Model.js" as Model

// What each tab shows and does, as pure functions: chips, row texts, the
// confirm key and hint of every row, and the backend command a row runs.
// Panel.qml and components/*Tab.qml only wire these to the UI.

var TABS = [
  { key: "packages", label: "Packages" },
  { key: "cleanup", label: "Cleanup" },
  { key: "startup", label: "Startup" },
  { key: "launchers", label: "Launchers" },
  { key: "disk", label: "Disk" }
]

var CHIPS = {
  packages: [
    { key: "extra", label: "Extra" },
    { key: "orphans", label: "Orphans" },
    { key: "pacnew", label: "Pacnew" },
    { key: "agents", label: "Agent CLIs" }
  ],
  startup: [
    { key: "autostart", label: "Autostart" },
    { key: "services", label: "Services" }
  ],
  launchers: [
    { key: "webapps", label: "Web Apps" },
    { key: "tuis", label: "TUIs" }
  ],
  disk: [
    { key: "snapshots", label: "Snapshots" },
    { key: "files", label: "Over 100 MiB" },
    { key: "huge", label: "Over 1 GiB" },
    { key: "leftovers", label: "Leftovers" },
    { key: "build", label: "Build dirs" },
    { key: "backups", label: "Backups" }
  ]
}

var DEFAULT_FILTERS = { packages: "extra", startup: "autostart", launchers: "webapps", disk: "snapshots" }

// Size floor (MiB) of each large-file chip, the leftovers and build lists.
var BIGFILE_MIN = { files: 100, huge: 1024, leftovers: 1, build: 50 }
function bigFileMin(filter) { return BIGFILE_MIN[filter] || 100 }

function chipsForTab(tab) { return CHIPS[tab] || [] }

// Fixed order (package caches, dev caches, apps, system logs, Trash) so a
// row never jumps under the cursor when sizes refresh.
var CLEANUP_ROWS = [
  { key: "pacman", label: "Pacman cache", action: "clean", note: "Packages no longer installed", warn: "Deletes cached packages of uninstalled software (needs password)" },
  { key: "aur", label: "AUR build cache", action: "clean", note: "yay/paru build artifacts, safe to delete", warn: "Deletes ~/.cache/yay and ~/.cache/paru" },
  { key: "dev-pip", dev: "pip", label: "pip cache", action: "clean", note: "re-downloads on demand", warn: "Runs pip cache purge" },
  { key: "dev-npm", dev: "npm", label: "npm cache", action: "clean", note: "cache and npx, re-download on demand", warn: "Runs npm cache clean, an npx folder goes to Trash" },
  { key: "dev-cargo", dev: "cargo", label: "Cargo registry", action: "clean", note: "re-downloads on demand", warn: "Moves to Trash" },
  { key: "dev-go", dev: "go", label: "Go caches", action: "clean", note: "module and build cache, rebuilt on demand", warn: "Runs go clean -modcache and -cache" },
  { key: "dev-bun", dev: "bun", label: "Bun cache", action: "clean", note: "re-downloads on demand", warn: "Runs bun pm cache rm" },
  { key: "dev-yarn", dev: "yarn", label: "Yarn cache", action: "clean", note: "re-downloads on demand", warn: "Runs yarn cache clean, a Berry folder goes to Trash" },
  { key: "dev-pnpm", dev: "pnpm", label: "pnpm store", action: "clean", note: "packages no project links to", warn: "Runs pnpm store prune" },
  { key: "dev-nuget", dev: "nuget", label: "NuGet caches", action: "clean", note: "packages and download caches", warn: "Runs dotnet nuget locals --clear" },
  { key: "dev-devtools-mcp", dev: "devtools-mcp", label: "Chrome DevTools MCP", action: "clean", note: "its downloaded Chrome and cache", warn: "Moves to Trash" },
  { key: "agents", label: "Agent caches", action: "clean", note: "Temp, logs & caches — keeps sessions, memories, login", warn: "Permanently deletes agent temp/log/cache dirs", irreversible: true },
  { key: "mise", label: "Mise unused", action: "clean", note: "mise prune + download cache", warn: "Removes tool versions no mise config uses (reinstall to get back)" },
  { key: "docker", label: "Docker (prune)", action: "clean", note: "Stopped containers, dangling images, build cache", warn: "Runs docker system prune (volumes and tagged images are kept)" },
  { key: "browser", label: "Browser cache", action: "clean", note: "Chrome, Chromium, Brave, Vivaldi, Firefox page cache — keeps logins", warn: "Deletes page caches (running browsers are skipped)" },
  { key: "coredump", label: "Coredumps", action: "clean", note: "Crash dumps (coredumpctl), safe to delete", warn: "Deletes all crash dumps (needs password)" },
  { key: "journal", label: "Journal logs", action: "clean", note: "Above the latest 100 MiB", warn: "Vacuums the journal to 100 MiB (needs password)" },
  { key: "trash", label: "Trash", action: "clean", note: "Empties the Trash folder", warn: "Permanently empties the Trash", irreversible: true }
]

function cleanupMb(status, key) { return parseFloat(status ? status[key] : 0) || 0 }

// Summed in this order (not row order) so the total is bit-for-bit what it
// always was.
var CLEANUP_KEYS = ["pacman", "coredump", "trash", "docker", "browser", "aur", "dev-pip", "dev-npm", "dev-cargo", "dev-go", "dev-bun", "dev-yarn", "dev-pnpm", "dev-nuget", "dev-devtools-mcp", "agents", "mise", "journal"]

// The rows the Cleanup tab shows: every row, except a dev tool cache that
// is empty (or not measured yet), so tools you don't use stay out of sight.
function cleanupRows(loaded, status) {
  return CLEANUP_ROWS.filter(function(r) { return !r.dev || (loaded && cleanupMb(status, r.key) > 0) })
}

// The folders a dev row would touch (~ form), as the backend resolved them
// from the tool, and the ones it refuses (outside $HOME or behind a symlink).
function devPaths(status, row) {
  var all = status && status.devPaths && row ? status.devPaths[row.dev] : null
  return all || []
}

function devSkipped(status, row) {
  var all = status && status.devSkipped && row ? status.devSkipped[row.dev] : null
  return all || []
}

function homePaths(paths) {
  return paths.map(Model.homePath).join(", ")
}

// A dev cache whose tool is gone (cleanup-status dev-orphans).
function devCacheOrphan(status, row) {
  var orphans = status ? String(status.devOrphans || "") : ""
  var tool = row ? row.dev : ""
  if (!tool || orphans === "") return false
  return orphans.split(" ").indexOf(tool) >= 0
}

function cleanupTotalMb(status) {
  var t = 0
  for (var i = 0; i < CLEANUP_KEYS.length; i++) t += cleanupMb(status, CLEANUP_KEYS[i])
  return t
}

function cleanupLabel(key) {
  for (var i = 0; i < CLEANUP_ROWS.length; i++) {
    if (CLEANUP_ROWS[i].key === key) return CLEANUP_ROWS[i].label
  }
  return key
}

// Disk lists of paths (o opens a folder), and their backend verbs.
var PATH_FILTERS = ["files", "huge", "leftovers", "build", "backups"]
var PATH_VERBS = { file: "bigfiles", leftover: "leftovers", build: "builddirs", backup: "backups" }

// folder: the list has files whose folder o opens.
function keyHints(armed, hasFilters, folder) {
  if (armed) return [["Enter", "confirm"], ["Esc", "cancel"]]
  var h = [["Tab", "tabs"]]
  if (hasFilters) h.push(["h l", "filters"])
  h.push(["j k", "rows"], ["Enter", "act"])
  if (folder) h.push(["o", "folder"])
  h.push(["Esc", "close"])
  return h
}

function confirmHint(text) { return text + " — again to confirm" }

// Stable confirm key per row (survives list reloads).
function rowKey(tab, packagesFilter, item) {
  if (!item) return ""
  if (tab === "packages") return "packages:" + packagesFilter + ":" + (item.path || item.id || item.name)
  if (tab === "cleanup") return "cleanup:" + item.key
  if (tab === "disk") {
    if (item.kind === "load") return "disk:load"
    if (item.path) return "disk:" + (item.kind && PATH_VERBS[item.kind] ? item.kind : "file") + ":" + item.path
    return "disk:snapshot:" + item.config + ":" + item.number
  }
  return tab + ":" + (item.kind || "") + ":" + item.name
}

// ---------------------------------------------------------------- lists

function startupItems(filter, systemdUnits, autostartItems) {
  if (filter === "services") {
    return systemdUnits.map(function(u) {
      return { name: u.name, status: u.status, kind: "systemd", detail: u.type, origin: "user", warning: "" }
    })
  }
  return autostartItems.map(function(a) {
    return { name: a.name, status: a.status, kind: "autostart", detail: a.source, origin: a.origin || "user", warning: Model.autostartWarning(a.name) }
  })
}

function launchersItems(filter, tuis, webapps) {
  if (filter === "tuis") return tuis.map(function(t) { return { name: t.name, kind: "tui" } })
  return webapps.map(function(w) { return { name: w.name, kind: "webapp" } })
}

// Disk › Snapshots before they are read (that needs the password): one row
// that reads them. Without snapper: nothing.
var SNAPSHOTS_LOAD_ROW = { kind: "load", name: "Read snapshots" }

// lists: { snapperReady, snapshotsLoaded, snapshots, bigFiles, leftovers, buildDirs, backups }
function diskItems(filter, lists) {
  var l = lists || {}
  if (filter === "files" || filter === "huge") return l.bigFiles || []
  if (filter === "leftovers") return l.leftovers || []
  if (filter === "build") return l.buildDirs || []
  if (filter === "backups") return l.backups || []
  if (!l.snapperReady) return []
  if (!l.snapshotsLoaded) return [SNAPSHOTS_LOAD_ROW]
  return l.snapshots || []
}

function isFileFilter(filter) { return PATH_FILTERS.indexOf(filter) >= 0 }

// The backend command o (or a click on the row's text) runs.
function openArgs(item) {
  var path = item ? item.path : ""
  if (!path) return null
  return [(PATH_VERBS[item.kind] || "bigfiles") + "-open", path]
}

// Where o opens: the folder itself for leftovers, the project for a build
// folder, else the containing folder.
function openTarget(item) {
  if (item.kind === "leftover") return item.path
  return item.dir
}

// "≈ X reclaimable" for the Disk lists that have a total: leftovers count
// high and medium confidence only, build folders and backups count all.
function diskTotalMb(filter, items) {
  if (filter !== "leftovers" && filter !== "build" && filter !== "backups") return 0
  var t = 0
  for (var i = 0; i < (items || []).length; i++) {
    if (filter === "leftovers" && items[i].confidence === "low") continue
    t += (parseFloat(items[i].bytes) || 0) / (1024 * 1024)
  }
  return t
}

// ---------------------------------------------------------------- texts

function emptyText(tab, filter) {
  if (tab === "packages") {
    if (filter === "orphans") return { title: "No orphaned packages", subtitle: "Nothing is left over from removed software" }
    if (filter === "pacnew") return { title: "No .pacnew/.pacsave/.pacorig files found", subtitle: "No config updates are waiting to be merged" }
    if (filter === "agents") return { title: "No agent CLIs installed", subtitle: "Agent CLIs from Omarchy's packages or mise show up here" }
    return { title: "No packages beyond the Omarchy defaults", subtitle: "Everything explicitly installed is part of Omarchy" }
  }
  if (tab === "startup") {
    if (filter === "services") return { title: "No user-added systemd services found", subtitle: "Only units in ~/.config/systemd/user are listed" }
    return { title: "No autostart entries found", subtitle: "" }
  }
  if (tab === "disk") {
    if (filter === "snapshots") return { title: "No snapper snapshots", subtitle: "Snapper is not installed or has no config, or only the running system is there" }
    if (filter === "leftovers") return { title: "No leftovers of removed apps", subtitle: "Folders in ~/.config, ~/.cache and ~/.local/share whose app is gone show up here" }
    if (filter === "build") return { title: "No old Rust build folders", subtitle: "target/ next to a Cargo.toml, untouched for 14 days, in ~/Work, ~/projects, ~/code and the like (or the folders in ~/.config/yoyo.system-tidy/roots)" }
    if (filter === "backups") return { title: "No Omarchy backups", subtitle: "Configs Omarchy reset leave a .bak.<time> copy in ~/.config" }
    return { title: "No files over " + (filter === "huge" ? "1 GiB" : "100 MiB"), subtitle: "Your home folder, without hidden folders, .git and node_modules" }
  }
  if (tab === "launchers") {
    if (filter === "tuis") return { title: "No TUI launchers found", subtitle: "TUIs added with Install › TUI show up here" }
    return { title: "No Web App launchers found", subtitle: "Web apps added with Install › Web App show up here" }
  }
  return { title: "", subtitle: "" }
}

function packageIsProtected(filter, item) {
  return filter !== "pacnew" && filter !== "agents" && !!item.protected
}

function packageSubtitle(filter, item) {
  if (filter === "pacnew") return Model.formatBytes(item.bytes) + " · " + item.path + " · review with pacdiff"
  if (filter === "agents") return Model.formatMib(item.sizeMb) + " · " + item.detail
  var line = (item.protected ? "needed by the system · " : "") + Model.formatMib(item.sizeMb) + " · installed " + item.date
  if (item.lastUsed && item.lastUsed !== "") line += " · used " + item.lastUsed
  return line
}

function packageArmedText(filter, item) {
  return confirmHint(filter === "pacnew" ? "Deletes it — merge first with sudo pacdiff"
    : filter === "agents" ? "Uninstalls " + item.name + (item.detail === "package" ? " (pacman -Rns after a snapshot)" : " (mise + stub)")
    : "pacman -Rns " + item.name + " after a snapshot")
}

function startupSubtitle(item) {
  var where = item.kind === "systemd" ? item.detail + " · ~/.config/systemd/user"
    : item.detail.replace(/^\/home\/[^\/]+/, "~")
  return item.status + " · " + where
}

function startupArmedText(item) {
  return confirmHint(item.warning !== ""
    ? "Disabling: " + item.warning
    : item.kind === "systemd" ? "Stops it now and at login" : "Stops it from starting at login")
}

function cleanupSubtitle(row, loaded, status) {
  if (!loaded) return "Measuring…"
  var size = Model.formatMib(status[row.key] || 0)
  var note = row.note
  if (row.key === "journal" && status.journalTotal > 0)
    note += " · " + Model.formatMib(status.journalTotal) + " in total"
  if (row.key === "pacman" && status.pacmanTotal > 0)
    note += " · cache is " + Model.formatMib(status.pacmanTotal) + " in total"
  if (row.key === "mise" && status.misePrunable) {
    var versions = String(status.misePrunable).split(" ").filter(function(v) { return v !== "" })
    note = versions.slice(0, 3).join(", ") + (versions.length > 3 ? " +" + (versions.length - 3) + " more" : "") + " · " + note
  }
  if (row.dev) {
    var shown = devPaths(status, row)
    var skipped = devSkipped(status, row)
    if (devCacheOrphan(status, row))
      note = (row.dev === "nuget" ? "no dotnet SDK, leftovers" : row.dev + " is not installed, leftovers") + " · goes to Trash"
    if (shown.length > 0) note = homePaths(shown) + " · " + note
    if (skipped.length > 0) note += " · not touched, outside your home folder or a symlink: " + homePaths(skipped)
  }
  if (row.key === "agents" && status.agentsRunning)
    note = "skips running " + status.agentsRunning.split(" ").join(", ") + " · " + note
  return note !== "" ? size + " · " + note : size
}

function snapshotTitle(item) {
  if (item.kind === "load") return item.name
  return "Snapshot " + item.number + (item.config !== "root" ? " · " + item.config : "")
}

function snapshotSubtitle(item) {
  if (item.kind === "load") return "Snapper keeps them root-only, so this asks for your password"
  var parts = [item.date || "no date", item.bytes >= 0 ? Model.formatMib(item.bytes / (1024 * 1024)) : "size unknown"]
  if (item.description) parts.push(item.description)
  return parts.join(" · ")
}

function snapshotArmedText(item) {
  return confirmHint("Deletes snapshot " + item.number + " for good (needs password)")
}

function fileSubtitle(item) {
  return Model.formatMib(item.bytes / (1024 * 1024)) + " · changed " + Model.formatDay(item.mtime) + " · " + Model.homePath(item.dir)
}

function fileArmedText() {
  return confirmHint("Moves it to Trash, restore it from there")
}

function cleanupArmedText(row, status) {
  var shown = row.dev ? homePaths(devPaths(status, row)) : ""
  if (devCacheOrphan(status, row)) return confirmHint("Moves the " + row.label + " leftovers to Trash" + (shown !== "" ? ": " + shown : ""))
  if (shown !== "") return confirmHint(row.warn + ": " + shown)
  return confirmHint(row.warn || ("Deletes " + row.label.toLowerCase()))
}

// ---------------------------------------------------------------- path lists

function pathTitle(item) {
  return item.name
}

function pathSubtitle(item) {
  var size = item.bytes >= 1024 * 1024 ? Model.formatMib(item.bytes / (1024 * 1024)) : Model.formatBytes(item.bytes)
  if (item.kind === "leftover")
    return size + " · changed " + Model.formatDay(item.mtime) + " · " + Model.homePath(item.dir) + " · " + (item.app ? item.app + " is not installed" : "no app found")
  if (item.kind === "build") return size + " · built " + Model.formatDay(item.mtime) + " · " + Model.homePath(item.dir)
  if (item.kind === "backup") {
    var what = item.backupKind === "plugin" ? "removed plugin" : item.backupKind === "omarchy" ? "Omarchy backup" : "plain .bak, maybe not Omarchy's"
    return size + " · saved " + Model.formatDay(item.mtime) + " · " + Model.homePath(item.dir) + " · " + what
  }
  return fileSubtitle(item)
}

// Badge on a path row: how sure the leftover guess is (high has none).
function pathBadge(item) {
  if (item.kind === "leftover" && item.confidence !== "high") return item.confidence === "low" ? "unsure" : "check"
  return ""
}

function pathActionLabel(item) {
  return item.kind === "build" ? "Clean" : "Trash"
}

function pathArmedText(item) {
  if (item.kind === "leftover") {
    if (item.confidence === "low") return confirmHint("No app found and used lately, check it first · moves it to Trash")
    return confirmHint("Moves " + Model.homePath(item.path) + " to Trash, restore it from there")
  }
  if (item.kind === "build") return confirmHint("Moves " + item.project + "/target to Trash, restore it from there")
  if (item.kind === "backup") return confirmHint("Moves the backup to Trash, restore it from there")
  return fileArmedText()
}

// ---------------------------------------------------------------- actions

// ctx: { tab, packagesFilter, cleanupLoaded, cleanupStatus }
function rowActionAvailable(ctx, item) {
  if (ctx.tab === "packages" && (ctx.packagesFilter === "extra" || ctx.packagesFilter === "orphans"))
    return !item.protected
  if (ctx.tab === "startup") return item.status === "enabled" || item.status === "disabled"
  if (ctx.tab === "cleanup") return ctx.cleanupLoaded && cleanupMb(ctx.cleanupStatus, item.key) > 0
  if (ctx.tab === "disk") return item.kind === "load" || !!item.path || (item.number > 0 && !item.keep)
  return true
}

// Re-enabling a startup item is harmless and undoable: it skips the confirm.
// Reading the snapshots only reads: no confirm either.
function runsWithoutConfirm(ctx, item) {
  return (ctx.tab === "startup" && item.status === "disabled") || (ctx.tab === "disk" && item.kind === "load")
}

function startupEnableAction(item) {
  if (item.kind === "systemd") return { args: ["systemd-enable", item.name], message: "Enabling " + item.name + "…" }
  return { args: ["autostart-enable", item.name], message: "Enabling " + item.name + "…" }
}

// The backend command for a confirmed row: { args, message }, or null.
function rowAction(ctx, item) {
  if (ctx.tab === "packages") {
    if (ctx.packagesFilter === "pacnew") return { args: ["packages-pacnew-remove", item.path], message: "Removing " + item.name + "…" }
    if (ctx.packagesFilter === "agents") return { args: ["agents-remove", item.id], message: "Removing " + item.name + " (keeps sessions)…" }
    return { args: ["packages-remove", item.name], message: "Snapshotting + removing " + item.name + "…" }
  }
  if (ctx.tab === "launchers") {
    if (item.kind === "tui") return { args: ["tui-remove", item.name], message: "Removing " + item.name + "…" }
    return { args: ["webapps-remove", item.name], message: "Removing " + item.name + "…" }
  }
  if (ctx.tab === "startup") {
    if (item.status === "enabled") {
      if (item.kind === "systemd") return { args: ["systemd-disable", item.name], message: "Disabling " + item.name + "…" }
      return { args: ["autostart-disable", item.name], message: "Disabling " + item.name + "…" }
    }
    if (item.status === "disabled") return startupEnableAction(item)
    return null
  }
  if (ctx.tab === "disk") {
    if (item.kind === "load") return null
    if (item.kind === "build") return { args: ["builddirs-clean", item.path], message: "Cleaning " + item.name + "…" }
    if (item.kind === "leftover") return { args: ["leftovers-trash", item.path], message: "Moving " + item.name + " to Trash…" }
    if (item.kind === "backup") return { args: ["backups-trash", item.path], message: "Moving " + item.name + " to Trash…" }
    if (item.path) return { args: ["bigfiles-trash", item.path], message: "Moving " + item.name + " to Trash…" }
    if (item.keep || !(item.number > 0)) return null
    return { args: ["snapshots-remove", item.config, String(item.number)], message: "Deleting snapshot " + item.number + "…" }
  }
  if (ctx.tab === "cleanup") {
    if (cleanupMb(ctx.cleanupStatus, item.key) <= 0) return null
    var args = ["cleanup-run", item.key]
    // A dev cache runs on the folders that were shown: the backend refuses
    // if they are not the ones it resolves now.
    if (item.dev) {
      var confirmed = devPaths(ctx.cleanupStatus, item)
      if (confirmed.length === 0) return null
      args = args.concat(confirmed)
    }
    return { args: args, message: "Cleaning " + cleanupLabel(item.key) + "…" }
  }
  return null
}
