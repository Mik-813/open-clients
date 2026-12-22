import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import Quickshell

BarWidget {
  id: root
  moduleName: "mik.open-clients"

  readonly property var service: bar?.shell?.serviceFor("mik.open-clients")
  readonly property bool shown: service ? service.sidebarVisible : true
  readonly property bool snowOn: service ? service.snowEnabled : true
  readonly property var snow: service ? service.snowSettings : ({ intensity: 0.12, grain: 2, fps: 24, mono: true })

  property bool snowPopupOpen: false
  function close() { snowPopupOpen = false }

  // The bar draws an accent "open panel" mark beside whichever module is the
  // active popout owner. Using a separate owner object keeps popout
  // coordination (closing when another popup opens) without that mark.
  QtObject {
    id: popupOwner
    function close() { root.snowPopupOpen = false }
  }

  function setSnow(key, value) {
    if (root.service) root.service.setSnowSetting(key, value)
  }

  implicitWidth: buttons.implicitWidth
  implicitHeight: buttons.implicitHeight

  // Column on vertical bars, Row on horizontal ones.
  Grid {
    id: buttons
    anchors.centerIn: parent
    columns: root.vertical ? 1 : 3
    spacing: 0

    BarIconButton {
      id: button
      bar: root.bar
      text: "󰕰"
      active: root.shown
      activeColor: Commons.Color.accent
      tooltipText: (root.shown ? "Switch taskbar to overlay" : "Show full taskbar") + " (SUPER + B)"
      onPressed: function(b) {
        if (root.service) root.service.toggleSidebar()
      }
    }

    BarIconButton {
      id: snowButton
      bar: root.bar
      text: "󰜗"
      active: root.snowOn
      activeColor: Commons.Color.accent
      tooltipText: "Visual snow (SUPER + ') - right-click for settings"
      onPressed: function(b) {
        if (b === Qt.RightButton) root.snowPopupOpen = !root.snowPopupOpen
        else if (root.service) root.service.toggleSnow()
      }
    }

    BarIconButton {
      bar: root.bar
      text: "󰒓"
      tooltipText: "Taskbar settings (SUPER + .)"
      onPressed: function(b) {
        if (root.service) root.service.openSettings()
      }
    }
  }

  PopupCard {
    id: popup
    anchorItem: snowButton
    bar: root.bar
    owner: popupOwner
    open: root.snowPopupOpen
    contentWidth: popup.fittedContentWidth(Style.space(280))
    contentHeight: popup.fittedContentHeight(settingsColumn.implicitHeight)

    Column {
      id: settingsColumn
      anchors.left: parent.left
      anchors.right: parent.right
      spacing: Style.space(10)

      Toggle {
        width: parent.width
        label: "Visual snow"
        description: "SUPER + '"
        checked: root.snowOn
        foreground: Commons.Color.popups.text
        onClicked: if (root.service) root.service.toggleSnow()
      }

      Repeater {
        model: [
          { key: "intensity", label: "Intensity", min: 0.02, max: 0.5, step: 0.01, integer: false },
          { key: "grain", label: "Grain size", min: 1, max: 6, step: 1, integer: true },
          { key: "fps", label: "Speed", min: 5, max: 60, step: 1, integer: true }
        ]

        delegate: Column {
          required property var modelData
          readonly property real current: Number(root.snow[modelData.key])
          width: settingsColumn.width
          spacing: Style.space(2)

          Item {
            width: parent.width
            height: nameText.implicitHeight

            Text {
              id: nameText
              text: modelData.label
              color: Commons.Color.popups.text
              font.family: Style.font.family
              font.pixelSize: Style.font.body
            }

            Text {
              anchors.right: parent.right
              text: modelData.key === "intensity" ? Math.round(slider.liveValue * 100) + "%"
                : modelData.key === "grain" ? Math.round(slider.liveValue) + " px"
                : Math.round(slider.liveValue) + " fps"
              color: Commons.Color.popups.text
              opacity: 0.7
              font.family: Style.font.family
              font.pixelSize: Style.font.body
            }
          }

          PanelSlider {
            id: slider
            width: parent.width
            bar: root.bar
            minimum: modelData.min
            maximum: modelData.max
            step: modelData.step
            integer: modelData.integer
            fillColor: Commons.Color.popups.text
            knobColor: Commons.Color.popups.text
            value: parent.current
            onMoved: function(v) { root.setSnow(modelData.key, v) }
            onReleased: function(v) { root.setSnow(modelData.key, v) }
          }
        }
      }

      Toggle {
        width: parent.width
        label: "Monochrome"
        description: root.snow.mono ? "Grey static" : "Colour static"
        checked: !!root.snow.mono
        foreground: Commons.Color.popups.text
        onClicked: root.setSnow("mono", !root.snow.mono)
      }
    }
  }
}
