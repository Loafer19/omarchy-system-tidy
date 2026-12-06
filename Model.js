.pragma library

function parseTsvRows(text, fieldNames) {
  var lines = String(text || "").split("\n")
  var rows = []
  for (var i = 0; i < lines.length; i++) {
    var line = lines[i]
    if (line.trim() === "") continue
    var parts = line.split("\t")
    var row = {}
    for (var f = 0; f < fieldNames.length; f++) row[fieldNames[f]] = parts[f] !== undefined ? parts[f] : ""
    rows.push(row)
  }
  return rows
}

// Must match PROTECTED_RE in scripts/backend.sh (the backend is the
// authority; this only keeps the UI honest if an old backend omits column 5).
var PROTECTED_RE = /^(omarchy|omarchy-.+|omasnap|base|base-devel|filesystem|glibc|bash|coreutils|systemd|systemd-.+|dbus|dbus-.+|pacman|pacman-contrib|archlinux-keyring|expac|sudo|polkit|linux|linux-(lts|zen|hardened|rt)|linux(-lts|-zen|-hardened|-rt)?-headers|linux-firmware(-.+)?|.+-ucode|.+-dkms|dkms|mkinitcpio|mkinitcpio-.+|dracut|limine|limine-.+|grub|efibootmgr|snapper|snap-pac|btrfs-progs|cryptsetup|lvm2|plymouth|nvidia|nvidia-.+|lib32-nvidia-utils|mesa|lib32-mesa|vulkan-.+|hyprland|uwsm|quickshell|networkmanager|iwd|wpa_supplicant|greetd|sddm|pipewire|wireplumber|owe)$/

function isProtectedPackage(name) {
  return PROTECTED_RE.test(String(name || ""))
}

function parsePackages(text) {
  var rows = parseTsvRows(text, ["name", "sizeMb", "date", "lastUsed", "protected"])
  for (var i = 0; i < rows.length; i++) rows[i].protected = rows[i].protected === "protected" || isProtectedPackage(rows[i].name)
  // Removable first (largest first), protected system packages at the bottom.
  rows.sort(function(a, b) {
    if (a.protected !== b.protected) return a.protected ? 1 : -1
    return parseFloat(b.sizeMb) - parseFloat(a.sizeMb)
  })
  return rows
}

function sortByName(rows) {
  rows.sort(function(a, b) { return String(a.name).localeCompare(String(b.name)) })
  return rows
}

function parseNameList(text) {
  return sortByName(String(text || "").split("\n").filter(function(l) { return l.trim() !== "" }).map(function(name) {
    return { name: name }
  }))
}

function parseAutostart(text) {
  return sortByName(parseTsvRows(text, ["name", "status", "source", "origin"]))
}

// Extra warning for autostart entries other things quietly depend on.
function autostartWarning(name) {
  var n = String(name || "")
  if (/gnome-keyring|kwallet|keepassxc/.test(n)) return "apps may stop finding saved passwords"
  if (/at-spi/.test(n)) return "screen readers and some apps' accessibility break"
  if (/polkit|xdg-desktop-portal/.test(n)) return "password prompts or file pickers may stop working"
  if (/fcitx|ibus/.test(n)) return "your input method won't start"
  return ""
}

function parseSystemdUnits(text) {
  return sortByName(parseTsvRows(text, ["name", "status", "type"]))
}

function parsePacnewFiles(text) {
  var rows = parseTsvRows(text, ["name", "bytes", "path"])
  rows.sort(function(a, b) { return parseFloat(b.bytes) - parseFloat(a.bytes) })
  return rows
}

function parseAgents(text) {
  var rows = parseTsvRows(text, ["id", "name", "sizeMb", "detail"])
  rows.sort(function(a, b) { return parseFloat(b.sizeMb) - parseFloat(a.sizeMb) })
  return rows
}

// Dev tool caches, one Cleanup row each (dev-KEY in cleanup-status).
var DEV_CACHE_KEYS = ["pip", "npm", "cargo", "go", "bun", "yarn", "pnpm", "nuget", "devtools-mcp"]

function parseCleanupStatus(text) {
  var rows = parseTsvRows(text, ["key", "mb"])
  var result = { pacman: 0, coredump: 0, trash: 0, docker: 0, browser: 0, aur: 0, agents: 0, mise: 0, journal: 0, agentsRunning: "", pacmanTotal: 0, journalTotal: 0, devOrphans: "", misePrunable: "", devPaths: {}, devSkipped: {} }
  for (var d = 0; d < DEV_CACHE_KEYS.length; d++) result["dev-" + DEV_CACHE_KEYS[d]] = 0
  for (var i = 0; i < rows.length; i++) {
    var pathKey = /^dev-(path|skipped)-(.+)$/.exec(rows[i].key)
    if (pathKey) {
      // dev-path-KEY: a folder the row would touch; dev-skipped-KEY: one it refuses
      var into = pathKey[1] === "path" ? result.devPaths : result.devSkipped
      if (!into[pathKey[2]]) into[pathKey[2]] = []
      if (String(rows[i].mb).charAt(0) === "/") into[pathKey[2]].push(rows[i].mb)
    } else if (rows[i].key === "journal-total") result.journalTotal = parseFloat(rows[i].mb) || 0
    else if (rows[i].key === "dev-orphans") result.devOrphans = String(rows[i].mb || "").trim()
    else if (rows[i].key === "mise-prunable") result.misePrunable = String(rows[i].mb || "").trim()
    else if (rows[i].key === "pacman-total") result.pacmanTotal = parseFloat(rows[i].mb) || 0
    else if (rows[i].key === "agents-running") result.agentsRunning = String(rows[i].mb || "").trim()
    else if (result.hasOwnProperty(rows[i].key)) result[rows[i].key] = parseFloat(rows[i].mb) || 0
  }
  return result
}

