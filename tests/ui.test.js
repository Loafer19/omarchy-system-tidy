// Tests for the panel's pure logic (Nav.js: cursor moves, Rows.js: texts,
// keys and backend commands):  node tests/ui.test.js
const { load, eq, done } = require("./harness")
const Model = load("Model.js")
const N = load("Nav.js")
const R = load("Rows.js", { Model })

const tabs = R.TABS
const pk = R.chipsForTab("packages")
function ctx(over) {
  return Object.assign({ tabs, activeTab: "packages", chips: pk, filterKey: "extra", itemCount: 3 }, over || {})
}

// --- Nav: helpers ------------------------------------------------------------
eq("indexOfKey finds, else 0", [N.indexOfKey(tabs, "startup"), N.indexOfKey(tabs, "nope"), N.indexOfKey([], "x")], [2, 0, 0])
eq("indexOfKey compares as strings", N.indexOfKey([{ key: 1 }, { key: 2 }], "2"), 1)
eq("clampIndex", [N.clampIndex(-1, 3), N.clampIndex(1, 3), N.clampIndex(5, 3), N.clampIndex(2, 0)], [0, 1, 2, 0])

// --- Nav: first key press ------------------------------------------------------
eq("initialCursor: rows when the list has items", N.initialCursor(ctx()), { section: "rows", index: 0 })
eq("initialCursor: active filter chip when the list is empty", N.initialCursor(ctx({ itemCount: 0, filterKey: "pacnew" })), { section: "filters", index: 2 })
eq("initialCursor: active tab when there is nothing else", N.initialCursor(ctx({ activeTab: "cleanup", chips: [], itemCount: 0 })), { section: "tabs", index: 1 })

// --- Nav: vertical -------------------------------------------------------------
const tabsAt = { section: "tabs", index: 0 }, filtersAt = { section: "filters", index: 1 }
eq("tabs ↓ → active filter", N.move(tabsAt, 0, 1, ctx({ filterKey: "orphans" })), { section: "filters", index: 1 })
eq("tabs ↓ without filters → first row", N.move(tabsAt, 0, 1, ctx({ chips: [] })), { section: "rows", index: 0 })
eq("tabs ↓ with nothing below → stays", N.move(tabsAt, 0, 1, ctx({ chips: [], itemCount: 0 })), null)
eq("tabs ↑ → stays", N.move(tabsAt, 0, -1, ctx()), null)
eq("filters ↓ → first row", N.move(filtersAt, 0, 1, ctx()), { section: "rows", index: 0 })
eq("filters ↓ on an empty list → stays", N.move(filtersAt, 0, 1, ctx({ itemCount: 0 })), null)
eq("filters ↑ → active tab", N.move(filtersAt, 0, -1, ctx({ activeTab: "launchers" })), { section: "tabs", index: 3 })
eq("rows ↓ → next row, scrolled", N.move({ section: "rows", index: 0 }, 0, 1, ctx()), { section: "rows", index: 1, position: true })
eq("rows ↓ at the end → stays on the last row", N.move({ section: "rows", index: 2 }, 0, 1, ctx()), { section: "rows", index: 2, position: true })
eq("rows ↑ → previous row", N.move({ section: "rows", index: 2 }, 0, -1, ctx()), { section: "rows", index: 1, position: true })
eq("rows ↑ on the first row → active filter", N.move({ section: "rows", index: 0 }, 0, -1, ctx({ filterKey: "agents" })), { section: "filters", index: 3, position: true })
eq("rows ↑ on the first row without filters → active tab", N.move({ section: "rows", index: 0 }, 0, -1, ctx({ activeTab: "cleanup", chips: [] })), { section: "tabs", index: 1, position: true })

// --- Nav: horizontal -----------------------------------------------------------
eq("tabs → switches tab", N.move({ section: "tabs", index: 0 }, 1, 0, ctx()), { section: "tabs", index: 1, tab: "cleanup" })
eq("tabs ← at the start → clamps", N.move({ section: "tabs", index: 0 }, -1, 0, ctx()), { section: "tabs", index: 0, tab: "packages" })
eq("tabs → at the end → clamps", N.move({ section: "tabs", index: 4 }, 1, 0, ctx()), { section: "tabs", index: 4, tab: "disk" })
eq("filters → applies the next filter", N.move({ section: "filters", index: 0 }, 1, 0, ctx()), { section: "filters", index: 1, filter: "orphans" })
eq("filters ← at the start → clamps", N.move({ section: "filters", index: 0 }, -1, 0, ctx()), { section: "filters", index: 0, filter: "extra" })
eq("filters on a tab without filters → nothing", N.move({ section: "filters", index: 0 }, 1, 0, ctx({ chips: [] })), null)
eq("rows ←/→ → nothing", N.move({ section: "rows", index: 1 }, 1, 0, ctx()), null)
eq("no movement → nothing", N.move({ section: "rows", index: 1 }, 0, 0, ctx()), null)

