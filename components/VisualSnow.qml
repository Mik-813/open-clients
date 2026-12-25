import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "../lib/SnowState.js" as SnowState

// Animated static noise ("visual snow"), drawn by Hyprland's screen shader so
// that screenshots and screen shares don't contain it (layouts/visual-snow.lua).
// The invisible 1x1 surfaces here switch the shader on while they exist, and
// make otherwise idle monitors repaint at the chosen rate.
Scope {
  id: root

  property bool enabled: true
  property var settings: ({})

  readonly property int fps: Number(settings.fps !== undefined ? settings.fps : 24)
  readonly property string modulePath: decodeURIComponent(String(Qt.resolvedUrl("../layouts/visual-snow.lua")).replace(/^file:\/\//, ""))

  property bool odd: false
  property bool pushAgain: false

  // Also needed after a Hyprland config reload, which drops the Lua state.
  function push() {
    if (pushProcess.running) {
      pushAgain = true
      return
    }
    pushProcess.command = ["hyprctl", "dispatch", SnowState.luaSetCall(modulePath, settings)]
    pushProcess.running = true
  }

  onSettingsChanged: push()
  Component.onCompleted: push()

  Process {
    id: pushProcess
    onExited: {
      if (!root.pushAgain) return
      root.pushAgain = false
      root.push()
    }
  }

  Timer {
    running: root.enabled
    repeat: true
    interval: Math.max(16, Math.round(1000 / Math.max(1, root.fps)))
    onTriggered: root.odd = !root.odd
  }

  Variants {
    model: root.enabled ? Quickshell.screens : []

    delegate: Component {
      PanelWindow {
        required property var modelData

        screen: modelData
        anchors { top: true; left: true }
        implicitWidth: 1
        implicitHeight: 1
        color: "transparent"
        surfaceFormat.opaque: false
        exclusionMode: ExclusionMode.Ignore
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.namespace: "mik-visual-snow"
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
        mask: Region {}

        // Moves outside the window: forces a new frame without drawing a pixel.
        Rectangle {
          x: root.odd ? 2 : 3
          width: 1
          height: 1
          color: "black"
        }
      }
    }
  }
}