function parseLastUsed(text) {
  var rows = parseTsvRows(text, ["name", "lastUsed"])
  var map = {}
  for (var i = 0; i < rows.length; i++) map[rows[i].name] = rows[i].lastUsed
  return map
}

function withLastUsed(packages, lastUsedMap) {
  var out = []
  for (var i = 0; i < packages.length; i++) {
    var p = packages[i]
    out.push({
      name: p.name,
      sizeMb: p.sizeMb,
      date: p.date,
      lastUsed: lastUsedMap[p.name] !== undefined ? lastUsedMap[p.name] : (p.lastUsed || ""),
      protected: !!p.protected
    })
  }
  return out
}

// snapshots-list: newest first, per config.
function parseSnapshots(text) {
  var rows = parseTsvRows(text, ["config", "number", "date", "bytes", "keep", "description"]).filter(function(r) {
    return /^[0-9]+$/.test(r.number)
  }).map(function(r) {
    return { config: r.config, number: parseInt(r.number, 10), date: r.date, bytes: parseFloat(r.bytes), keep: r.keep, description: r.description }
  })
  rows.sort(function(a, b) { return a.config === b.config ? b.number - a.number : (a.config < b.config ? -1 : 1) })
  return rows
}

// bigfiles-list: biggest first.
function parseBigFiles(text) {
  var rows = parseTsvRows(text, ["bytes", "mtime", "path"]).filter(function(r) { return r.path.charAt(0) === "/" }).map(function(r) {
    var slash = r.path.lastIndexOf("/")
    return { bytes: parseFloat(r.bytes) || 0, mtime: parseInt(r.mtime, 10) || 0, path: r.path, name: r.path.slice(slash + 1), dir: r.path.slice(0, slash) || "/" }
  })
  rows.sort(function(a, b) { return b.bytes - a.bytes })
  return rows
}

function splitPath(path) {
  var slash = path.lastIndexOf("/")
  return { name: path.slice(slash + 1), dir: path.slice(0, slash) || "/" }
}

function pathRows(text, fields, kind) {
  return parseTsvRows(text, fields).filter(function(r) { return r.path.charAt(0) === "/" }).map(function(r) {
    var parts = splitPath(r.path)
    var row = { kind: kind, bytes: parseFloat(r.bytes) || 0, mtime: parseInt(r.mtime, 10) || 0, path: r.path, name: parts.name, dir: parts.dir }
    for (var f = 0; f < fields.length; f++) if (row[fields[f]] === undefined) row[fields[f]] = r[fields[f]]
    return row
  })
}

// leftovers-list: biggest first. confidence is high, medium or low.
function parseLeftovers(text) {
  var rows = pathRows(text, ["bytes", "mtime", "confidence", "app", "path"], "leftover").map(function(r) {
    if (r.confidence !== "high" && r.confidence !== "medium") r.confidence = "low"
    return r
  })
  rows.sort(function(a, b) { return b.bytes - a.bytes })
  return rows
}

// builddirs-list: biggest first; name is "project/target", dir the project.
function parseBuildDirs(text) {
  var rows = pathRows(text, ["bytes", "mtime", "path"], "build").map(function(r) {
    var project = splitPath(r.dir)
    r.name = project.name + "/target"
    r.project = project.name
    return r
  })
  rows.sort(function(a, b) { return b.bytes - a.bytes })
  return rows
}

// backups-list: newest first. backupKind is omarchy, plugin or bak.
function parseBackups(text) {
  var rows = pathRows(text, ["bytes", "mtime", "backupKind", "path"], "backup").map(function(r) {
    if (r.backupKind !== "omarchy" && r.backupKind !== "plugin") r.backupKind = "bak"
    return r
  })
  rows.sort(function(a, b) { return b.mtime - a.mtime })
  return rows
}

// "2026-11-30" (local time) for a time in seconds.
function formatDay(seconds) {
  var d = new Date(seconds * 1000)
  if (!seconds || isNaN(d.getTime())) return "unknown"
  function two(n) { return n < 10 ? "0" + n : String(n) }
  return d.getFullYear() + "-" + two(d.getMonth() + 1) + "-" + two(d.getDate())
}

// /home/<user>/… -> ~/…
function homePath(path) {
  return String(path || "").replace(/^\/home\/[^\/]+/, "~")
}

function formatMib(mb) {
  var n = parseFloat(mb)
  if (isNaN(n)) return "0 MiB"
  if (n >= 1024) return (n / 1024).toFixed(2) + " GiB"
  return n.toFixed(1) + " MiB"
}

function formatBytes(bytes) {
  var n = parseFloat(bytes)
  if (isNaN(n)) return "0 B"
  if (n >= 1024 * 1024) return (n / (1024 * 1024)).toFixed(2) + " MiB"
  if (n >= 1024) return (n / 1024).toFixed(1) + " KiB"
  return n.toFixed(0) + " B"
}

// Only lines the backend tags with "tidy: " are meant for the user; the last
// one (without the tag) is shown after an action, "" if there is none.
function lastUserLine(text) {
  var lines = String(text || "").split("\n").filter(function(l) { return l.indexOf("tidy: ") === 0 })
  return lines.length > 0 ? lines[lines.length - 1].slice(6) : ""
}