// --- Nav: Tab / Shift+Tab ------------------------------------------------------
eq("cycleIndex forward + wrap", [N.cycleIndex(tabs, "packages", 1), N.cycleIndex(tabs, "disk", 1)], [1, 0])
eq("cycleIndex backward + wrap", [N.cycleIndex(tabs, "cleanup", -1), N.cycleIndex(tabs, "packages", -1)], [0, 4])
eq("cycleIndex with no tabs", N.cycleIndex([], "packages", 1), -1)

// --- Rows: constants -----------------------------------------------------------
eq("tabs in order", tabs.map(t => t.key), ["packages", "cleanup", "startup", "launchers", "disk"])
eq("chipsForTab", ["packages", "cleanup", "startup", "launchers", "nope"].map(t => R.chipsForTab(t).map(c => c.key)),
  [["extra", "orphans", "pacnew", "agents"], [], ["autostart", "services"], ["webapps", "tuis"], []])
eq("default filter is each tab's first chip", ["packages", "startup", "launchers"].map(t => R.DEFAULT_FILTERS[t] === R.chipsForTab(t)[0].key), [true, true, true])
eq("cleanup rows: fixed order", R.CLEANUP_ROWS.map(r => r.key), ["pacman", "aur", "dev-pip", "dev-npm", "dev-cargo", "dev-go", "dev-bun", "dev-yarn", "dev-pnpm", "dev-nuget", "dev-devtools-mcp", "agents", "mise", "docker", "browser", "coredump", "journal", "trash"])
eq("cleanup rows: one dev row per Model.DEV_CACHE_KEYS entry", R.CLEANUP_ROWS.filter(r => r.dev).map(r => r.dev), Model.DEV_CACHE_KEYS)
eq("cleanup rows: total covers every row", R.CLEANUP_KEYS.slice().sort(), R.CLEANUP_ROWS.map(r => r.key).sort())
eq("cleanup rows: irreversible ones", R.CLEANUP_ROWS.filter(r => r.irreversible).map(r => r.key), ["agents", "trash"])

// The backend must accept every cleanup target the UI can send.
const backend = require("fs").readFileSync(require("path").join(__dirname, "..", "scripts/backend.sh"), "utf8")
const caseLabels = backend.match(/^\s*[a-z][a-z|-]*\)/gm).map(l => l.trim().slice(0, -1).split("|")).reduce((a, b) => a.concat(b), [])
eq("backend knows every cleanup target", R.CLEANUP_ROWS.filter(r => caseLabels.indexOf(r.key) < 0).map(r => r.key), [])
eq("backend knows every disk verb", ["leftovers", "builddirs", "backups"].map(v => [v + "-list", v + (v === "builddirs" ? "-clean" : "-trash"), v + "-open"])
  .reduce((a, b) => a.concat(b), []).filter(v => caseLabels.indexOf(v) < 0), [])

// --- Rows: dev caches and mise -------------------------------------------------
const devStatus = Model.parseCleanupStatus([
  "dev-npm\t281", "dev-path-npm\t/home/u/.npm/_cacache", "dev-path-npm\t/home/u/.npm/_npx",
  "dev-bun\t2399", "dev-path-bun\t/home/u/.bun/install/cache",
  "dev-nuget\t4000", "dev-path-nuget\t/home/u/.nuget/packages", "dev-path-nuget\t/home/u/.local/share/NuGet",
  "dev-go\t900", "dev-path-go\t/home/u/go/pkg/mod", "dev-skipped-go\t/mnt/big/gocache",
  "dev-orphans\tbun nuget", "mise\t410",
  "mise-prunable\tnode@18.0.0 python@3.10.2 go@1.21.0 rust@1.70.0", ""].join("\n"))
