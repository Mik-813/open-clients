import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons
import "SlotMoves.js" as SlotMoves

Item {
  id: root

  property var clients: []
  property var slotsByWorkspace: ({})
  property var iconCache: ({})
  property var closingAddresses: ({})
  property string lastSnapshot: ""
  property int selectedSlot: 0
  readonly property int workspaceId: Hyprland.focusedWorkspace ? Hyprland.focusedWorkspace.id : 0
  readonly property int slotCount: Math.max(10, (slotsByWorkspace[String(workspaceId)] || []).length)

  function emptySlots() {
    var result = []
    for (var i = 0; i < 10; i++) result.push([])
    return result
  }

  function currentSlots() { return slotsByWorkspace[String(workspaceId)] || emptySlots() }

  function copySlots(source) { return source.map(function(slot) { return slot.slice() }) }

  function nearestEmpty(slots) {
    for (var i = 0; i < slots.length; i++)
      if (!slots[i].length) return i
    slots.push([])
    return slots.length - 1
  }

  function slotForNewClient(slots) {
    if (selectedSlot >= 0 && selectedSlot < slots.length && !slots[selectedSlot].length)
      return selectedSlot
    return nearestEmpty(slots)
  }

  function setWorkspaceSlots(slots) {
    var next = ({})
    for (var key in slotsByWorkspace) next[key] = slotsByWorkspace[key]
    next[workspaceId] = slots
    slotsByWorkspace = next
  }

  function eventParts(event, count) {
    try {
      if (event && event.parse) return event.parse(count)
    } catch (error) {
    }
    return String(event && event.data ? event.data : "").split(",")
  }

  function eventNeedsSync(name) {
    return ["openwindow", "closewindow", "activewindow", "activewindowv2", "windowtitle",
      "workspace", "workspacev2", "focusedmon", "urgent", "fullscreen", "fullscreenstate"].indexOf(name) >= 0
  }

  function workspaceMatches(value) {
    var name = String(value || "")
    return name === String(workspaceId) || name === String(Hyprland.focusedWorkspace ? Hyprland.focusedWorkspace.name : "")
  }

  function addClientFromEvent(event) {
    var parts = eventParts(event, 4)
    var address = String(parts[0] || "")
    if (!address || clientForAddress(address) || !workspaceMatches(parts[1])) return false
    var client = {
      address: address,
      workspace: { id: workspaceId },
      class: String(parts[2] || ""),
      initialClass: String(parts[2] || ""),
      title: String(parts[3] || ""),
      initialTitle: String(parts[3] || ""),
      mapped: true,
      hidden: false,
      focusHistoryID: 0
    }
    client.icon = iconSource(client)
    var slots = copySlots(currentSlots())
    var destination = slotForNewClient(slots)
    slots[destination].push(address)
    clients = clients.concat([client])
    setWorkspaceSlots(slots)
    selectedSlot = destination
    lastSnapshot = ""
    return true
  }

  function reconcile(nextClients) {
    var old = currentSlots()
    var next = emptySlots()
    while (next.length < old.length) next.push([])
    var occupied = ({})
    var byAddress = ({})
    for (var i = 0; i < nextClients.length; i++) byAddress[String(nextClients[i].address)] = nextClients[i]

    for (var slot = 0; slot < old.length; slot++) {
      for (var index = 0; index < old[slot].length; index++) {
        var address = String(old[slot][index])
        if (byAddress[address] && !occupied[address]) {
          next[slot].push(address)
          occupied[address] = true
        }
      }
    }

    for (var clientIndex = 0; clientIndex < nextClients.length; clientIndex++) {
      var clientAddress = String(nextClients[clientIndex].address)
      if (occupied[clientAddress]) continue
      var destination = slotForNewClient(next)
      next[destination].push(clientAddress)
      selectedSlot = destination
      occupied[clientAddress] = true
    }
    next = SlotMoves.trimTrailingEmptySlots(next, 10)
    if (selectedSlot >= next.length) selectedSlot = next.length - 1
    setWorkspaceSlots(next)
  }

  function loadClients(raw) {
    var all
    try { all = JSON.parse(String(raw || "[]")) } catch (error) { return }
    var liveAddresses = ({})
    all.forEach(function(client) { liveAddresses[String(client.address)] = true })
    var remainingClosing = ({})
    for (var closingAddress in closingAddresses)
      if (liveAddresses[closingAddress]) remainingClosing[closingAddress] = true
    closingAddresses = remainingClosing
    var visible = all.filter(function(client) {
      return client.mapped && !client.hidden && Number(client.workspace && client.workspace.id) === workspaceId
        && !closingAddresses[String(client.address)]
    })
    var signature = JSON.stringify([workspaceId, visible.map(function(client) {
      return [client.address, client.title, client.class, client.initialClass, client.focusHistoryID]
    })])
    if (signature === lastSnapshot) return
    lastSnapshot = signature
    visible.forEach(function(client) { client.icon = iconSource(client) })
    clients = visible
    reconcile(visible)
  }

  function clientForAddress(address) {
    for (var i = 0; i < clients.length; i++)
      if (String(clients[i].address) === String(address)) return clients[i]
    return null
  }

  function rowsForSlot(index) {
    var slots = currentSlots()
    return (slots[index] || []).map(function(address) { return clientForAddress(address) }).filter(function(client) { return client !== null })
  }

  function iconSource(client) {
    var key = String(client.class || "") + "|" + String(client.initialClass || "")
    if (iconCache[key] !== undefined) return iconCache[key]
    var names = [client.class, client.initialClass].filter(function(value) { return value })
    var entries = DesktopEntries.applications.values || []
    for (var n = 0; n < names.length; n++) {
      var candidate = String(names[n]).toLowerCase()
      for (var i = 0; i < entries.length; i++) {
        var entry = entries[i]
        var id = String(entry.id || "").toLowerCase().replace(/\\.desktop$/, "")
        if ((id === candidate || String(entry.name || "").toLowerCase() === candidate) && entry.icon)
          return cacheIcon(key, Quickshell.iconPath(String(entry.icon), true))
      }
      var icon = Quickshell.iconPath(candidate, true)
      if (icon) return cacheIcon(key, icon)
    }
    return cacheIcon(key, Quickshell.iconPath("application-x-executable", true))
  }

  function cacheIcon(key, value) {
    var next = ({})
    for (var oldKey in iconCache) next[oldKey] = iconCache[oldKey]
    next[key] = value
    iconCache = next
    return value
  }

  function localIconPath(source) {
    source = String(source || "")
    if (source.indexOf("file://") === 0) return decodeURIComponent(source.slice(7))
    if (source.indexOf("image://icon/") === 0) return source
    return source.charAt(0) === "/" ? source : ""
  }

  function cachedIconPath(sourcePath) {
    var value = String(sourcePath)
    var hash = 2166136261
    for (var i = 0; i < value.length; i++)
      hash = Math.imul(hash ^ value.charCodeAt(i), 16777619)
    return Quickshell.env("HOME") + "/.cache/omarchy/open-clients/icons/" + (hash >>> 0).toString(16) + ".png"
  }

  function setCroppedIcon(address, originalSource, cachedPath) {
    var nextClients = clients.slice()
    for (var i = 0; i < nextClients.length; i++) {
      var client = nextClients[i]
      if (String(client.address) !== String(address) || String(client.icon) !== String(originalSource)) continue
      var updated = ({})
      for (var key in client) updated[key] = client[key]
      updated.icon = cachedPath
      var iconKey = String(updated.class || "") + "|" + String(updated.initialClass || "")
      cacheIcon(iconKey, cachedPath)
      nextClients[i] = updated
      clients = nextClients
      return
    }
  }

  function activate(client) {
    if (!client) return false
    var address = String(client.address || "")
    if (!/^0x[0-9a-fA-F]+$/.test(address)) return false
    selectedSlot = slotForAddress(address)
    Quickshell.execDetached(["hyprctl", "dispatch", "hl.dsp.focus({ window = 'address:" + address + "' })"])
    return true
  }

  function slotForAddress(address) {
    var slots = currentSlots()
    for (var i = 0; i < slots.length; i++) if (slots[i].indexOf(address) >= 0) return i
    return -1
  }

  function slotIndex(number) {
    return isFinite(number) && Math.floor(number) === number && number >= 0 && number <= 9
      ? (number === 0 ? 9 : number - 1) : -1
  }

  function selectSlot(index) {
    if (index < 0) return "invalid slot"
    selectedSlot = index
    var rows = rowsForSlot(index)
    if (!rows.length) return "empty"
    return activate(rows[0]) ? "ok" : "client unavailable"
  }

  function cycleSlot(direction) {
    var count = slotCount
    if (count < 1) return "empty"
    var current = selectedSlot >= 0 && selectedSlot < count ? selectedSlot : (direction < 0 ? 0 : count - 1)
    var next = (current + (direction < 0 ? -1 : 1) + count) % count
    return selectSlot(next)
  }

  function scrollSlots(delta) {
    delta = Number(delta)
    return delta ? cycleSlot(delta < 0 ? 1 : -1) : "empty"
  }

  function closeClient(client) {
    if (!client) return false
    var address = String(client.address || "")
    if (!clientForAddress(address)) return false

    var nextClients = clients.filter(function(entry) { return String(entry.address) !== address })
    var removed = SlotMoves.removeClient(currentSlots(), address)
    if (!removed.removed) return false
    var nextSlots = SlotMoves.trimTrailingEmptySlots(removed.slots, 10)

    var nextClosing = ({})
    for (var closingAddress in closingAddresses) nextClosing[closingAddress] = true
    nextClosing[address] = true
    closingAddresses = nextClosing
    clients = nextClients
    setWorkspaceSlots(nextSlots)
    lastSnapshot = ""
    Quickshell.execDetached(SlotMoves.closeWindowCommand(address))
    return true
  }

  function moveClientToSlot(client, requested, swapOccupied, preserveSelectionAndFocus) {
    if (!client || requested < 0) return "invalid slot"
    var result = SlotMoves.move(currentSlots(), String(client.address), requested,
      swapOccupied, selectedSlot, preserveSelectionAndFocus)
    if (!result.ok) return result.error
    setWorkspaceSlots(result.slots)
    selectedSlot = result.selectedSlot
    if (result.focusAddress)
      Quickshell.execDetached(["hyprctl", "dispatch", "hl.dsp.focus({ window = 'address:" + result.focusAddress + "' })"])
    return "ok"
  }

  function moveActiveBy(direction) {
    var active = clients.filter(function(client) { return Number(client.focusHistoryID) === 0 })[0]
    if (!active) return "no active client on this workspace"
    var source = slotForAddress(String(active.address))
    if (source < 0) return "client unavailable"
    var requested = source + (direction < 0 ? -1 : 1)
    if (requested < 0) requested = 0
    return moveClientToSlot(active, requested, true)
  }

  IpcHandler {
    target: "mik.open-clients"
    function focusSlot(value: string): string { return root.selectSlot(root.slotIndex(Number(value))) }
    function cycleSlot(value: string): string { return root.cycleSlot(Number(value)) }
    function moveActiveBy(value: string): string { return root.moveActiveBy(Number(value)) }
    function moveActiveToSlot(value: string): string {
      var active = root.clients.filter(function(client) { return Number(client.focusHistoryID) === 0 })[0]
      return root.moveClientToSlot(active, root.slotIndex(Number(value)), true, true)
    }
  }

  function scheduleSync() { syncDebounce.restart() }

  Connections {
    target: Hyprland
    function onRawEvent(event) {
      var name = String(event && event.name ? event.name : "")
      if (name === "openwindow") root.addClientFromEvent(event)
      if (root.eventNeedsSync(name)) root.scheduleSync()
    }
    function onFocusedWorkspaceChanged() { root.scheduleSync() }
  }

  Process {
    id: clientsProcess
    command: ["hyprctl", "-j", "clients"]
    stdout: StdioCollector { waitForEnd: true; onStreamFinished: root.loadClients(text) }
  }

  Timer {
    id: syncDebounce
    interval: 70
    repeat: false
    onTriggered: if (!clientsProcess.running) clientsProcess.running = true
  }

  Component.onCompleted: root.scheduleSync()

  PanelWindow {
    screen: Quickshell.screens[0]
    visible: true
    anchors { top: true; bottom: true; right: true }
    implicitWidth: Style.space(244)
    color: Color.bar.background
    surfaceFormat.opaque: false
    exclusionMode: ExclusionMode.Auto
    WlrLayershell.namespace: "mik-open-clients"
    WlrLayershell.layer: WlrLayer.Top

    Flickable {
      anchors.fill: parent
      contentWidth: width
      contentHeight: slotsColumn.implicitHeight
      clip: true
      interactive: false
      boundsBehavior: Flickable.StopAtBounds

      Column {
        id: slotsColumn
        width: parent.width
        Repeater {
          model: root.slotCount
          Rectangle {
            id: slot
            required property int index
            readonly property var rows: root.rowsForSlot(index)
            readonly property real rowHeight: Style.space(46)
            height: Math.max(Style.space(58), rowHeight * Math.max(1, rows.length) + Style.space(12))
            width: parent.width
            readonly property bool isSelected: root.selectedSlot === index
            color: Color.bar.background
            border.width: 0

            Rectangle {
              visible: slot.isSelected
              anchors { top: parent.top; right: parent.right; bottom: parent.bottom; left: parent.left }
              anchors.leftMargin: 44
              gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0.0; color: "transparent" }
                GradientStop {
                  position: 0.5
                  color: Qt.rgba(Color.accent.r, Color.accent.g, Color.accent.b, 0.10)
                }
                GradientStop { position: 1.0; color: "transparent" }
              }
            }

            Rectangle {
              visible: slot.isSelected
              anchors { left: parent.left; right: parent.right; top: parent.top }
              height: Style.space(2)
              color: Color.accent
            }
            Rectangle {
              visible: slot.isSelected
              anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
              height: Style.space(2)
              color: Color.accent
            }

            TapHandler { acceptedButtons: Qt.LeftButton; onTapped: root.selectSlot(slot.index) }
            Row {
              anchors { left: parent.left; right: parent.right; top: parent.top; bottom: parent.bottom }
              anchors.leftMargin: 7
              anchors.rightMargin: 7
              spacing: 1

              Text {
                width: Style.space(33)
                anchors.verticalCenter: parent.verticalCenter
                text: String(slot.index + 1)
                color: Color.accent
                font.family: Style.font.family
                font.pixelSize: Style.font.title
                font.weight: Font.Bold
                horizontalAlignment: Text.AlignHCenter
              }
              Column {
                width: parent.width - 35
                anchors.verticalCenter: parent.verticalCenter
                spacing: Style.space(0)
                Text {
                  visible: !slot.rows.length
                  width: parent.width
                  height: slot.rowHeight
                  text: "—"
                  color: Color.bar.text
                  opacity: -1.45
                  font.family: Style.font.family
                  font.pixelSize: Style.font.body
                  verticalAlignment: Text.AlignVCenter
                }
                Repeater {
                  model: slot.rows
                  Item {
                    id: clientRow
                    required property var modelData
                    readonly property var client: modelData
                    width: parent.width
                    height: slot.rowHeight
                    Item {
                      id: iconTile
                      anchors.left: parent.left
                      anchors.verticalCenter: parent.verticalCenter
                      width: clientRow.height
                      height: clientRow.height
                      Image {
                        id: appIcon
                        anchors.centerIn: parent
                        width: parent.width * 0.5
                        height: parent.height * 0.5
                        source: clientRow.client.icon
                        sourceSize.width: width * 3
                        sourceSize.height: height * 3
                        fillMode: Image.PreserveAspectFit
                        asynchronous: true
                      }
                    }
                    Process {
                      id: iconCropper
                      command: []
                      stdout: StdioCollector { id: cropOutput; waitForEnd: true }
                      onExited: function(exitCode) {
                        var cachedPath = String(cropOutput.text || "").trim()
                        if (exitCode === 0 && cachedPath.length)
                          root.setCroppedIcon(clientRow.client.address, clientRow.client.icon, cachedPath)
                      }
                    }
                    Text {
                      anchors.left: iconTile.right
                      anchors.leftMargin: 4
                      anchors.right: parent.right
                      anchors.verticalCenter: parent.verticalCenter
                      text: String(clientRow.client.title || clientRow.client.class || "?")
                      color: Color.bar.text
                      font.family: Style.font.family
                      font.pixelSize: Style.font.body
                      elide: Text.ElideRight
                      maximumLineCount: 1
                    }
                    Component.onCompleted: {
                      var source = String(clientRow.client.icon || "")
                      var sourcePath = root.localIconPath(source)
                      var cachedPrefix = Quickshell.env("HOME") + "/.cache/omarchy/open-clients/icons/"
                      if (sourcePath && sourcePath.indexOf(cachedPrefix) !== 0) {
                        iconCropper.command = [Quickshell.env("HOME") + "/.config/omarchy/plugins/mik.open-clients/crop-icon.py",
                          sourcePath, root.cachedIconPath(sourcePath)]
                        iconCropper.running = true
                      }
                    }
                    Drag.active: dragHandler.active; Drag.source: clientRow; Drag.keys: ["open-client-slot"]
                    DragHandler { id: dragHandler; target: null }
                    HoverHandler { cursorShape: Qt.PointingHandCursor }
                    TapHandler { acceptedButtons: Qt.LeftButton; onTapped: root.activate(clientRow.client) }
                    MouseArea {
                      anchors.fill: parent
                      acceptedButtons: Qt.MiddleButton
                      propagateComposedEvents: false
                      onPressed: root.closeClient(clientRow.client)
                    }
                  }
                }
              }
            }
            DropArea {
              anchors.fill: parent; keys: ["open-client-slot"]
              onDropped: function(drop) { if (drop.source) root.moveClientToSlot(drop.source.client, slot.index) }
            }
          }
        }
      }

      MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.NoButton
        hoverEnabled: true
        onWheel: function(wheel) {
          var delta = wheel.angleDelta.y || wheel.pixelDelta.y
          if (!delta) return
          root.scrollSlots(delta)
          wheel.accepted = true
        }
      }
    }
  }
}
