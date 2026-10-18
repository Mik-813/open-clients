import QtQuick
import Quickshell
import Quickshell.Io
import "../lib/ClientIcons.js" as ClientIcons

Item {
  id: root

  required property var client
  property bool initialized: false
  signal iconCropped(string address, string originalSource, string cachedPath)

  Image {
    anchors.centerIn: parent
    width: parent.width * 0.5
    height: parent.height * 0.5
    source: root.client ? root.client.icon : ""
    sourceSize.width: width * 3
    sourceSize.height: height * 3
    fillMode: Image.PreserveAspectFit
    asynchronous: true
  }

  Process {
    id: iconCropper
    command: []
    stdout: StdioCollector { id: cropOutput; waitForEnd: true }
    onExited: function(exitCode) {
      var cachedPath = String(cropOutput.text || "").trim()
      if (exitCode === 0 && cachedPath.length && root.client) {
        ClientIcons.setCropped(root.client, String(root.client.icon), cachedPath)
        root.iconCropped(String(root.client.address), String(root.client.icon), cachedPath)
      }
    }
  }

  function cropIcon() {
    if (!client) return
    var sourcePath = ClientIcons.localPath(client.icon)
    var home = Quickshell.env("HOME")
    if (!ClientIcons.shouldCrop(sourcePath, home)) return
    iconCropper.command = ClientIcons.cropCommand(sourcePath, home)
    iconCropper.running = true
  }

  onClientChanged: if (initialized) cropIcon()
  Component.onCompleted: {
    initialized = true
    cropIcon()
  }
}