eq("cleanupRows: empty dev caches hidden, others always", R.cleanupRows(true, devStatus).map(r => r.key),
  ["pacman", "aur", "dev-npm", "dev-go", "dev-bun", "dev-nuget", "agents", "mise", "docker", "browser", "coredump", "journal", "trash"])
eq("cleanupRows: no dev rows before measuring", R.cleanupRows(false, devStatus).filter(r => r.dev).length, 0)
eq("cleanupTotalMb counts dev rows", R.cleanupTotalMb(devStatus), 281 + 900 + 2399 + 4000 + 410)
const drow = k => R.CLEANUP_ROWS.filter(r => r.key === k)[0]
eq("devPaths and devSkipped come from the status", [R.devPaths(devStatus, drow("dev-npm")), R.devSkipped(devStatus, drow("dev-go")), R.devPaths(devStatus, drow("dev-pip")), R.devPaths(null, drow("dev-npm"))],
  [["/home/u/.npm/_cacache", "/home/u/.npm/_npx"], ["/mnt/big/gocache"], [], []])
eq("dev subtitle shows the resolved folders", R.cleanupSubtitle(drow("dev-npm"), true, devStatus), "281.0 MiB · ~/.npm/_cacache, ~/.npm/_npx · cache and npx, re-download on demand")
eq("dev subtitle, tool gone", R.cleanupSubtitle(drow("dev-bun"), true, devStatus), "2.34 GiB · ~/.bun/install/cache · bun is not installed, leftovers · goes to Trash")
eq("dev subtitle, dotnet without SDK", R.cleanupSubtitle(drow("dev-nuget"), true, devStatus), "3.91 GiB · ~/.nuget/packages, ~/.local/share/NuGet · no dotnet SDK, leftovers · goes to Trash")
eq("dev subtitle says what it will not touch", R.cleanupSubtitle(drow("dev-go"), true, devStatus),
  "900.0 MiB · ~/go/pkg/mod · module and build cache, rebuilt on demand · not touched, outside your home folder or a symlink: /mnt/big/gocache")
eq("dev armed text names the folders", [R.cleanupArmedText(drow("dev-npm"), devStatus), R.cleanupArmedText(drow("dev-bun"), devStatus), R.cleanupArmedText(drow("dev-go"), devStatus)],
  ["Runs npm cache clean, an npx folder goes to Trash: ~/.npm/_cacache, ~/.npm/_npx — again to confirm",
   "Moves the Bun cache leftovers to Trash: ~/.bun/install/cache — again to confirm",
   "Runs go clean -modcache and -cache: ~/go/pkg/mod — again to confirm"])
eq("armed text without resolved folders falls back", R.cleanupArmedText(drow("dev-bun"), Model.parseCleanupStatus("dev-orphans\tbun\n")), "Moves the Bun cache leftovers to Trash — again to confirm")
eq("mise subtitle names what prune drops", R.cleanupSubtitle(drow("mise"), true, devStatus), "410.0 MiB · node@18.0.0, python@3.10.2, go@1.21.0 +1 more · mise prune + download cache")
eq("rowAction dev cache passes the confirmed folders", [
  R.rowAction({ tab: "cleanup", cleanupLoaded: true, cleanupStatus: devStatus }, drow("dev-bun")),
  R.rowAction({ tab: "cleanup", cleanupLoaded: true, cleanupStatus: devStatus }, drow("dev-npm")).args,
  R.rowAction({ tab: "cleanup", cleanupLoaded: true, cleanupStatus: Model.parseCleanupStatus("dev-bun\t5\n") }, drow("dev-bun"))], [
  { args: ["cleanup-run", "dev-bun", "/home/u/.bun/install/cache"], message: "Cleaning Bun cache…" },
  ["cleanup-run", "dev-npm", "/home/u/.npm/_cacache", "/home/u/.npm/_npx"],
  null])
eq("rowAction non-dev cleanup row carries no folders", R.rowAction({ tab: "cleanup", cleanupLoaded: true, cleanupStatus: Model.parseCleanupStatus("aur\t5\n") }, drow("aur")).args, ["cleanup-run", "aur"])
eq("cleanup texts end without a period", R.CLEANUP_ROWS.map(r => [r.label, r.note, r.warn]).reduce((a, b) => a.concat(b), [])
  .concat(["dev-bun", "dev-nuget", "dev-go", "dev-npm"].map(k => R.cleanupSubtitle(drow(k), true, devStatus)), ["dev-bun", "dev-go", "dev-npm"].map(k => R.cleanupArmedText(drow(k), devStatus))).filter(t => /\.$/.test(t)), [])

