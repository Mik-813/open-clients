import QtQuick
import Quickshell
import Quickshell.Wayland

// Fullscreen, click-through overlay of animated static noise ("visual snow").
// One layer-shell surface per screen; all state lives on the service.
Scope {
  id: root

  property bool enabled: false
  property var settings: ({})

  readonly property real intensity: Number(settings.intensity !== undefined ? settings.intensity : 0.12)
  readonly property real grain: Number(settings.grain !== undefined ? settings.grain : 2)
  readonly property int fps: Number(settings.fps !== undefined ? settings.fps : 24)
  readonly property bool mono: settings.mono !== undefined ? !!settings.mono : true

  property real frame: 0

  Timer {
    running: root.enabled
    repeat: true
    interval: Math.max(16, Math.round(1000 / Math.max(1, root.fps)))
    onTriggered: root.frame = (root.frame + 1) % 100000
  }

  Variants {
    model: root.enabled ? Quickshell.screens : []

    delegate: Component {
      PanelWindow {
        required property var modelData

        screen: modelData
        visible: root.enabled
        anchors { top: true; bottom: true; left: true; right: true }
        color: "transparent"
        surfaceFormat.opaque: false
        exclusionMode: ExclusionMode.Ignore
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.namespace: "mik-visual-snow"
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
        mask: Region {}

        ShaderEffect {
          anchors.fill: parent
          property real time: root.frame
          property real grain: root.grain
          property real intensity: root.intensity
          property real mono: root.mono ? 1.0 : 0.0
          property size resolution: Qt.size(width, height)
          blending: true
          fragmentShader: Qt.resolvedUrl("../shaders/snow.frag.qsb")
        }
      }
    }
  }
}
