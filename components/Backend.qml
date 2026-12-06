pragma ComponentBehavior: Bound
import QtQuick
import Quickshell.Io
import "../Model.js" as Model

// Every list the panel shows, read from scripts/backend.sh, plus the one
// action process. Each list has its own loading flag; a reply only ever
// lands in the list it was asked for.
Item {
  id: root

  readonly property string backendPath: String(Qt.resolvedUrl("../scripts/backend.sh")).replace(/^file:\/\//, "")

  property var packages: []
  property bool packagesLoading: false
  property var orphans: []
  property bool orphansLoading: false
  property var pacnewFiles: []
  property bool pacnewLoading: false
  property var agents: []
  property bool agentsLoading: false
  property var webapps: []
  property bool webappsLoading: false
  property var tuis: []
  property bool tuisLoading: false
  property var autostartItems: []
  property bool autostartLoading: false
  property var systemdUnits: []
  property bool systemdLoading: false
  property var cleanupStatus: Model.parseCleanupStatus("")
  property bool cleanupLoading: false
  property bool cleanupLoaded: false
  // Disk: snapper set up (an unprivileged list-configs), its snapshots once
  // read (that asks for the password), and the large-file scan.
  property bool snapperReady: false
  property var snapshots: []
  property bool snapshotsLoaded: false
  property bool snapshotsLoading: false
  property var bigFiles: []
  property bool bigFilesLoading: false
  property int bigFilesMin: 0
  // Disk › Leftovers, Build dirs and Backups (all in $HOME, Trash only).
  property var leftovers: []
  property bool leftoversLoading: false
  property var buildDirs: []
  property bool buildDirsLoading: false
  property var backups: []
  property bool backupsLoading: false

  // Last "tidy: " line of the running/finished action (see Model.lastUserLine).
  readonly property string lastOut: actionProc.lastOut

  // stderr of the action (trimmed, non-empty), then its exit code. stdout may
  // still be arriving at exit: read lastOut later (Qt.callLater), not here.
  signal actionFailedWith(string text)
  signal actionExited(int exitCode)
  // snapshots-list failed or the password prompt was cancelled.
  signal snapshotsFailed()
  signal snapshotsRead(int count)

  function packagesFor(filter) {
    if (filter === "pacnew") return root.pacnewFiles
    if (filter === "agents") return root.agents
    if (filter === "orphans") return root.orphans
    return root.packages
  }

  function packagesLoadingFor(filter) {
    if (filter === "pacnew") return root.pacnewLoading
    if (filter === "agents") return root.agentsLoading
    if (filter === "orphans") return root.orphansLoading
    return root.packagesLoading
  }

  function launchersLoadingFor(filter) { return filter === "tuis" ? root.tuisLoading : root.webappsLoading }
  function startupLoadingFor(filter) { return filter === "services" ? root.systemdLoading : root.autostartLoading }

  function refreshPackages(filter) {
    if (filter === "pacnew") {
      root.pacnewLoading = true
      pacnewProc.running = true
    } else if (filter === "agents") {
      root.agentsLoading = true
      agentsProc.running = true
    } else if (filter === "orphans") {
      root.orphansLoading = true
      orphansProc.running = true
    } else {
      root.packagesLoading = true
      packagesProc.running = true
    }
  }

  function refreshLaunchers() {
    root.webappsLoading = true
    root.tuisLoading = true
    webappsProc.running = true
    tuisProc.running = true
  }

  function refreshStartup() {
    root.autostartLoading = true
    root.systemdLoading = true
    autostartProc.running = true
    systemdProc.running = true
  }

  function refreshCleanup() {
    root.cleanupLoading = true
    cleanupProc.running = true
  }

  function diskLoadingFor(filter) {
    if (filter === "snapshots") return root.snapshotsLoading
    if (filter === "leftovers") return root.leftoversLoading
    if (filter === "build") return root.buildDirsLoading
    if (filter === "backups") return root.backupsLoading
    return root.bigFilesLoading
  }

  // Snapshots: only the config check; the list stays as read until asked
  // again (each read asks for the password). Files: scan $HOME again.
  function refreshDisk(filter, minMib) {
    if (filter === "snapshots") {
      snapConfigsProc.running = true
      return
    }
    if (filter === "leftovers") {
      root.leftoversLoading = true
      leftoversProc.command = ["bash", root.backendPath, "leftovers-list", String(minMib)]
      leftoversProc.running = true
      return
    }
    if (filter === "build") {
      root.buildDirsLoading = true
      buildDirsProc.command = ["bash", root.backendPath, "builddirs-list", String(minMib)]
      buildDirsProc.running = true
      return
    }
    if (filter === "backups") {
      root.backupsLoading = true
      backupsProc.running = true
      return
    }
    if (root.bigFilesMin !== minMib) root.bigFiles = []
    root.bigFilesMin = minMib
    root.bigFilesLoading = true
    bigFilesProc.command = ["bash", root.backendPath, "bigfiles-list", String(minMib)]
    bigFilesProc.running = true
  }

  function loadSnapshots() {
    if (snapshotsProc.running) return
    root.snapshotsLoading = true
    snapshotsProc.running = true
  }

  // After a delete: drop the row instead of reading again (another password).
  function dropSnapshot(config, number) {
    root.snapshots = root.snapshots.filter(function(s) { return !(s.config === config && s.number === number) })
  }

  // args: Rows.openArgs(item), e.g. ["leftovers-open", path].
  function openFolder(args) {
    if (!args) return
    openProc.command = ["bash", root.backendPath].concat(args)
    openProc.running = true
  }

  function run(args) {
    actionProc.lastOut = ""
    actionProc.command = ["bash", root.backendPath].concat(args)
    actionProc.running = true
  }

  // pacman -Ql per package is slow; if a run is in flight, queue the new
  // request and start it when the old one exits (no stale overwrite: the
  // result is merged by name into whichever list it was asked for).
  function requestPackagesLastUsed(rows, target) {
    if (!rows || rows.length === 0) return
    var names = []
    for (var i = 0; i < rows.length; i++) names.push(rows[i].name)
    var req = { target: target, command: ["bash", root.backendPath, "packages-last-used"].concat(names) }
    if (lastUsedProc.running) {
      lastUsedProc.pending = req
      return
    }
    lastUsedProc.target = req.target
    lastUsedProc.command = req.command
    lastUsedProc.running = true
  }

  ListProcess {
    id: packagesProc
    backendPath: root.backendPath
    verb: "packages-list"
    onFinished: function(text) {
      root.packages = Model.parsePackages(text)
      root.packagesLoading = false
      root.requestPackagesLastUsed(root.packages, "extra")
    }
  }

  ListProcess {
    id: orphansProc
    backendPath: root.backendPath
    verb: "packages-orphans"
    onFinished: function(text) {
      root.orphans = Model.parsePackages(text)
      root.orphansLoading = false
      root.requestPackagesLastUsed(root.orphans, "orphans")
    }
  }

  Process {
    id: lastUsedProc
    property string target: "extra"
    property var pending: null
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var map = Model.parseLastUsed(text)
        if (lastUsedProc.target === "orphans") root.orphans = Model.withLastUsed(root.orphans, map)
        else root.packages = Model.withLastUsed(root.packages, map)
      }
    }
    onExited: {
      var next = lastUsedProc.pending
      if (!next) return
      lastUsedProc.pending = null
      Qt.callLater(function() {
        lastUsedProc.target = next.target
        lastUsedProc.command = next.command
        lastUsedProc.running = true
      })
    }
  }

  ListProcess {
    id: pacnewProc
    backendPath: root.backendPath
    verb: "packages-pacnew"
    onFinished: function(text) {
      root.pacnewFiles = Model.parsePacnewFiles(text)
      root.pacnewLoading = false
    }
  }

  ListProcess {
    id: agentsProc
    backendPath: root.backendPath
    verb: "agents-list"
    onFinished: function(text) {
      root.agents = Model.parseAgents(text)
      root.agentsLoading = false
    }
  }

  ListProcess {
    id: webappsProc
    backendPath: root.backendPath
    verb: "webapps-list"
    onFinished: function(text) {
      root.webapps = Model.parseNameList(text)
      root.webappsLoading = false
    }
  }

  ListProcess {
    id: tuisProc
    backendPath: root.backendPath
    verb: "tui-list"
    onFinished: function(text) {
      root.tuis = Model.parseNameList(text)
      root.tuisLoading = false
    }
  }

  ListProcess {
    id: autostartProc
    backendPath: root.backendPath
    verb: "autostart-list"
    onFinished: function(text) {
      root.autostartItems = Model.parseAutostart(text)
      root.autostartLoading = false
    }
  }

  ListProcess {
    id: systemdProc
    backendPath: root.backendPath
    verb: "systemd-list"
    onFinished: function(text) {
      root.systemdUnits = Model.parseSystemdUnits(text)
      root.systemdLoading = false
    }
  }

  ListProcess {
    id: cleanupProc
    backendPath: root.backendPath
    verb: "cleanup-status"
    onFinished: function(text) {
      root.cleanupStatus = Model.parseCleanupStatus(text)
      root.cleanupLoading = false
      root.cleanupLoaded = true
    }
  }

  ListProcess {
    id: snapConfigsProc
    backendPath: root.backendPath
    verb: "snapshots-configs"
    onFinished: function(text) {
      root.snapperReady = String(text || "").trim() !== ""
      if (!root.snapperReady) {
        root.snapshots = []
        root.snapshotsLoaded = false
      }
    }
  }

  // Not a ListProcess: a cancelled password prompt must not look like "no
  // snapshots", so the exit code decides whether the list counts as read.
  Process {
    id: snapshotsProc
    property string out: ""
    command: ["bash", root.backendPath, "snapshots-list"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: snapshotsProc.out = text
    }
    onExited: function(exitCode) {
      Qt.callLater(function() {
        if (exitCode === 0) {
          root.snapshots = Model.parseSnapshots(snapshotsProc.out)
          root.snapshotsLoaded = true
          root.snapshotsRead(root.snapshots.length)
        } else {
          root.snapshotsFailed()
        }
        root.snapshotsLoading = false
      })
    }
  }

  Process {
    id: bigFilesProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        root.bigFiles = Model.parseBigFiles(text)
        root.bigFilesLoading = false
      }
    }
  }

  Process {
    id: leftoversProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        root.leftovers = Model.parseLeftovers(text)
        root.leftoversLoading = false
      }
    }
  }

  Process {
    id: buildDirsProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        root.buildDirs = Model.parseBuildDirs(text)
        root.buildDirsLoading = false
      }
    }
  }

  ListProcess {
    id: backupsProc
    backendPath: root.backendPath
    verb: "backups-list"
    onFinished: function(text) {
      root.backups = Model.parseBackups(text)
      root.backupsLoading = false
    }
  }

  Process { id: openProc }

  Process {
    id: actionProc
    property string lastOut: ""
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: actionProc.lastOut = Model.lastUserLine(text)
    }
    stderr: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var err = String(text || "").trim()
        if (err !== "") root.actionFailedWith(err)
      }
    }
    onExited: function(exitCode) { root.actionExited(exitCode) }
  }
}
