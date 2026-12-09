import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Services.SystemTray
import Quickshell.Widgets
import qs.Commons

// Bottom dock of the sidebar: workspaces, tray, keyboard layout and clock.
// These are the bar widgets that need no trusted shell services, so they work
// natively here; everything else stays on the Omarchy bar.
Column {
  id: root

  readonly property color accent: Color.accent
  readonly property color text: Color.bar.text
  property bool altClock: false

  spacing: Style.space(8)
  topPadding: Style.space(8)
  bottomPadding: Style.space(10)

  function workspaceIds() {
    var ids = [1, 2, 3, 4, 5]
    var values = Hyprland.workspaces.values
    for (var i = 0; i < values.length; i++) {
      var id = values[i].id
      if (id > 0 && id <= 10 && ids.indexOf(id) === -1) ids.push(id)
    }
    ids.sort(function(a, b) { return a - b })
    return ids
  }

  function workspaceById(id) {
    var values = Hyprland.workspaces.values
    for (var i = 0; i < values.length; i++) if (values[i].id === id) return values[i]
    return null
  }

  function focusWorkspace(id) {
    Quickshell.execDetached(["hyprctl", "dispatch", "hl.dsp.focus({ workspace = \"" + id + "\" })"])
  }

  // ---- keyboard layout ---------------------------------------------------
  property var layouts: []
  property int layoutIndex: 0
  property string typedKeyboard: ""
  property string keyboardName: ""
  readonly property string layoutLabel: layouts.length > layoutIndex ? String(layouts[layoutIndex]).toUpperCase() : ""

  function isTypedKeyboard(name) {
    name = String(name || "")
    return name !== "" && !/(power|sleep|button|consumer-control|system-control|video-bus|virtual)/.test(name)
  }

  function readKeyboards(raw) {
    var keyboards
    try { keyboards = JSON.parse(raw).keyboards || [] } catch (e) { return }
    var pick = null
    for (var i = 0; i < keyboards.length; i++)
      if (keyboards[i].name === root.typedKeyboard) pick = keyboards[i]
    for (var j = 0; !pick && j < keyboards.length; j++)
      if (root.isTypedKeyboard(keyboards[j].name)) pick = keyboards[j]
    if (!pick && keyboards.length) pick = keyboards[0]
    if (!pick) return
    root.keyboardName = String(pick.name || "")
    root.layouts = String(pick.layout || "").split(",").filter(function(s) { return s !== "" })
    root.layoutIndex = Math.max(0, Number(pick.active_layout_index) || 0)
  }

  function refreshLayout() { if (!devicesProc.running) devicesProc.running = true }

  Process {
    id: devicesProc
    command: ["hyprctl", "-j", "devices"]
    stdout: StdioCollector { waitForEnd: true; onStreamFinished: root.readKeyboards(text) }
  }
  Timer { id: layoutRefresh; interval: 120; onTriggered: root.refreshLayout() }
  Connections {
    target: Hyprland
    function onRawEvent(event) {
      if (String(event && event.name) !== "activelayout") return
      var kb = String(event.data || "").split(",")[0]
      if (root.isTypedKeyboard(kb)) root.typedKeyboard = kb
      layoutRefresh.restart()
    }
  }
  Component.onCompleted: refreshLayout()

  // ---- separator ---------------------------------------------------------
  Rectangle {
    anchors.horizontalCenter: parent.horizontalCenter
    width: parent.width - Style.space(24)
    height: 1
    color: Qt.rgba(root.text.r, root.text.g, root.text.b, 0.10)
  }

  // ---- workspaces --------------------------------------------------------
  Row {
    anchors.horizontalCenter: parent.horizontalCenter
    spacing: Style.space(6)

    Repeater {
      model: root.workspaceIds()

      Item {
        id: ws
        required property int modelData
        readonly property var workspace: root.workspaceById(modelData)
        readonly property bool occupied: workspace !== null && workspace.toplevels.values.length > 0
        readonly property bool focused: Hyprland.focusedWorkspace !== null && Hyprland.focusedWorkspace.id === modelData
        width: Style.space(26)
        height: Style.space(26)

        Rectangle {
          anchors.centerIn: parent
          width: ws.focused ? parent.width : Style.space(22)
          height: width
          radius: width / 2
          color: ws.focused ? root.accent
            : Qt.rgba(root.accent.r, root.accent.g, root.accent.b, wsMouse.containsMouse ? 0.22 : (ws.occupied ? 0.12 : 0))
          border.width: ws.focused ? 0 : 1
          border.color: Qt.rgba(root.accent.r, root.accent.g, root.accent.b, ws.occupied ? 0.55 : 0.22)
          Behavior on width { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
          Behavior on color { ColorAnimation { duration: 160 } }
        }
        Text {
          anchors.centerIn: parent
          text: String(ws.modelData)
          color: ws.focused ? Color.bar.background : (ws.occupied ? root.text : Qt.rgba(root.text.r, root.text.g, root.text.b, 0.5))
          font.family: Style.font.family
          font.pixelSize: Style.font.bodySmall
          font.weight: ws.focused ? Font.Bold : Font.Normal
        }
        MouseArea {
          id: wsMouse
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: root.focusWorkspace(ws.modelData)
        }
      }
    }
  }

  // ---- tray --------------------------------------------------------------
  Flow {
    anchors.horizontalCenter: parent.horizontalCenter
    width: Math.min(parent.width - Style.space(16), implicitWidth)
    visible: trayRepeater.count > 0
    spacing: Style.space(2)

    Repeater {
      id: trayRepeater
      model: SystemTray.items

      Item {
        id: trayItem
        required property var modelData
        width: Style.space(28)
        height: Style.space(28)

        Rectangle {
          anchors.fill: parent
          radius: Style.space(7)
          color: Qt.rgba(root.accent.r, root.accent.g, root.accent.b, trayMouse.containsMouse ? 0.16 : 0)
          Behavior on color { ColorAnimation { duration: 120 } }
        }
        IconImage {
          anchors.centerIn: parent
          implicitSize: Style.space(17)
          source: String(trayItem.modelData.icon || "")
          asynchronous: true
        }
        MouseArea {
          id: trayMouse
          anchors.fill: parent
          hoverEnabled: true
          acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
          cursorShape: Qt.PointingHandCursor
          onClicked: function(mouse) {
            var item = trayItem.modelData
            if (mouse.button === Qt.MiddleButton) { item.secondaryActivate(); return }
            if (mouse.button === Qt.RightButton || item.onlyMenu) {
              if (item.hasMenu) {
                var p = trayItem.QsWindow.contentItem.mapFromItem(trayItem, mouse.x, mouse.y)
                item.display(trayItem.QsWindow.window, p.x, p.y)
              }
              return
            }
            item.activate()
          }
          onWheel: function(wheel) {
            trayItem.modelData.scroll(wheel.angleDelta.y || wheel.angleDelta.x, wheel.angleDelta.x !== 0 && wheel.angleDelta.y === 0)
          }
        }
      }
    }
  }

  // ---- clock + keyboard layout ------------------------------------------
  SystemClock { id: clock; precision: root.altClock ? SystemClock.Minutes : SystemClock.Seconds }

  Item {
    width: parent.width
    height: clockColumn.implicitHeight

    Column {
      id: clockColumn
      anchors.horizontalCenter: parent.horizontalCenter
      spacing: 0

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

    Rectangle {
      id: layoutPill
      visible: root.layouts.length > 1
      anchors { right: parent.right; rightMargin: Style.space(12); verticalCenter: parent.verticalCenter }
      width: layoutText.implicitWidth + Style.space(14)
      height: Style.space(22)
      radius: height / 2
      color: Qt.rgba(root.accent.r, root.accent.g, root.accent.b, layoutMouse.containsMouse ? 0.26 : 0.14)
      Behavior on color { ColorAnimation { duration: 120 } }
      Text {
        id: layoutText
        anchors.centerIn: parent
        text: root.layoutLabel
        color: root.accent
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
        font.weight: Font.Bold
      }
      MouseArea {
        id: layoutMouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: {
          if (root.keyboardName) Quickshell.execDetached(["hyprctl", "switchxkblayout", root.keyboardName, "next"])
          layoutRefresh.restart()
        }
      }
    }
  }
}
