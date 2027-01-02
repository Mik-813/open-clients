import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.Commons
import "../lib/Popup.js" as Popup

// Base of the popups beside the sidebar: a card in its own layer surface, so
// it can take keyboard focus. Children are laid out in a column. Escape, a
// press on the sidebar and a click outside the taskbar close it.
PanelWindow {
  id: root

  required property var dockWindow
  // Space the dock covers without reserving it (overlay mode).
  property real dockInset: 0
  // Distance of the dock from the screen edges (overlay mode).
  property real dockGap: 0
  property color background: Color.bar.background
  property real cardWidth: Style.space(220)
  property alias spacing: column.spacing
  // Vertical position to open at, in dock coordinates.
  property real rowTop: 0
  property bool open: false
  // Gets the keyboard when the popup opens.
  property Item initialFocus: null
  default property alias content: column.data
  // Enter was pressed and nothing in the popup used it.
  signal submitted()

  function close() { open = false }

  readonly property bool shown: member.shown
  onShownChanged: if (shown) focusTimer.restart()
  onOpenChanged: if (open && shown) focusTimer.restart()

  readonly property Timer focusTimer: Timer {
    interval: 30
    onTriggered: if (root.initialFocus) root.initialFocus.forceActiveFocus()
  }

  readonly property TaskbarMember member: TaskbarMember {
    window: root
    open: root.open
    onDismissed: root.close()
  }

  visible: shown && Boolean(dockWindow && dockWindow.screen)
  screen: dockWindow ? dockWindow.screen : null
  anchors { right: true; top: true }
  margins.right: dockInset + Style.space(8)
  margins.top: Popup.top(rowTop, implicitHeight, dockWindow ? dockWindow.height : 0, Style.space(8), dockGap)
  implicitWidth: cardWidth
  implicitHeight: column.implicitHeight + Style.space(24)
  color: "transparent"
  exclusionMode: ExclusionMode.Normal
  exclusiveZone: 0
  WlrLayershell.namespace: "mik-open-clients-popup"
  WlrLayershell.layer: WlrLayer.Overlay
  // Never Exclusive, not even briefly: Hyprland drops the focus grab when a
  // layer turns Exclusive, which closes the popup. The grab brings the keyboard.
  WlrLayershell.keyboardFocus: shown ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None

  Rectangle {
    anchors.fill: parent
    radius: Style.cornerRadius
    color: root.background
    border.width: 1
    border.color: Util.alpha(Color.accent, Style.normalBorderAlpha)

    FocusScope {
      anchors.fill: parent
      focus: true
      Keys.onEscapePressed: root.close()
      Keys.onReturnPressed: root.submitted()
      Keys.onEnterPressed: root.submitted()

      Column {
        id: column
        anchors { left: parent.left; right: parent.right; top: parent.top; margins: Style.space(12) }
        spacing: Style.space(8)
      }
    }
  }
}