// --- Rows: cleanup sizes -------------------------------------------------------
const status = Model.parseCleanupStatus("pacman\t289\npacman-total\t5498\njournal\t71.4\njournal-total\t171.4\nagents\t6\nagents-running\tcodex claude\n")
eq("cleanupMb", [R.cleanupMb(status, "pacman"), R.cleanupMb(status, "trash"), R.cleanupMb(null, "pacman"), R.cleanupMb({ x: "abc" }, "x")], [289, 0, 0, 0])
eq("cleanupTotalMb", R.cleanupTotalMb(status), 289 + 71.4 + 6)
eq("cleanupLabel", [R.cleanupLabel("aur"), R.cleanupLabel("nope")], ["AUR build cache", "nope"])
const row = k => R.CLEANUP_ROWS.filter(r => r.key === k)[0]
eq("cleanupSubtitle while measuring", R.cleanupSubtitle(row("pacman"), false, status), "Measuring…")
eq("cleanupSubtitle pacman total", R.cleanupSubtitle(row("pacman"), true, status), "289.0 MiB · Packages no longer installed · cache is 5.37 GiB in total")
eq("cleanupSubtitle journal total", R.cleanupSubtitle(row("journal"), true, status), "71.4 MiB · Above the latest 100 MiB · 171.4 MiB in total")
eq("cleanupSubtitle agents running", R.cleanupSubtitle(row("agents"), true, status), "6.0 MiB · skips running codex, claude · Temp, logs & caches — keeps sessions, memories, login")
eq("cleanupSubtitle zero size", R.cleanupSubtitle(row("trash"), true, status), "0.0 MiB · Empties the Trash folder")
eq("cleanupArmedText", R.cleanupArmedText(row("trash")), "Permanently empties the Trash — again to confirm")
eq("cleanupArmedText without warn", R.cleanupArmedText({ key: "x", label: "Foo Cache" }), "Deletes foo cache — again to confirm")

// --- Rows: hints and keys ------------------------------------------------------
eq("keyHints armed", R.keyHints(true, true), [["Enter", "confirm"], ["Esc", "cancel"]])
eq("keyHints with filters", R.keyHints(false, true).map(h => h[0]), ["Tab", "h l", "j k", "Enter", "Esc"])
eq("keyHints without filters", R.keyHints(false, false).map(h => h[0]), ["Tab", "j k", "Enter", "Esc"])
eq("rowKey", [
  R.rowKey("packages", "extra", { name: "steam" }),
  R.rowKey("packages", "pacnew", { name: "a.pacnew", path: "/etc/a.pacnew" }),
  R.rowKey("packages", "agents", { name: "Codex", id: "codex" }),
  R.rowKey("cleanup", "", { key: "aur", label: "AUR" }),
  R.rowKey("startup", "services", { name: "x.service", kind: "systemd" }),
  R.rowKey("launchers", "webapps", { name: "Chat" }),
  R.rowKey("packages", "extra", null)
], ["packages:extra:steam", "packages:pacnew:/etc/a.pacnew", "packages:agents:codex", "cleanup:aur", "startup:systemd:x.service", "launchers::Chat", ""])
eq("rowKey: same name in another filter is another row", R.rowKey("packages", "orphans", { name: "steam" }) !== R.rowKey("packages", "extra", { name: "steam" }), true)

// --- Rows: lists ---------------------------------------------------------------
const units = Model.parseSystemdUnits("fluxd.service\tenabled\tservice\n")
const autos = Model.parseAutostart("gnome-keyring-secrets\tenabled\t/etc/xdg/autostart\tsystem\nnextcloud\tdisabled\t/home/yoyo/.config/autostart\t\n")
eq("startupItems services", R.startupItems("services", units, autos), [{ name: "fluxd.service", status: "enabled", kind: "systemd", detail: "service", origin: "user", warning: "" }])
const st = R.startupItems("autostart", units, autos)
eq("startupItems autostart: kind, origin default, warning", st.map(i => [i.name, i.kind, i.origin, i.warning !== ""]),
  [["gnome-keyring-secrets", "autostart", "system", true], ["nextcloud", "autostart", "user", false]])
