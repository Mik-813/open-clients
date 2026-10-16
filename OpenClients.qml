import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons

Item {
  id: root

  property var clients: []
  property var slotsByWorkspace: ({})
  property var iconCache: ({})
  property string lastSnapshot: ""
  property int selectedSlot: 0
  property int pendingSlot: -1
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
    var destination = pendingSlot >= 0 && pendingSlot < slots.length && !slots[pendingSlot].length
      ? pendingSlot : nearestEmpty(slots)
    pendingSlot = -1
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
      var destination = -1
      if (pendingSlot >= 0 && pendingSlot < next.length && !next[pendingSlot].length) {
        destination = pendingSlot
        pendingSlot = -1
      }
      if (destination < 0) destination = nearestEmpty(next)
      next[destination].push(clientAddress)
      occupied[clientAddress] = true
    }
    setWorkspaceSlots(next)
  }

  function loadClients(raw) {
    var all
    try { all = JSON.parse(String(raw || "[]")) } catch (error) { return }
    var visible = all.filter(function(client) {
      return client.mapped && !client.hidden && Number(client.workspace && client.workspace.id) === workspaceId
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
    if (!rows.length) { pendingSlot = index; return "empty" }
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
    var optimistic = clients.filter(function(entry) { return String(entry.address) !== address })
    clients = optimistic
    lastSnapshot = ""
    reconcile(optimistic)
    Quickshell.execDetached(["hyprctl", "dispatch", "hl.dsp.window.close(\"address:" + address + "\")"])
    return true
  }

  function closeSlot(index) {
    var rows = rowsForSlot(index)
    return rows.length ? closeClient(rows[0]) : false
  }

  function moveClientToSlot(client, requested, swapOccupied) {
    if (!client || requested < 0) return "invalid slot"
    var address = String(client.address)
    var slots = copySlots(currentSlots())
    var source = slotForAddress(address)
    if (source < 0) return "client unavailable"
    var destination = requested
    while (slots.length <= destination) slots.push([])
    if (destination !== source && slots[destination].length && !swapOccupied)
      destination = nearestEmpty(slots)
    var sourceIndex = slots[source].indexOf(address)
    slots[source].splice(sourceIndex, 1)
    if (destination !== source && swapOccupied && slots[destination].length) {
      var displaced = slots[destination].shift()
      slots[source].push(displaced)
    }
    slots[destination].push(address)
    setWorkspaceSlots(slots)
    selectedSlot = destination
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
      return root.moveClientToSlot(active, root.slotIndex(Number(value)))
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
            readonly property real rowHeight: Style.space(26)
            height: Math.max(Style.space(58), rowHeight * rows.length + Style.space(22))
            width: parent.width
            color: Color.bar.background
            border.width: root.selectedSlot === index ? Style.space(2) : 0
            border.color: Color.accent

            TapHandler { acceptedButtons: Qt.LeftButton; onTapped: root.selectSlot(slot.index) }
            Text {
              anchors.right: parent.right; anchors.top: parent.top
              anchors.rightMargin: Style.space(5); anchors.topMargin: Style.space(2)
              text: slot.index === 9 ? "0" : String(slot.index + 1)
              color: Color.bar.text; opacity: 0.65
              font.family: Style.font.family; font.pixelSize: Style.font.caption
            }
            Text {
              visible: !slot.rows.length; anchors.centerIn: parent; text: "—"
              color: Color.bar.text; opacity: 0.35
              font.family: Style.font.family; font.pixelSize: Style.font.body
            }
            Column {
              anchors.fill: parent; anchors.topMargin: Style.space(18)
              anchors.leftMargin: Style.space(4); anchors.rightMargin: Style.space(4)
              Repeater {
                model: slot.rows
                Item {
                  id: clientRow
                  required property var modelData
                  readonly property var client: modelData
                  width: parent.width; height: slot.rowHeight
                  Image {
                    id: appIcon; anchors.left: parent.left; anchors.leftMargin: Style.space(4)
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.min(Style.space(20), clientRow.height - Style.space(4)); height: width
                    source: clientRow.client.icon; sourceSize.width: width * 2; sourceSize.height: height * 2
                    fillMode: Image.PreserveAspectFit; asynchronous: true
                  }
                  Text {
                    anchors.left: appIcon.right; anchors.leftMargin: Style.space(6)
                    anchors.right: parent.right; anchors.rightMargin: Style.space(16)
                    anchors.verticalCenter: parent.verticalCenter
                    text: String(clientRow.client.title || clientRow.client.class || "?")
                    color: Color.bar.text; font.family: Style.font.family; font.pixelSize: Style.font.body
                    elide: Text.ElideRight; maximumLineCount: 1
                  }
                  Drag.active: dragHandler.active; Drag.source: clientRow; Drag.keys: ["open-client-slot"]
                  DragHandler { id: dragHandler; target: null }
                  TapHandler { acceptedButtons: Qt.LeftButton; onTapped: root.activate(clientRow.client) }
                  TapHandler { acceptedButtons: Qt.MiddleButton; onTapped: root.closeClient(clientRow.client) }
                }
              }
            }
            DropArea {
              anchors.fill: parent; keys: ["open-client-slot"]
              onDropped: function(drop) { if (drop.source) root.moveClientToSlot(drop.source.client, slot.index) }
            }
            MouseArea {
              anchors.fill: parent
              acceptedButtons: Qt.MiddleButton
              onClicked: root.closeSlot(slot.index)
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
