pragma ComponentBehavior: Bound
import QtQuick
import "../Rows.js" as Rows
import "../vendor/yoyo-ui"

// Disk: snapper snapshots (read on request, since that needs the password;
// the newest, booted and default ones show a badge and no button) and
// large files in $HOME (Trash moves them to the Trash; a click on the row
// or o opens their folder).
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
    controller: tab.controller
    cursorIndex: tab.cursorRow
    busy: tab.busy
    title: row.isFile ? row.modelData.name : Rows.snapshotTitle(row.modelData)
    subtitle: row.isFile ? Rows.fileSubtitle(row.modelData) : Rows.snapshotSubtitle(row.modelData)
    actionLabel: row.isLoad ? "Read" : (row.isFile ? "Trash" : "Delete")
    actionVisible: row.kept === ""
    badge: row.kept
    danger: !row.isLoad
    confirmKey: Rows.rowKey("disk", tab.filter, row.modelData)
    armedText: row.isFile ? Rows.fileArmedText() : (row.isLoad ? "" : Rows.snapshotArmedText(row.modelData))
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
