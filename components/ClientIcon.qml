import QtQuick
import Quickshell
import Quickshell.Io
import "../lib/ClientIcons.js" as ClientIcons

Item {
  id: root

  required property var client
  property bool initialized: false
  property string croppingSource: ""
  property string croppingAddress: ""
  property bool recropQueued: false
  signal iconCropped(string address, string originalSource, string cachedPath)
  signal iconFailed(string address, string failedSource)

  Image {
    id: iconImage
    anchors.centerIn: parent
    width: parent.width * 0.5
    height: parent.height * 0.5
    source: root.client ? root.client.icon : ""
    sourceSize.width: width * 3
    sourceSize.height: height * 3
    fillMode: Image.PreserveAspectFit
    asynchronous: true
    onStatusChanged: {
      if (status === Image.Error && root.client && root.client.icon) {
        root.iconFailed(String(root.client.address || ""), String(root.client.icon))
      }
    }
  }

  Process {
    id: iconCropper
    command: []
    stdout: StdioCollector { id: cropOutput; waitForEnd: true }
    onExited: function(exitCode) {
      var cachedPath = String(cropOutput.text || "").trim()
      var expectedSource = root.croppingSource
      var expectedAddress = root.croppingAddress
      var queued = root.recropQueued
      root.croppingSource = ""
      root.croppingAddress = ""
      root.recropQueued = false
      if (exitCode === 0 && cachedPath.length && root.client &&
          String(root.client.icon) === expectedSource &&
          String(root.client.address) === expectedAddress) {
        ClientIcons.setCropped(root.client, expectedSource, cachedPath)
        root.iconCropped(expectedAddress, expectedSource, cachedPath)
      }
      if (queued) root.cropIcon()
    }
  }

  function cropIcon() {
    if (!client) return
    var iconSource = String(client.icon || "")
    var sourcePath = ClientIcons.localPath(iconSource)
    var home = Quickshell.env("HOME")
    if (!ClientIcons.shouldCrop(sourcePath, home)) return
    if (iconCropper.running) {
      if (croppingSource !== iconSource || croppingAddress !== String(client.address || ""))
        recropQueued = true
      return
    }
    croppingSource = iconSource
    croppingAddress = String(client.address || "")
    iconCropper.command = ClientIcons.cropCommand(sourcePath, home)
    iconCropper.running = true
  }

  onClientChanged: if (initialized) cropIcon()
  Component.onCompleted: {
    initialized = true
    cropIcon()
  }
}