eq("launchersItems", [R.launchersItems("tuis", [{ name: "btop" }], [{ name: "Chat" }]), R.launchersItems("webapps", [{ name: "btop" }], [{ name: "Chat" }])],
  [[{ name: "btop", kind: "tui" }], [{ name: "Chat", kind: "webapp" }]])

// --- Rows: texts ---------------------------------------------------------------
eq("emptyText per tab/filter", [["packages", "extra"], ["packages", "orphans"], ["packages", "pacnew"], ["packages", "agents"], ["startup", "autostart"], ["startup", "services"], ["launchers", "webapps"], ["launchers", "tuis"], ["cleanup", ""]]
  .map(a => R.emptyText(a[0], a[1]).title), ["No packages beyond the Omarchy defaults", "No orphaned packages", "No .pacnew/.pacsave/.pacorig files found", "No agent CLIs installed",
  "No autostart entries found", "No user-added systemd services found", "No Web App launchers found", "No TUI launchers found", ""])
eq("packageIsProtected only in Extra/Orphans", [R.packageIsProtected("extra", { protected: true }), R.packageIsProtected("orphans", { protected: true }), R.packageIsProtected("pacnew", { protected: true }), R.packageIsProtected("extra", {})], [true, true, false, false])
eq("packageSubtitle extra", R.packageSubtitle("extra", { protected: true, sizeMb: 7.8, date: "2026-09-29", lastUsed: "today" }), "needed by the system · 7.8 MiB · installed 2026-09-29 · used today")
eq("packageSubtitle extra, never used", R.packageSubtitle("extra", { sizeMb: 19.5, date: "2026-09-29", lastUsed: "" }), "19.5 MiB · installed 2026-09-29")
eq("packageSubtitle pacnew", R.packageSubtitle("pacnew", { bytes: 5203, path: "/etc/a.pacnew" }), "5.1 KiB · /etc/a.pacnew · review with pacdiff")
eq("packageSubtitle agents", R.packageSubtitle("agents", { sizeMb: 50, detail: "~/.local/bin/codex" }), "50.0 MiB · ~/.local/bin/codex")
eq("packageArmedText", ["extra", "pacnew", "agents"].map(f => R.packageArmedText(f, { name: "codex" })),
  ["pacman -Rns codex after a snapshot — again to confirm", "Deletes it — merge first with sudo pacdiff — again to confirm", "Uninstalls codex (mise + stub) — again to confirm"])
eq("packageArmedText: an agent installed as a package (Omarchy 4.6)", R.packageArmedText("agents", { name: "Codex", detail: "package" }),
  "Uninstalls Codex (pacman -Rns after a snapshot) — again to confirm")
eq("startupSubtitle", [R.startupSubtitle({ kind: "systemd", detail: "timer", status: "disabled" }), R.startupSubtitle({ kind: "autostart", detail: "/home/yoyo/.config/autostart", status: "enabled" })],
  ["disabled · timer · ~/.config/systemd/user", "enabled · ~/.config/autostart"])
eq("startupArmedText", [R.startupArmedText({ kind: "systemd", warning: "" }), R.startupArmedText({ kind: "autostart", warning: "" }), R.startupArmedText({ kind: "autostart", warning: "breaks X" })],
  ["Stops it now and at login — again to confirm", "Stops it from starting at login — again to confirm", "Disabling: breaks X — again to confirm"])

// --- Rows: actions -------------------------------------------------------------
const loaded = { cleanupLoaded: true, cleanupStatus: status }
const c = (tab, packagesFilter) => Object.assign({ tab, packagesFilter: packagesFilter || "extra" }, loaded)
eq("rowActionAvailable: protected package has none", [R.rowActionAvailable(c("packages"), { protected: true }), R.rowActionAvailable(c("packages", "orphans"), { protected: true }), R.rowActionAvailable(c("packages"), {})], [false, false, true])
eq("rowActionAvailable: pacnew/agents ignore the protected flag", [R.rowActionAvailable(c("packages", "pacnew"), { protected: true }), R.rowActionAvailable(c("packages", "agents"), { protected: true })], [true, true])
eq("rowActionAvailable: startup only for enabled/disabled", ["enabled", "disabled", "masked", "static"].map(s => R.rowActionAvailable(c("startup"), { status: s })), [true, true, false, false])
eq("rowActionAvailable: cleanup needs a measured size > 0", [R.rowActionAvailable(c("cleanup"), { key: "pacman" }), R.rowActionAvailable(c("cleanup"), { key: "trash" }),
  R.rowActionAvailable({ tab: "cleanup", cleanupLoaded: false, cleanupStatus: status }, { key: "pacman" })], [true, false, false])
