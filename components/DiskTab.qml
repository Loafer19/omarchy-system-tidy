pragma ComponentBehavior: Bound
import QtQuick
import "../Rows.js" as Rows
import "../vendor/yoyo-ui"

// Disk: snapper snapshots (read on request, since that needs the password;
// the newest, booted and default ones show a badge and no button) and
// large files, leftovers of removed apps, old Rust build folders and
// Omarchy backups in $HOME (Trash moves them to the Trash, Clean runs cargo
// clean; a click on the row or o opens their folder). Leftovers that are
// only a guess carry a badge.
TidyTab {
  id: tab

  readonly property var empty: Rows.emptyText("disk", tab.filter)
  readonly property bool files: Rows.isFileFilter(tab.filter)

  signal folderRequested(int index, var item)

  chips: Rows.chipsForTab("disk")
  emptyText: tab.empty.title
  emptySubtitle: tab.empty.subtitle

  delegate: TidyRow {
    id: row
    readonly property bool isLoad: row.modelData.kind === "load"
    readonly property bool isFile: !!row.modelData.path
    readonly property string kept: !row.isLoad && !row.isFile ? String(row.modelData.keep || "") : ""
    readonly property string guess: row.isFile ? Rows.pathBadge(row.modelData) : ""
    controller: tab.controller
    cursorIndex: tab.cursorRow
    busy: tab.busy
    title: row.isFile ? Rows.pathTitle(row.modelData) : Rows.snapshotTitle(row.modelData)
    subtitle: row.isFile ? Rows.pathSubtitle(row.modelData) : Rows.snapshotSubtitle(row.modelData)
    actionLabel: row.isLoad ? "Read" : (row.isFile ? Rows.pathActionLabel(row.modelData) : "Delete")
    actionVisible: row.kept === ""
    badge: row.kept !== "" ? row.kept : row.guess
    badgeVariant: row.guess !== "" ? "warn" : "normal"
    danger: !row.isLoad
    confirmKey: Rows.rowKey("disk", tab.filter, row.modelData)
    armedText: row.isFile ? Rows.pathArmedText(row.modelData) : (row.isLoad ? "" : Rows.snapshotArmedText(row.modelData))
    onHoveredRow: function(index) { tab.rowHovered(index) }
    onActionRequested: function(index, item) { tab.rowActivated(index, item) }

    // Files: the text part of the row opens the folder.
    MouseArea {
      visible: row.isFile
      anchors.left: parent.left
      anchors.top: parent.top
      anchors.bottom: parent.bottom
      width: parent.width - row.actionWidth - Theme.edge * 3
      z: 3
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onContainsMouseChanged: if (containsMouse) tab.rowHovered(row.index)
      onClicked: tab.folderRequested(row.index, row.modelData)
    }
  }
}
