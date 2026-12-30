import QtQuick
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "../lib/TaskbarMode.js" as TaskbarMode

// Taskbar settings, centred on the focused display.
OverlayWindow {
  id: window

  required property var service
  readonly property color foreground: Commons.Color.popups.text
  readonly property var descriptions: ({
    full: "The sidebar is always shown.",
    overlay: "Slots or tray appear while you step through them.",
    hidden: "Nothing is shown. Only SUPER + B works, and brings Full back."
  })

  function close() { service.settingsOpen = false }

  // Dragging the slider reports unrounded values.
  function setTimeout(ms) { service.setOverlayTimeout(Math.round(ms / 100) * 100) }

  shown: service.settingsOpen
  onContentRevealedChanged: if (contentRevealed) modeGroup.forceActiveFocus()
  WlrLayershell.namespace: "mik-open-clients-settings"

  Rectangle { anchors.fill: parent; color: "black"; opacity: 0.35 }
  MouseArea { anchors.fill: parent; onClicked: window.close() }

  BorderSurface {
    id: card
    anchors.centerIn: parent
    width: Style.space(380)
    height: column.implicitHeight + contentTopInset + contentBottomInset
    color: Commons.Color.popups.background
    borderSpec: Border.localOrSurfaceSpec("popups", "border", color, Commons.Color.popups.border, Math.max(1, Style.space(2)))
    padding: Style.spacing.popupPadding
    radius: Style.cornerRadius

    MouseArea { anchors.fill: parent }

    FocusScope {
      focus: true
      anchors.fill: parent
      anchors.topMargin: card.contentTopInset
      anchors.bottomMargin: card.contentBottomInset
      anchors.leftMargin: card.contentLeftInset
      anchors.rightMargin: card.contentRightInset
      Keys.onEscapePressed: window.close()

      Column {
        id: column
        width: parent.width
        spacing: Style.space(14)

        Text {
          text: "Taskbar"
          color: window.foreground
          font.family: Style.font.family
          font.pixelSize: Style.font.title
          font.weight: Font.DemiBold
        }

        ButtonGroup {
          id: modeGroup
          focus: true
          options: [
            { value: TaskbarMode.FULL, label: "Full" },
            { value: TaskbarMode.OVERLAY, label: "Overlay" },
            { value: TaskbarMode.HIDDEN, label: "Hidden" }
          ]
          value: window.service.taskbarMode
          foreground: window.foreground
          background: Commons.Color.popups.background
          onChanged: function(value) { window.service.setTaskbarMode(value) }
        }

        Text {
          width: parent.width
          text: window.descriptions[window.service.taskbarMode] || ""
          wrapMode: Text.WordWrap
          color: window.foreground
          opacity: 0.7
          font.family: Style.font.family
          font.pixelSize: Style.font.bodySmall
        }

        Column {
          id: timeoutRow
          width: parent.width
          spacing: Style.space(2)
          activeFocusOnTab: true
          Keys.onLeftPressed: window.setTimeout(window.service.overlayTimeout - 100)
          Keys.onRightPressed: window.setTimeout(window.service.overlayTimeout + 100)

          Item {
            width: parent.width
            height: timeoutLabel.implicitHeight
            Text {
              id: timeoutLabel
              text: "Overlay disappears after"
              color: timeoutRow.activeFocus ? Commons.Color.accent : window.foreground
              font.family: Style.font.family
              font.pixelSize: Style.font.body
            }
            Text {
              anchors.right: parent.right
              text: (Math.round(slider.liveValue / 100) / 10).toFixed(1) + " s"
              color: window.foreground
              opacity: 0.7
              font.family: Style.font.family
              font.pixelSize: Style.font.body
            }
          }

          PanelSlider {
            id: slider
            width: parent.width
            bar: null
            minimum: TaskbarMode.MIN_TIMEOUT
            maximum: TaskbarMode.MAX_TIMEOUT
            step: 100
            integer: true
            trackColor: Util.alpha(window.foreground, 0.2)
            fillColor: window.foreground
            knobColor: window.foreground
            value: window.service.overlayTimeout
            onMoved: function(v) { window.setTimeout(v) }
            onReleased: function(v) { window.setTimeout(v) }
          }
        }

        Button {
          text: "Refresh icons"
          iconText: "󰑐"
          iconSpinning: window.service.iconsRefreshing
          focusable: true
          bordered: true
          foreground: window.foreground
          onClicked: window.service.refreshIcons()
        }

        Text {
          width: parent.width
          text: window.service.iconRefreshFailed
            ? "The icons could not be refreshed. The old ones are still in use."
            : "Finds all app icons again, except the ones you picked."
          wrapMode: Text.WordWrap
          color: window.foreground
          opacity: 0.7
          font.family: Style.font.family
          font.pixelSize: Style.font.bodySmall
        }
      }
    }
  }
}