eq("runsWithoutConfirm: only re-enabling startup items", [R.runsWithoutConfirm(c("startup"), { status: "disabled" }), R.runsWithoutConfirm(c("startup"), { status: "enabled" }), R.runsWithoutConfirm(c("packages"), { status: "disabled" })], [true, false, false])
eq("rowAction packages", ["extra", "orphans", "pacnew", "agents"].map(f => R.rowAction(c("packages", f), { name: "codex", id: "codex-id", path: "/etc/x.pacnew" }).args),
  [["packages-remove", "codex"], ["packages-remove", "codex"], ["packages-pacnew-remove", "/etc/x.pacnew"], ["agents-remove", "codex-id"]])
eq("rowAction package message", R.rowAction(c("packages"), { name: "steam" }).message, "Snapshotting + removing steam…")
eq("rowAction agent message", R.rowAction(c("packages", "agents"), { name: "Codex", id: "codex" }).message, "Removing Codex (keeps sessions)…")
eq("rowAction launchers", [R.rowAction(c("launchers"), { name: "btop", kind: "tui" }).args, R.rowAction(c("launchers"), { name: "Chat", kind: "webapp" }).args], [["tui-remove", "btop"], ["webapps-remove", "Chat"]])
eq("rowAction startup", [
  R.rowAction(c("startup"), { name: "a", kind: "autostart", status: "enabled" }).args,
  R.rowAction(c("startup"), { name: "a", kind: "autostart", status: "disabled" }).args,
  R.rowAction(c("startup"), { name: "u", kind: "systemd", status: "enabled" }).args,
  R.rowAction(c("startup"), { name: "u", kind: "systemd", status: "disabled" }).args,
  R.rowAction(c("startup"), { name: "u", kind: "systemd", status: "static" })
], [["autostart-disable", "a"], ["autostart-enable", "a"], ["systemd-disable", "u"], ["systemd-enable", "u"], null])
eq("startupEnableAction message", R.startupEnableAction({ name: "nextcloud", kind: "autostart" }), { args: ["autostart-enable", "nextcloud"], message: "Enabling nextcloud…" })
eq("rowAction cleanup", R.rowAction(c("cleanup"), { key: "pacman" }), { args: ["cleanup-run", "pacman"], message: "Cleaning Pacman cache…" })
eq("rowAction cleanup with nothing to free", R.rowAction(c("cleanup"), { key: "trash" }), null)
// --- Rows: disk ----------------------------------------------------------------
const d = { tab: "disk" }
const snap = { config: "root", number: 12, keep: "", date: "2026-11-01 10:00:00", bytes: 3 * 1048576, description: "before update" }
const file = { path: "/home/u/Videos/b.mkv", name: "b.mkv", dir: "/home/u/Videos", bytes: 2 * 1073741824, mtime: 0 }
eq("disk chips", R.chipsForTab("disk").map(x => x.key), ["snapshots", "files", "huge", "leftovers", "build", "backups"])
eq("bigFileMin", [R.bigFileMin("files"), R.bigFileMin("huge"), R.bigFileMin("leftovers"), R.bigFileMin("build"), R.bigFileMin("x")], [100, 1024, 1, 50, 100])
eq("diskItems: no snapper, nothing", R.diskItems("snapshots", { snapperReady: false }), [])
eq("diskItems: snapper, not read yet: the read row", R.diskItems("snapshots", { snapperReady: true, snapshotsLoaded: false }).map(x => x.kind), ["load"])
eq("diskItems: read", R.diskItems("snapshots", { snapperReady: true, snapshotsLoaded: true, snapshots: [snap] }), [snap])
eq("diskItems: files", R.diskItems("huge", { bigFiles: [file] }), [file])
eq("disk rowKey", [R.rowKey("disk", "snapshots", snap), R.rowKey("disk", "files", file), R.rowKey("disk", "snapshots", R.SNAPSHOTS_LOAD_ROW)],
  ["disk:snapshot:root:12", "disk:file:/home/u/Videos/b.mkv", "disk:load"])
