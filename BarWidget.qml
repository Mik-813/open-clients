import QtQuick
import qs.Ui

BarWidget {
  id: root
  moduleName: "mik.open-clients"

  readonly property var service: bar?.shell?.serviceFor("mik.open-clients")
  readonly property bool shown: service ? service.sidebarVisible : true

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: "󰕰"
    active: root.shown
    tooltipText: (root.shown ? "Hide" : "Show") + " clients sidebar (SUPER + B)"
    onPressed: function(b) {
      if (root.service) root.service.toggleSidebar()
    }
  }
}
