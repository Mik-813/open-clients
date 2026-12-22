import QtQuick
import Quickshell
import qs.Commons

// Bottom dock of the sidebar: the clock. Spaces live in SpacesBar.qml (top)
// and the tray in TraySlot.qml (end of the slot list).
Column {
  id: root

  readonly property color accent: Color.accent
  readonly property color text: Color.bar.text
  property color background: Color.bar.background
  property bool altClock: false
  property bool animate: true
  signal settingsRequested()

  spacing: Style.space(8)
  topPadding: Style.space(8)
  bottomPadding: Style.space(10)

  // ---- clock -------------------------------------------------------------
  SystemClock { id: clock; precision: root.altClock ? SystemClock.Minutes : SystemClock.Seconds }

  Item {
    width: parent.width
    height: clockColumn.implicitHeight

    Column {
      id: clockColumn
      anchors.horizontalCenter: parent.horizontalCenter
      spacing: Style.space(4)

      Text {
        anchors.horizontalCenter: parent.horizontalCenter
        text: Qt.formatDateTime(clock.date, "HH:mm")
        color: root.text
        font.family: Style.font.family
        font.pixelSize: Style.font.display
        font.weight: Font.DemiBold
      }
      Text {
        anchors.horizontalCenter: parent.horizontalCenter
        text: root.altClock
          ? Qt.formatDateTime(clock.date, "d MMMM yyyy")
          : Qt.formatDateTime(clock.date, "dddd, d MMM")
        color: root.accent
        font.family: Style.font.family
        font.pixelSize: Style.font.bodySmall
      }
    }
    MouseArea {
      anchors.fill: clockColumn
      cursorShape: Qt.PointingHandCursor
      onClicked: root.altClock = !root.altClock
    }

    Text {
      anchors { right: parent.right; rightMargin: Style.space(12); verticalCenter: parent.verticalCenter }
      text: "󰒓"
      color: root.text
      opacity: gearMouse.containsMouse ? 1 : 0.6
      font.family: Style.font.family
      font.pixelSize: Style.font.title
      MouseArea {
        id: gearMouse
        anchors.fill: parent
        anchors.margins: -Style.space(8)
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: root.settingsRequested()
      }
    }
  }
}