eq("snapshot texts", [R.snapshotTitle(snap), R.snapshotTitle(Object.assign({}, snap, { config: "home" })), R.snapshotSubtitle(snap), R.snapshotSubtitle(Object.assign({}, snap, { bytes: -1, description: "" }))],
  ["Snapshot 12", "Snapshot 12 · home", "2026-11-01 10:00:00 · 3.0 MiB · before update", "2026-11-01 10:00:00 · size unknown"])
eq("snapshot armed text", R.snapshotArmedText(snap), "Deletes snapshot 12 for good (needs password) — again to confirm")
eq("file subtitle", R.fileSubtitle(file), "2.00 GiB · changed unknown · ~/Videos")
eq("file armed text", R.fileArmedText(), "Moves it to Trash, restore it from there — again to confirm")
eq("disk: kept snapshots have no action", ["newest", "booted", "default", ""].map(k => R.rowActionAvailable(d, Object.assign({}, snap, { keep: k }))), [false, false, false, true])
eq("disk: snapshot 0 has no action", [R.rowActionAvailable(d, Object.assign({}, snap, { number: 0 })), R.rowAction(d, Object.assign({}, snap, { number: 0 }))], [false, null])
eq("disk: the read row runs without confirm, as no backend action", [R.runsWithoutConfirm(d, R.SNAPSHOTS_LOAD_ROW), R.runsWithoutConfirm(d, snap), R.rowAction(d, R.SNAPSHOTS_LOAD_ROW)], [true, false, null])
eq("disk rowAction snapshot", R.rowAction(d, snap), { args: ["snapshots-remove", "root", "12"], message: "Deleting snapshot 12…" })
eq("disk rowAction kept snapshot", R.rowAction(d, Object.assign({}, snap, { keep: "newest" })), null)
eq("disk rowAction file: Trash, never rm", R.rowAction(d, file), { args: ["bigfiles-trash", "/home/u/Videos/b.mkv"], message: "Moving b.mkv to Trash…" })
eq("keyHints: o on a file list", R.keyHints(false, true, true).map(h => h[0]), ["Tab", "h l", "j k", "Enter", "o", "Esc"])
eq("disk empty texts", [R.emptyText("disk", "snapshots").title, R.emptyText("disk", "huge").title], ["No snapper snapshots", "No files over 1 GiB"])
const uiTexts = R.chipsForTab("disk").map(x => x.label).concat([R.snapshotSubtitle(R.SNAPSHOTS_LOAD_ROW), R.emptyText("disk", "snapshots").subtitle, R.emptyText("disk", "files").subtitle, R.fileArmedText(), R.snapshotArmedText(snap)])
eq("disk texts end without a period", uiTexts.filter(s => /\.$/.test(s)), [])

// --- Rows: leftovers, build dirs, backups ----------------------------------------
const lefts = Model.parseLeftovers("1181116006\t1758000000\thigh\tSlack\t/home/u/.config/Slack\n3000000\t1764000000\tlow\t\t/home/u/.cache/mystery\n9000000\t1760000000\tmedium\t\t/home/u/.config/old\n")
const [slack, mystery] = [lefts[0], lefts[2]]
const build = Model.parseBuildDirs("21474836480\t1762000000\t/home/u/Work/vivi/target\n")[0]
const bak = Model.parseBackups("1024\t1753814289\tomarchy\t/home/u/.config/hypr/hyprland.lua.bak.1753814289\n")[0]
eq("diskItems: new lists", [R.diskItems("leftovers", { leftovers: lefts }).length, R.diskItems("build", { buildDirs: [build] }), R.diskItems("backups", { backups: [bak] }), R.diskItems("leftovers", {})],
  [3, [build], [bak], []])
eq("path filters show the o hint", ["files", "huge", "leftovers", "build", "backups", "snapshots"].map(R.isFileFilter), [true, true, true, true, true, false])
eq("disk rowKey per kind", [R.rowKey("disk", "", slack), R.rowKey("disk", "", build), R.rowKey("disk", "", bak)],
  ["disk:leftover:/home/u/.config/Slack", "disk:build:/home/u/Work/vivi/target", "disk:backup:/home/u/.config/hypr/hyprland.lua.bak.1753814289"])
eq("rowAction per kind: Trash or cargo clean, never rm", [R.rowAction(d, slack), R.rowAction(d, build), R.rowAction(d, bak)], [
  { args: ["leftovers-trash", "/home/u/.config/Slack"], message: "Moving Slack to Trash…" },
  { args: ["builddirs-clean", "/home/u/Work/vivi/target"], message: "Cleaning vivi/target…" },
  { args: ["backups-trash", "/home/u/.config/hypr/hyprland.lua.bak.1753814289"], message: "Moving hyprland.lua.bak.1753814289 to Trash…" }])
