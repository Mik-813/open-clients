import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons
import qs.Ui
import "lib/SlotMoves.js" as SlotMoves
import "lib/ClientIcons.js" as ClientIcons
import "lib/FocusHistory.js" as FocusHistory
import "components" as Components

Item {
  id: root

  // Flat list of every mapped, non-hidden client across all workspaces.
  property var clients: []
  // Per-workspace taskbar state (keyed by workspace id as a string).
  property var slotsByWorkspace: ({})
  property var selectedSlotByWorkspace: ({})
  property var pinnedByWorkspace: ({})
  property var historyByWorkspace: ({})
  property var activeByWorkspace: ({})
  property var closingAddresses: ({})
  // Addresses the taskbar just asked Hyprland to focus. Each incoming focus
  // event resolves one entry (echo) instead of moving the selection.
  property var pendingFocus: []
  property string lastSnapshot: ""
  readonly property color yellowColor: "#e0af68"
  property bool sidebarVisible: true

  function toggleSidebar() {
    sidebarVisible = !sidebarVisible
    return sidebarVisible ? "shown" : "hidden"
  }

  // ---- Visual snow -------------------------------------------------------

  readonly property string snowStateDir: Quickshell.env("HOME") + "/.cache/omarchy/open-clients"
  readonly property var snowDefaults: ({ intensity: 0.12, grain: 2, fps: 24, mono: true })
  readonly property var snowLimits: ({ intensity: [0.02, 0.5], grain: [1, 6], fps: [5, 60] })
  property bool snowEnabled: false
  property var snowSettings: ({ intensity: 0.12, grain: 2, fps: 24, mono: true })
  property bool snowLoaded: false

  function normalizeSnowValue(key, value) {
    if (key === "mono") {
      if (typeof value === "string") return !(value === "false" || value === "0" || value === "color" || value === "colour")
      return !!value
    }
    var limits = snowLimits[key]
    if (!limits) return undefined
    var n = Number(value)
    if (isNaN(n)) return undefined
    n = Math.max(limits[0], Math.min(limits[1], n))
    return key === "intensity" ? Math.round(n * 1000) / 1000 : Math.round(n)
  }

  function toggleSnow() {
    snowEnabled = !snowEnabled
    saveSnow()
    return snowEnabled ? "on" : "off"
  }

  function setSnowSetting(key, value) {
    key = String(key || "").trim()
    if (key === "enabled") {
      snowEnabled = normalizeSnowValue("mono", value)
      saveSnow()
      return "enabled=" + snowEnabled
    }
    var normalized = normalizeSnowValue(key, value)
    if (normalized === undefined) return "error: unknown key or bad value (intensity|grain|fps|mono|enabled)"
    var next = ({})
    for (var k in snowSettings) next[k] = snowSettings[k]
    next[key] = normalized
    snowSettings = next
    saveSnow()
    return key + "=" + normalized
  }

  function loadSnow(raw) {
    var parsed
    try { parsed = JSON.parse(String(raw || "{}")) } catch (e) { parsed = ({}) }
    var next = ({})
    for (var k in snowDefaults) {
      var v = parsed && parsed[k] !== undefined ? normalizeSnowValue(k, parsed[k]) : undefined
      next[k] = v === undefined ? snowDefaults[k] : v
    }
    snowSettings = next
    snowEnabled = !!(parsed && parsed.enabled)
    snowLoaded = true
  }

  function saveSnow() {
    if (!snowLoaded) return
    var data = ({ enabled: snowEnabled })
    for (var k in snowSettings) data[k] = snowSettings[k]
    snowSaveDebounce.pending = JSON.stringify(data, null, 2) + "\n"
    snowSaveDebounce.restart()
  }

  Timer {
    id: snowSaveDebounce
    property string pending: ""
    interval: 250
    repeat: false
    onTriggered: {
      snowMkdir.running = true
      snowFile.setText(pending)
    }
  }

  Process {
    id: snowMkdir
    command: ["mkdir", "-p", root.snowStateDir]
  }

  FileView {
    id: snowFile
    path: root.snowStateDir + "/snow.json"
    printErrors: false
    atomicWrites: true
    onLoaded: root.loadSnow(text())
    onLoadFailed: root.loadSnow("{}")
  }

  Components.VisualSnow {
    enabled: root.snowEnabled
    settings: root.snowSettings
  }

  function slotHotkeyHint(index, pinned) {
    if (pinned) return "SUPER + X  focus pinned window\nSUPER + Z  unpin"
    if (index < 0 || index > 9) return ""
    var key = String((index + 1) % 10)
    return "SUPER + " + key + "  select slot\nSUPER + SHIFT + " + key + "  move client here"
  }

  function activeWorkspace() {
    return Hyprland.focusedWorkspace ? Number(Hyprland.focusedWorkspace.id) : 0
  }

  function normalizeAddress(value) {
    var s = String(value || "").trim().toLowerCase()
    if (!s) return ""
    if (s.indexOf("0x") !== 0) s = "0x" + s
    return s
  }

  function isSameAddress(a, b) {
    return normalizeAddress(a) === normalizeAddress(b)
  }

  function emptySlots() {
    var result = []
    for (var i = 0; i < 10; i++) result.push([])
    return result
  }

  function slotsFor(ws) { return slotsByWorkspace[String(ws)] || emptySlots() }

  function setSlotsFor(ws, slots) {
    var next = ({})
    for (var key in slotsByWorkspace) next[key] = slotsByWorkspace[key]
    next[String(ws)] = slots
    slotsByWorkspace = next
  }

  function slotCountFor(ws) { return Math.max(10, slotsFor(ws).length) }

  function selectedFor(ws) {
    var value = selectedSlotByWorkspace[String(ws)]
    return value === undefined ? 0 : Number(value)
  }

  function setSelectedFor(ws, index) {
    var next = ({})
    for (var key in selectedSlotByWorkspace) next[key] = selectedSlotByWorkspace[key]
    next[String(ws)] = index
    selectedSlotByWorkspace = next
  }

  function pinnedAddressFor(ws) { return String(pinnedByWorkspace[String(ws)] || "") }

  function clearPinned(ws) {
    var next = Object.assign({}, pinnedByWorkspace)
    delete next[String(ws)]
    pinnedByWorkspace = next
  }

  function historyFor(ws) { return historyByWorkspace[String(ws)] || FocusHistory.empty() }

  function setHistoryFor(ws, history) {
    var next = Object.assign({}, historyByWorkspace)
    next[String(ws)] = history
    historyByWorkspace = next
    queueHistorySync(ws, history)
  }

  // Window order follows the focus history (most recent first). Cursor moves
  // (back/forward) don't change the entries, so they don't resend anything.
  property var historySyncQueue: ({})
  property var historySent: ({})

  function queueHistorySync(ws, history) {
    var payload = FocusHistory.order(history).join(" ")
    if (historySent[String(ws)] === payload && historySyncQueue[String(ws)] === undefined) return
    var next = Object.assign({}, historySyncQueue)
    next[String(ws)] = payload
    historySyncQueue = next
    historySyncTimer.restart()
  }

  function flushHistorySync() {
    var queue = historySyncQueue
    historySyncQueue = ({})
    var sent = Object.assign({}, historySent)
    for (var ws in queue) {
      if (sent[ws] === queue[ws]) continue
      sent[ws] = queue[ws]
      Quickshell.execDetached(["hyprctl", "dispatch",
        "hl.dsp.layout(\"history " + ws + (queue[ws] ? " " + queue[ws] : "") + "\")"])
    }
    historySent = sent
  }

  Timer {
    id: historySyncTimer
    interval: 40
    repeat: false
    onTriggered: root.flushHistorySync()
  }

  function recordFocus(ws, address) {
    var history = historyFor(ws)
    var updated = FocusHistory.record(history, address)
    if (updated !== history) setHistoryFor(ws, updated)
  }

  function forgetFocus(address) {
    var target = normalizeAddress(address)
    for (var key in historyByWorkspace) {
      var updated = FocusHistory.remove(historyByWorkspace[key], target)
      if (updated !== historyByWorkspace[key]) setHistoryFor(key, updated)
    }
    var nextActive = ({})
    for (var ws in activeByWorkspace)
      if (activeByWorkspace[ws] !== target) nextActive[ws] = activeByWorkspace[ws]
    activeByWorkspace = nextActive
  }

  function setActiveFor(ws, address) {
    var target = normalizeAddress(address)
    if (activeByWorkspace[String(ws)] === target) return
    var next = Object.assign({}, activeByWorkspace)
    next[String(ws)] = target
    activeByWorkspace = next
  }

  // Hyprland's last focused client on `ws`, falling back to the selected slot.
  function activeClientFor(ws) {
    var client = clientForAddress(activeByWorkspace[String(ws)])
    if (client && Number(client.workspace.id) === Number(ws)) return client
    return rowsForSlot(ws, selectedFor(ws))[0] || null
  }

  function copySlots(source) { return source.map(function(slot) { return slot.slice() }) }

  function clientForAddress(address) {
    var target = normalizeAddress(address)
    if (!target) return null
    for (var i = 0; i < clients.length; i++)
      if (normalizeAddress(clients[i].address) === target) return clients[i]
    return null
  }

  function clientsFor(ws) {
    return clients.filter(function(client) {
      return Number(client.workspace && client.workspace.id) === Number(ws)
    })
  }

  function rowsForSlot(ws, index) {
    var slots = slotsFor(ws)
    return (slots[index] || []).map(function(address) {
      return clientForAddress(address)
    }).filter(function(client) { return client !== null })
  }

  function slotForAddress(ws, address) {
    return SlotMoves.slotForAddress(slotsFor(ws), address)
  }

  function nearestEmpty(slots) {
    for (var i = 0; i < slots.length; i++)
      if (!slots[i].length) return i
    slots.push([])
    return slots.length - 1
  }

  function slotForNewClient(ws, slots) {
    var selected = selectedFor(ws)
    if (selected >= 0 && selected < slots.length && !slots[selected].length) return selected
    return nearestEmpty(slots)
  }

  // ---- echo-suppression ---------------------------------------------------

  function queuePendingFocus(address) {
    var target = normalizeAddress(address)
    if (!target) return
    pendingFocus = pendingFocus.concat([target])
  }

  function consumePendingFocus(address) {
    var target = normalizeAddress(address)
    var index = pendingFocus.indexOf(target)
    if (index < 0) return false
    var next = pendingFocus.slice()
    next.splice(index, 1)
    pendingFocus = next
    return true
  }

  // ---- focus / visibility -------------------------------------------------

  function dispatchFocus(address) {
    Quickshell.execDetached(["hyprctl", "dispatch", "hl.dsp.focus({ window = 'address:" + address + "' })"])
  }

  // Targets the workspace explicitly: layout messages always hit the focused
  // monitor, so a panel on another monitor would disturb the wrong workspace.
  function dispatchVisible(ws, arg) {
    Quickshell.execDetached(["hyprctl", "dispatch",
      "function() require('splitstack').set_visible(" + Number(ws) + ", '" + arg + "') end"])
  }

  function focusClient(client, fromHistory) {
    if (!client) return false
    var address = normalizeAddress(client.address)
    if (!/^0x[0-9a-f]+$/.test(address)) return false
    var ws = Number(client.workspace.id)
    setActiveFor(ws, address)
    if (!fromHistory) recordFocus(ws, address)
    queuePendingFocus(address)
    dispatchVisible(ws, address)
    dispatchFocus(address)
    return true
  }

  // ---- selection ----------------------------------------------------------

  function selectSlot(ws, index) {
    if (index < 0) return "invalid slot"
    setSelectedFor(ws, index)
    var rows = rowsForSlot(ws, index)
    if (!rows.length) {
      dispatchVisible(ws, "none")
      return "empty"
    }
    return focusClient(rows[0]) ? "ok" : "client unavailable"
  }

  function cycleSlot(ws, direction) {
    var count = slotCountFor(ws)
    if (count < 1) return "empty"
    var current = selectedFor(ws)
    if (current < 0 || current >= count) current = direction < 0 ? 0 : count - 1
    var next = (current + (direction < 0 ? -1 : 1) + count) % count
    return selectSlot(ws, next)
  }

  function scrollSlots(ws, delta) {
    delta = Number(delta)
    return delta ? cycleSlot(ws, delta < 0 ? 1 : -1) : "empty"
  }

  function taskbarCycle(ws, direction) {
    var pinnedSlot = slotForAddress(ws, pinnedAddressFor(ws))
    var next = SlotMoves.cycleOccupied(slotsFor(ws), selectedFor(ws), direction, pinnedSlot)
    if (next < 0) return "empty"
    return selectSlot(ws, next)
  }

  // direction < 0 = back, > 0 = forward. Only moves the cursor.
  function focusHistory(ws, direction) {
    var result = FocusHistory.step(historyFor(ws), direction)
    if (!result.address) return direction < 0 ? "start of history" : "end of history"
    setHistoryFor(ws, result.history)
    var client = clientForAddress(result.address)
    if (!client) return "client unavailable"
    var slot = slotForAddress(ws, client.address)
    if (slot >= 0) setSelectedFor(ws, slot)
    return focusClient(client, true) ? "ok" : "client unavailable"
  }

  // Called from splitstack when Hyprland itself changes focus: move selection
  // without re-dispatching focus (avoids a loop).
  function selectAddress(address) {
    var client = clientForAddress(address)
    if (!client) return "not found"
    var ws = Number(client.workspace.id)
    var slot = slotForAddress(ws, address)
    if (slot < 0) return "not found"
    setSelectedFor(ws, slot)
    return "ok"
  }

  function selectPinnedSlot() {
    var ws = activeWorkspace()
    var addr = pinnedAddressFor(ws)
    if (!addr) {
      reloadPinned()
      addr = pinnedAddressFor(ws)
    }
    if (!addr) return "no pinned window"
    return selectAddress(addr)
  }

  function slotIndex(number) {
    return isFinite(number) && Math.floor(number) === number && number >= 0 && number <= 9
      ? (number === 0 ? 9 : number - 1) : -1
  }

  // ---- optimistic open / close -------------------------------------------

  function workspaceIdForName(name) {
    var n = String(name || "")
    var values = Hyprland.workspaces ? Hyprland.workspaces.values : []
    for (var i = 0; i < values.length; i++)
      if (String(values[i].name) === n) return Number(values[i].id)
    var num = Number(n)
    return isFinite(num) ? num : -1
  }

  function eventParts(event, count) {
    try {
      if (event && event.parse) return event.parse(count)
    } catch (error) {
    }
    return String(event && event.data ? event.data : "").split(",")
  }

  function eventNeedsSync(name) {
    return ["openwindow", "closewindow", "movewindow", "movewindowv2", "activewindow",
      "activewindowv2", "windowtitle", "windowtitlev2", "workspace", "workspacev2",
      "focusedmon", "urgent", "fullscreen", "fullscreenstate"].indexOf(name) >= 0
  }

  function addClientFromEvent(event) {
    var parts = eventParts(event, 4)
    var address = String(parts[0] || "")
    if (!address || clientForAddress(address)) return false
    var ws = workspaceIdForName(parts[1])
    if (ws < 0) return false
    var client = {
      address: address,
      workspace: { id: ws },
      class: String(parts[2] || ""),
      initialClass: String(parts[2] || ""),
      title: String(parts[3] || ""),
      initialTitle: String(parts[3] || ""),
      mapped: true,
      hidden: false
    }
    client.icon = ClientIcons.sourceFor(client, DesktopEntries.applications.values || [], Quickshell.iconPath)
    var slots = copySlots(slotsFor(ws))
    var destination = slotForNewClient(ws, slots)
    slots[destination].push(address)
    clients = clients.concat([client])
    setSlotsFor(ws, slots)
    setSelectedFor(ws, destination)
    lastSnapshot = ""
    return true
  }

  function handleCloseWindowEvent(event) {
    var parts = eventParts(event, 1)
    removeClientOptimistically(String(parts[0] || "").trim())
  }

  function removeClientOptimistically(address) {
    var target = normalizeAddress(address)
    if (!target) return false
    var client = clientForAddress(target)
    if (!client) return false
    var ws = Number(client.workspace.id)

    clients = clients.filter(function(entry) { return normalizeAddress(entry.address) !== target })

    var removed = SlotMoves.removeClient(slotsFor(ws), target)
    setSlotsFor(ws, SlotMoves.trimTrailingEmptySlots(removed.slots, 10))

    var nextClosing = Object.assign({}, closingAddresses)
    nextClosing[target] = true
    closingAddresses = nextClosing

    if (isSameAddress(pinnedAddressFor(ws), target)) clearPinned(ws)
    forgetFocus(target)
    lastSnapshot = ""
    return true
  }

  function closeClient(client) {
    if (!client) return false
    var address = String(client.address || "")
    if (!clientForAddress(address)) return false
    removeClientOptimistically(address)
    Quickshell.execDetached(SlotMoves.closeWindowCommand(address))
    return true
  }

  function closeActiveClient() {
    var ws = activeWorkspace()
    var active = activeClientFor(ws)
    if (active) { closeClient(active); return "ok" }
    Quickshell.execDetached(["hyprctl", "dispatch", "hl.dsp.window.close()"])
    return "ok"
  }

  // ---- move (taskbar-only reordering) -------------------------------------

  function moveClientToSlot(ws, client, requested, swapOccupied, preserveSelectionAndFocus) {
    if (!client || requested < 0) return "invalid slot"
    var result = SlotMoves.move(slotsFor(ws), String(client.address), requested,
      swapOccupied, selectedFor(ws), preserveSelectionAndFocus)
    if (!result.ok) return result.error
    setSlotsFor(ws, result.slots)
    setSelectedFor(ws, result.selectedSlot)
    if (result.focusAddress) focusClient(clientForAddress(result.focusAddress))
    return "ok"
  }

  function moveActiveBy(ws, direction) {
    var active = activeClientFor(ws)
    if (!active) return "no active client on this workspace"
    var source = slotForAddress(ws, String(active.address))
    if (source < 0) return "client unavailable"
    var requested = source + (direction < 0 ? -1 : 1)
    if (requested < 0) requested = 0
    return moveClientToSlot(ws, active, requested, true)
  }

  function moveActiveToSlot(ws, requested) {
    return moveClientToSlot(ws, activeClientFor(ws), requested, true, true)
  }

  // ---- sync with hyprctl --------------------------------------------------

  function reconcile(ws, clientsForWs) {
    var old = slotsFor(ws)
    var next = emptySlots()
    while (next.length < old.length) next.push([])
    var occupied = ({})
    var byAddress = ({})
    for (var i = 0; i < clientsForWs.length; i++) byAddress[normalizeAddress(clientsForWs[i].address)] = true

    for (var slot = 0; slot < old.length; slot++) {
      for (var index = 0; index < old[slot].length; index++) {
        var address = normalizeAddress(old[slot][index])
        if (byAddress[address] && !occupied[address]) {
          next[slot].push(old[slot][index])
          occupied[address] = true
        }
      }
    }

    var selected = selectedFor(ws)
    for (var c = 0; c < clientsForWs.length; c++) {
      var clientAddress = normalizeAddress(clientsForWs[c].address)
      if (occupied[clientAddress]) continue
      var destination = slotForNewClient(ws, next)
      next[destination].push(clientsForWs[c].address)
      selected = destination
      occupied[clientAddress] = true
    }
    next = SlotMoves.trimTrailingEmptySlots(next, 10)
    if (selected >= next.length) selected = next.length - 1
    setSlotsFor(ws, next)
    setSelectedFor(ws, selected)
  }

  function loadClients(raw) {
    var all
    try { all = JSON.parse(String(raw || "[]")) } catch (error) { return }

    var liveAddresses = ({})
    all.forEach(function(client) { liveAddresses[normalizeAddress(client.address)] = true })

    var remainingClosing = ({})
    for (var closingAddress in closingAddresses)
      if (liveAddresses[closingAddress]) remainingClosing[closingAddress] = true
    closingAddresses = remainingClosing

    var visible = all.filter(function(client) {
      return client.mapped && !client.hidden && !closingAddresses[normalizeAddress(client.address)]
    })

    var signature = JSON.stringify(visible.map(function(client) {
      return [client.address, client.workspace && client.workspace.id, client.title,
        client.class, client.initialClass]
    }))
    if (signature === lastSnapshot) return
    lastSnapshot = signature

    visible.forEach(function(client) {
      client.icon = ClientIcons.sourceFor(client, DesktopEntries.applications.values || [], Quickshell.iconPath)
    })
    clients = visible

    for (var ws in pinnedByWorkspace)
      if (!liveAddresses[normalizeAddress(pinnedByWorkspace[ws])]) clearPinned(ws)

    var workspaceIds = ({})
    for (var key in slotsByWorkspace) workspaceIds[key] = true
    visible.forEach(function(client) {
      workspaceIds[String(client.workspace && client.workspace.id)] = true
    })
    for (var id in workspaceIds)
      reconcile(Number(id), clientsFor(Number(id)))
    pruneHistory()
  }

  // Drop history entries for clients that closed or left the workspace.
  function pruneHistory() {
    for (var ws in historyByWorkspace) {
      var original = historyByWorkspace[ws]
      var history = original
      original.entries.forEach(function(address) {
        var client = clientForAddress(address)
        if (!client || String(client.workspace.id) !== ws) history = FocusHistory.remove(history, address)
      })
      if (history !== original) setHistoryFor(ws, history)
    }
  }

  function setCroppedIcon(address, originalSource, cachedPath) {
    var nextClients = clients.slice()
    for (var i = 0; i < nextClients.length; i++) {
      var client = nextClients[i]
      if (String(client.address) !== String(address) || String(client.icon) !== String(originalSource)) continue
      var updated = ({})
      for (var key in client) updated[key] = client[key]
      updated.icon = cachedPath
      nextClients[i] = updated
      clients = nextClients
      return
    }
  }

  // ---- IPC ----------------------------------------------------------------

  IpcHandler {
    target: "mik.open-clients"
    function focusSlot(value: string): string { return root.selectSlot(root.activeWorkspace(), root.slotIndex(Number(value))) }
    function cycleSlot(value: string): string { return root.cycleSlot(root.activeWorkspace(), Number(value)) }
    function taskbarNext(): string { return root.taskbarCycle(root.activeWorkspace(), 1) }
    function taskbarPrev(): string { return root.taskbarCycle(root.activeWorkspace(), -1) }
    function focusHistoryBack(): string { return root.focusHistory(root.activeWorkspace(), -1) }
    function focusHistoryForward(): string { return root.focusHistory(root.activeWorkspace(), 1) }
    function moveActiveBy(value: string): string { return root.moveActiveBy(root.activeWorkspace(), Number(value)) }
    function moveActiveToSlot(value: string): string { return root.moveActiveToSlot(root.activeWorkspace(), root.slotIndex(Number(value))) }
    function closeActive(): string { return root.closeActiveClient() }
    function reloadPinned(): string { root.reloadPinned(); return "ok" }
    function selectPinnedSlot(): string { return root.selectPinnedSlot() }
    function selectAddress(value: string): string { return root.selectAddress(value) }
    function selectedSlotIndex(): string { return String(root.selectedFor(root.activeWorkspace())) }
    function toggleSidebar(): string { return root.toggleSidebar() }
    function sidebarVisible(): string { return String(root.sidebarVisible) }
    function toggleSnow(): string { return root.toggleSnow() }
    function snowEnabled(): string { return String(root.snowEnabled) }
    function snowSettings(): string { var d = ({ enabled: root.snowEnabled }); for (var k in root.snowSettings) d[k] = root.snowSettings[k]; return JSON.stringify(d) }
    function setSnow(key: string, value: string): string { return root.setSnowSetting(key, value) }
  }

  FileView {
    id: pinnedFile
    path: "/tmp/omarchy-splitstack-pinned.json"
    watchChanges: true
    printErrors: false
    onLoaded: root.loadPinned(text())
    onLoadFailed: root.loadPinned("{}")
  }

  function loadPinned(raw) {
    var parsed
    try { parsed = JSON.parse(String(raw || "{}")) } catch (e) { parsed = ({}) }
    pinnedByWorkspace = parsed
  }

  function reloadPinned() { pinnedFile.reload() }

  function scheduleSync() { syncDebounce.restart() }

  Connections {
    target: Hyprland
    function onRawEvent(event) {
      var name = String(event && event.name ? event.name : "")
      if (name === "openwindow") root.addClientFromEvent(event)
      else if (name === "closewindow") root.handleCloseWindowEvent(event)
      else if (name === "activewindowv2") {
        var address = String(root.eventParts(event, 1)[0] || "").trim()
        var client = root.clientForAddress(address)
        // Echoes of taskbar-initiated focus were already applied optimistically.
        if (address && !root.consumePendingFocus(address) && client) {
          var ws = Number(client.workspace.id)
          root.setActiveFor(ws, address)
          root.recordFocus(ws, address)
          var slot = root.slotForAddress(ws, address)
          if (slot >= 0) root.setSelectedFor(ws, slot)
        }
      }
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

  Variants {
    model: Quickshell.screens

    delegate: Component {
      PanelWindow {
        id: panel
        required property var modelData
        readonly property int panelWs: {
          var monitor = Hyprland.monitorFor(modelData)
          return monitor && monitor.activeWorkspace ? Number(monitor.activeWorkspace.id) : 0
        }
        readonly property int slotCount: root.slotCountFor(panelWs)
        readonly property int selectedSlot: root.selectedFor(panelWs)
        readonly property string pinnedAddress: root.pinnedAddressFor(panelWs)

        screen: modelData
        visible: root.sidebarVisible
        anchors { top: true; bottom: true; right: true }
        implicitWidth: Style.space(244)
        color: Color.bar.background
        surfaceFormat.opaque: false
        exclusionMode: ExclusionMode.Auto
        WlrLayershell.namespace: "mik-open-clients"
        WlrLayershell.layer: WlrLayer.Top

        Column {
          id: bottomStack
          anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
          Components.MediaPlayer { width: parent.width }
          Components.SidebarDock { width: parent.width }
        }

        Flickable {
          id: slotsFlick
          anchors { left: parent.left; right: parent.right; top: parent.top; bottom: bottomStack.top }
          contentWidth: width
          contentHeight: slotsColumn.implicitHeight
          clip: true
          // Not drag-flickable: dragging rows moves clients between slots.
          interactive: false
          boundsBehavior: Flickable.StopAtBounds

          Behavior on contentY {
            NumberAnimation { id: scrollAnim; duration: 180; easing.type: Easing.OutCubic }
          }

          function maxY() { return Math.max(0, contentHeight - height) }
          function scrollBy(dy) {
            contentY = Math.max(0, Math.min(maxY(), contentY + dy))
          }
          // Bring the selected slot into view whenever selection changes.
          function revealSlot(index) {
            var item = slotsRepeater.itemAt(index)
            if (!item) return
            var top = item.y
            var bottom = item.y + item.height
            if (top < contentY) contentY = top
            else if (bottom > contentY + height) contentY = Math.min(maxY(), bottom - height)
          }
          Connections {
            target: panel
            function onSelectedSlotChanged() { Qt.callLater(slotsFlick.revealSlot, panel.selectedSlot) }
          }
          onHeightChanged: Qt.callLater(revealSlot, panel.selectedSlot)

          Column {
            id: slotsColumn
            width: parent.width

            Repeater {
              id: slotsRepeater
              model: panel.slotCount
              Rectangle {
                id: slot
                required property int index
                readonly property var rows: root.rowsForSlot(panel.panelWs, index)
                readonly property real rowHeight: Style.space(46)
                height: Math.max(Style.space(58), rowHeight * Math.max(1, rows.length) + Style.space(12))
                width: parent.width
                readonly property bool isSelected: panel.selectedSlot === index
                readonly property bool isPinned: {
                  if (!panel.pinnedAddress) return false
                  var normPinned = root.normalizeAddress(panel.pinnedAddress)
                  for (var i = 0; i < rows.length; i++)
                    if (root.normalizeAddress(rows[i].address) === normPinned) return true
                  return false
                }
                color: Color.bar.background
                border.width: 0

                Rectangle {
                  visible: slot.isSelected || slot.isPinned
                  anchors.fill: parent
                  anchors.leftMargin: 44
                  gradient: Gradient {
                    orientation: Gradient.Horizontal
                    GradientStop { position: 0.0; color: "transparent" }
                    GradientStop {
                      position: 0.5
                      color: slot.isPinned
                        ? Qt.rgba(0.88, 0.69, 0.41, slot.isSelected ? 0.22 : 0.12)
                        : Qt.rgba(Color.accent.r, Color.accent.g, Color.accent.b, 0.10)
                    }
                    GradientStop { position: 1.0; color: "transparent" }
                  }
                }

                Rectangle {
                  visible: slot.isSelected || slot.isPinned
                  anchors { left: parent.left; right: parent.right; top: parent.top }
                  height: Style.space(2)
                  color: slot.isPinned ? root.yellowColor : Color.accent
                }
                Rectangle {
                  visible: slot.isSelected || slot.isPinned
                  anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
                  height: Style.space(2)
                  color: slot.isPinned ? root.yellowColor : Color.accent
                }

                TapHandler { acceptedButtons: Qt.LeftButton; onTapped: root.selectSlot(panel.panelWs, slot.index) }

                Row {
                  anchors.fill: parent
                  anchors.leftMargin: 7
                  anchors.rightMargin: 7
                  spacing: slot.rows.length ? 1 : Style.space(20)

                  Text {
                    id: slotNumber
                    width: Style.space(33)
                    anchors.verticalCenter: parent.verticalCenter
                    text: slot.isPinned ? "X" : String(slot.index + 1)
                    color: slot.isPinned ? root.yellowColor : Color.accent
                    font.family: Style.font.family
                    font.pixelSize: Style.font.title
                    font.weight: Font.Bold
                    horizontalAlignment: Text.AlignHCenter
                    HoverHandler { id: numberHover }
                    PanelToolTip {
                      visible: numberHover.hovered && text !== ""
                      text: root.slotHotkeyHint(slot.index, slot.isPinned)
                    }
                  }
                  Column {
                    width: parent.width - slotNumber.width - parent.spacing
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: Style.space(0)
                    Text {
                      visible: !slot.rows.length
                      width: parent.width
                      height: slot.rowHeight
                      text: "—"
                      color: Color.bar.text
                      opacity: 0.45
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
                        readonly property bool isPinnedClient: Boolean(panel.pinnedAddress && root.isSameAddress(client.address, panel.pinnedAddress))
                        width: parent.width
                        height: slot.rowHeight
                        Components.ClientIcon {
                          id: iconTile
                          anchors.left: parent.left
                          anchors.verticalCenter: parent.verticalCenter
                          width: clientRow.height
                          height: clientRow.height
                          client: clientRow.client
                          onIconCropped: function(address, originalSource, cachedPath) {
                            root.setCroppedIcon(address, originalSource, cachedPath)
                          }
                        }
                        Text {
                          anchors.left: iconTile.right
                          anchors.leftMargin: 4
                          anchors.right: parent.right
                          anchors.verticalCenter: parent.verticalCenter
                          text: String(clientRow.client.title || clientRow.client.class || "?")
                          color: clientRow.isPinnedClient ? root.yellowColor : Color.bar.text
                          font.family: Style.font.family
                          font.pixelSize: Style.font.body
                          elide: Text.ElideRight
                          maximumLineCount: 1
                        }
                        Drag.active: dragHandler.active; Drag.source: clientRow; Drag.keys: ["open-client-slot"]
                        DragHandler { id: dragHandler; target: null }
                        HoverHandler { cursorShape: Qt.PointingHandCursor }
                        TapHandler { acceptedButtons: Qt.LeftButton; onTapped: root.focusClient(clientRow.client) }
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
                  onDropped: function(drop) { if (drop.source) root.moveClientToSlot(panel.panelWs, drop.source.client, slot.index) }
                }
              }
            }
          }

        }

        // Wheel scrolls the list; Shift+wheel cycles the selected slot.
        MouseArea {
          anchors.fill: slotsFlick
          acceptedButtons: Qt.NoButton
          onWheel: function(wheel) {
            var delta = wheel.angleDelta.y || wheel.angleDelta.x || wheel.pixelDelta.y
            if (!delta) return
            if (wheel.modifiers & Qt.ShiftModifier) root.scrollSlots(panel.panelWs, delta)
            else if (wheel.pixelDelta.y && !wheel.angleDelta.y) slotsFlick.scrollBy(-wheel.pixelDelta.y)
            else slotsFlick.scrollBy(-delta / 120 * Style.space(58))
            wheel.accepted = true
          }
        }

        Rectangle {
          visible: slotsFlick.contentHeight > slotsFlick.height
          anchors.right: slotsFlick.right
          anchors.rightMargin: Style.space(2)
          y: slotsFlick.y + slotsFlick.visibleArea.yPosition * slotsFlick.height
          width: Style.space(3)
          height: Math.max(Style.space(20), slotsFlick.visibleArea.heightRatio * slotsFlick.height)
          radius: width / 2
          color: Color.accent
          opacity: scrollAnim.running ? 0.7 : 0.25
          Behavior on opacity { NumberAnimation { duration: 250 } }
        }
      }
    }
  }
}