eq("every path row has an action and a confirm", [slack, mystery, build, bak].map(i => [R.rowActionAvailable(d, i), R.runsWithoutConfirm(d, i)]), [[true, false], [true, false], [true, false], [true, false]])
eq("openArgs per kind", [R.openArgs(slack), R.openArgs(build), R.openArgs(bak), R.openArgs(file), R.openArgs(snap)],
  [["leftovers-open", "/home/u/.config/Slack"], ["builddirs-open", "/home/u/Work/vivi/target"], ["backups-open", "/home/u/.config/hypr/hyprland.lua.bak.1753814289"], ["bigfiles-open", "/home/u/Videos/b.mkv"], null])
eq("openTarget: leftover itself, project, containing folder", [R.openTarget(slack), R.openTarget(build), R.openTarget(bak)], ["/home/u/.config/Slack", "/home/u/Work/vivi", "/home/u/.config/hypr"])
eq("path titles", [R.pathTitle(slack), R.pathTitle(build), R.pathTitle(bak)], ["Slack", "vivi/target", "hyprland.lua.bak.1753814289"])
eq("leftover subtitle", R.pathSubtitle(slack).replace(/changed \S+/, "changed D"), "1.10 GiB · changed D · ~/.config · Slack is not installed")
eq("unknown leftover subtitle", R.pathSubtitle(mystery).replace(/changed \S+/, "changed D"), "2.9 MiB · changed D · ~/.cache · no app found")
eq("build subtitle", R.pathSubtitle(build).replace(/built \S+/, "built D"), "20.00 GiB · built D · ~/Work/vivi")
eq("backup subtitles", [R.pathSubtitle(bak), R.pathSubtitle(Object.assign({}, bak, { backupKind: "plugin" })), R.pathSubtitle(Object.assign({}, bak, { backupKind: "bak" }))].map(t => t.replace(/saved \S+/, "saved D")),
  ["1.0 KiB · saved D · ~/.config/hypr · Omarchy backup", "1.0 KiB · saved D · ~/.config/hypr · removed plugin", "1.0 KiB · saved D · ~/.config/hypr · plain .bak, maybe not Omarchy's"])
eq("file subtitle unchanged for large files", R.pathSubtitle(file), R.fileSubtitle(file))
eq("badges: only guesses", [R.pathBadge(slack), R.pathBadge(lefts[1]), R.pathBadge(mystery), R.pathBadge(build), R.pathBadge(file)], ["", "check", "unsure", "", ""])
eq("action labels", [R.pathActionLabel(slack), R.pathActionLabel(build), R.pathActionLabel(bak), R.pathActionLabel(file)], ["Trash", "Clean", "Trash", "Trash"])
eq("armed texts", [R.pathArmedText(slack), R.pathArmedText(mystery), R.pathArmedText(build), R.pathArmedText(bak), R.pathArmedText(file)], [
  "Moves ~/.config/Slack to Trash, restore it from there — again to confirm",
  "No app found and used lately, check it first · moves it to Trash — again to confirm",
  "cargo clean in vivi (or moves target to Trash) — again to confirm",
  "Moves the backup to Trash, restore it from there — again to confirm",
  R.fileArmedText()])
eq("diskTotalMb: leftovers without low, all build and backups, none for files", [
  R.diskTotalMb("leftovers", lefts), R.diskTotalMb("build", [build]), R.diskTotalMb("files", [file]), R.diskTotalMb("snapshots", [snap])],
  [(1181116006 + 9000000) / 1048576, 20480, 0, 0])
eq("new disk empty texts", ["leftovers", "build", "backups"].map(f => R.emptyText("disk", f).title), ["No leftovers of removed apps", "No old Rust build folders", "No Omarchy backups"])
const newTexts = R.chipsForTab("disk").map(x => x.label).concat(["leftovers", "build", "backups"].map(f => R.emptyText("disk", f).subtitle),
  [slack, mystery, build, bak].map(R.pathSubtitle), [slack, mystery, build, bak].map(R.pathArmedText))
eq("new disk texts end without a period", newTexts.filter(t => /\.$/.test(t)), [])

eq("rowAction unknown tab", R.rowAction(c("nope"), { name: "x" }), null)

done()
