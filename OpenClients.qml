import QtQuick
import QtQuick.Effects
import QtQuick.Shapes
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Services.SystemTray
import Quickshell.Wayland
import qs.Commons
import qs.Ui
import "lib/SlotMoves.js" as SlotMoves
import "lib/ClientIcons.js" as ClientIcons
import "lib/FocusHistory.js" as FocusHistory
import "lib/PlayerSource.js" as PlayerSource
import "lib/SnowState.js" as SnowState
import "lib/SplitColor.js" as SplitColor
import "lib/TaskbarMode.js" as TaskbarMode
import "components" as Components
import "state" as State

Item {
  id: root

  // Flat list of every mapped, non-hidden client across all workspaces.
  property var clients: []
  // Per-workspace taskbar state (keyed by workspace id as a string).
  property var slotsByWorkspace: ({})
  property var selectedSlotByWorkspace: ({})
  // Whether splitstack's tray click-off mouse bind is enabled.
  property bool trayClickWatch: false
  onSelectedSlotByWorkspaceChanged: {
    syncTrayClickWatch(false)
    syncTrayBlur()
  }
  property var pinnedByWorkspace: ({})
  property var historyByWorkspace: ({})
  property var activeByWorkspace: ({})
  property var closingAddresses: ({})
  // Addresses the taskbar just asked Hyprland to focus. Each incoming focus
  // event resolves one entry (echo) instead of moving the selection.
  property var pendingFocus: []
  property string lastSnapshot: ""
  // Windows parked on the hidden special:tray workspace (shown in the tray row).
  property var trayClients: []
  // Keyboard cursor over tray entries (tray items first, then parked windows);
  // -1 until a tray program has been selected.
  property int trayHighlight: -1
  readonly property string trayWorkspaceName: "special:tray"
  readonly property int traySlot: SlotMoves.TRAY_SLOT
  readonly property int trayItemTotal: {
    var values = SystemTray.items.values || []
    var n = 0
    for (var i = 0; i < values.length; i++)
      if (values[i].status !== Status.Passive) n++
    return n
  }
  onTrayItemTotalChanged: clampTrayHighlight()
  signal trayActivateRequested(int ws, int index)
  // Hyprland submap (defined in bindings.lua) active while a tray menu is open.
  readonly property string trayMenuSubmap: "tray-menu"
  // Marks the split window: its slot, and its border through splitstack.
  readonly property color splitColor: {
    var c = SplitColor.opposite(Color.accent)
    return Qt.rgba(c.r, c.g, c.b, 1)
  }
  onSplitColorChanged: splitColorTimer.restart()
  // Sidebar background = theme bar color + a black layer at dimOpacity on top.
  // sidebarBackground is the flattened equivalent for parts that blend into it.
  // Scales with theme brightness: light themes get a faint dim, dark themes a stronger one.
  readonly property real bgLuminance: 0.2126 * Color.bar.background.r + 0.7152 * Color.bar.background.g + 0.0722 * Color.bar.background.b
  readonly property real dimOpacity: 0.30 - (0.30 - 0.05) * bgLuminance
  readonly property color sidebarBackground: Qt.tint(Color.bar.background, Qt.rgba(0, 0, 0, dimOpacity))
  // Darker than both the bar and the dimmed sidebar so the spaces/slots divider reads as a groove.
  readonly property color separatorColor: Qt.tint(Color.bar.background, Qt.rgba(0, 0, 0, Math.min(1, dimOpacity + 0.25)))
  // Mirrors Hyprland's animations:enabled so UI transitions follow the global setting.
  property bool animationsEnabled: false

  Process {
    id: animationsQuery
    command: ["hyprctl", "getoption", "animations:enabled", "-j"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        try {
          var opt = JSON.parse(text)
          root.animationsEnabled = opt.bool !== undefined ? !!opt.bool : Number(opt.int) !== 0
        } catch (e) {}
      }
    }
  }

  function refreshAnimationsEnabled() {
    if (!animationsQuery.running) animationsQuery.running = true
  }

  // ---- Visual snow -------------------------------------------------------

  readonly property string snowStateDir: Quickshell.env("HOME") + "/.cache/omarchy/open-clients"
  property bool snowEnabled: true
  property var snowSettings: ({ intensity: 0.12, grain: 2, fps: 24, mono: true })
  property bool snowLoaded: false

  function normalizeSnowValue(key, value) {
    return SnowState.normalizeValue(key, value)
  }

  function toggleSnow() {
    snowEnabled = !snowEnabled
    return snowEnabled ? "on" : "off"
  }

  function setSnowSetting(key, value) {
    key = String(key || "").trim()
    if (key === "enabled") {
      snowEnabled = SnowState.normalizeBool(value)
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
    var state = SnowState.parseState(raw)
    snowSettings = state.settings
    snowEnabled = state.enabled
    snowLoaded = true
  }

  function saveSnow() {
    if (!snowLoaded) return
    snowSaveDebounce.pending = SnowState.serializeSettings(snowSettings)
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

  // ---- Taskbar mode ------------------------------------------------------

  // Full shows the sidebar, Overlay only shows the segment a stepping shortcut
  // works on, Hidden shows nothing and ignores taskbar shortcuts.
  property string taskbarMode: TaskbarMode.FULL
  property int overlayTimeout: TaskbarMode.DEFAULT_TIMEOUT
  property bool taskbarLoaded: false
  readonly property bool sidebarVisible: taskbarLoaded && taskbarMode === TaskbarMode.FULL
  property bool settingsOpen: false

  property string overlaySegment: ""
  property int overlayWs: 0
  property bool overlayHovered: false

  onOverlayHoveredChanged: syncOverlayTimer()
  readonly property bool popupOpen: State.TaskbarWindows.anyOpen
  onPopupOpenChanged: syncOverlayTimer()

  // The only outside-click handling of the taskbar, for all its windows.
  HyprlandFocusGrab {
    active: State.TaskbarWindows.grabbing
    windows: State.TaskbarWindows.windows
    onCleared: State.TaskbarWindows.dismiss()
  }

  function setTaskbarMode(mode) {
    mode = String(mode || "").trim()
    if (!TaskbarMode.isMode(mode)) return "error: unknown mode (full|overlay|hidden)"
    if (mode === taskbarMode) return mode
    if (activeTrayMenu) activeTrayMenu.close()
    hideOverlay()
    taskbarMode = mode
    saveTaskbar()
    return mode
  }

  function toggleSidebar() {
    return setTaskbarMode(TaskbarMode.toggled(taskbarMode))
  }

  function setOverlayTimeout(ms) {
    overlayTimeout = TaskbarMode.clampTimeout(Number(ms))
    saveTaskbar()
    return String(overlayTimeout)
  }

  function openSettings() {
    State.TaskbarWindows.dismiss()
    hideOverlay()
    settingsOpen = true
    return "opened"
  }

  // Entry point for keyboard shortcuts; mouse interaction bypasses it.
  function shortcut(action, run) {
    if (!TaskbarMode.allows(taskbarMode, action)) return "disabled"
    var segment = TaskbarMode.segmentFor(taskbarMode, action)
    // Shown first: a tray menu needs its panel mapped to open.
    if (segment) showOverlay(segment, action === "cycleSlot" ? cycleWorkspace() : activeWorkspace())
    return run()
  }

  function showOverlay(segment, ws) {
    if (segment !== "tray" && activeTrayMenu) activeTrayMenu.close()
    overlayWs = ws
    overlaySegment = segment
    syncOverlayTimer()
  }

  function hideOverlay() {
    if (!overlaySegment) return "none"
    if (activeTrayMenu) activeTrayMenu.close()
    overlaySegment = ""
    overlayHovered = false
    syncOverlayTimer()
    return "hidden"
  }

  function syncOverlayTimer() {
    if (!overlaySegment || overlayHovered || popupOpen) overlayTimer.stop()
    else overlayTimer.restart()
  }

  Timer {
    id: overlayTimer
    interval: root.overlayTimeout
    onTriggered: root.hideOverlay()
  }

  function loadTaskbar(raw) {
    var state = TaskbarMode.parse(raw)
    taskbarMode = state.mode
    overlayTimeout = state.overlayTimeout
    taskbarLoaded = true
  }

  function saveTaskbar() {
    if (taskbarLoaded) taskbarSaveDebounce.restart()
  }

  Timer {
    id: taskbarSaveDebounce
    interval: 250
    onTriggered: taskbarMkdir.running = true
  }

  Process {
    id: taskbarMkdir
    command: ["mkdir", "-p", root.snowStateDir]
    onExited: taskbarFile.setText(TaskbarMode.serialize(root.taskbarMode, root.overlayTimeout))
  }

  FileView {
    id: taskbarFile
    path: root.snowStateDir + "/taskbar.json"
    printErrors: false
    atomicWrites: true
    onLoaded: root.loadTaskbar(text())
    onLoadFailed: if (!root.taskbarLoaded) root.loadTaskbar("{}")
  }

  Components.SettingsWindow { service: root }

  // ---- Client icons -------------------------------------------------------

  readonly property string desktopIconsScript: Quickshell.env("HOME") + "/.config/omarchy/plugins/mik.open-clients/scripts/desktop-icons.py"
  readonly property string clientIconsScript: Quickshell.env("HOME") + "/.config/omarchy/plugins/mik.open-clients/scripts/client-icons.py"
  // Shortest time between two searches for a client whose title keeps changing.
  readonly property int iconRetryInterval: 10000
  readonly property string iconBackground: bgLuminance > 0.5 ? "light" : "dark"
  onIconBackgroundChanged: runIconCommand("load", {})
  // Normalized icons by "class|initialClass", as printed by client-icons.py.
  property var iconsByKey: ({})
  property bool iconsLoaded: false
  // Everything below is keyed by normalized window address.
  property var titlesByAddress: ({})
  property var iconMisses: ({})
  property var iconSearches: ({})
  property var launchersByAddress: ({})
  property var iconCommands: []
  property var activeIconCommand: null
  readonly property bool iconsRefreshing: [activeIconCommand].concat(iconCommands).some(function(command) {
    return command && command.name === "refresh"
  })
  property bool iconRefreshFailed: false
  property var failedImages: ({})
  property var imagesToRestore: []
  // Maps normalized window address -> provisional launch record matched at openwindow.
  property var pendingDesktopByAddress: ({})
  // Tracks already-seen window addresses and probed PIDs across hyprctl refreshes.
  property var knownAddresses: ({})
  property var probedPids: ({})
  property var queuedProbePids: []
  property var queuedDesktopRefs: []

  function titleFor(client) {
    var title = titlesByAddress[normalizeAddress(client.address)]
    return String((title === undefined ? client.title : title) || client.class || "")
  }

  // Empty while the icon is being looked up, so nothing is swapped on screen.
  function iconSourceFor(client) {
    var entry = ClientIcons.iconEntry(iconsByKey, client)
    if (entry) return ClientIcons.imageUrl(entry)
    return iconMisses[normalizeAddress(client.address)] ? Quickshell.iconPath("application-x-executable") : ""
  }

  // Titles change often, so they are updated in place instead of replacing the clients.
  function updateTitles(live) {
    var next = ClientIcons.updatedTitles(titlesByAddress, live, normalizeAddress)
    if (next === titlesByAddress) return
    titlesByAddress = next
    clients.concat(trayClients).forEach(function(client) {
      var title = next[normalizeAddress(client.address)]
      if (title !== undefined) client.title = title
    })
    findMissingIcons()
  }

  // One search at a time: finishIconCommand looks again for whatever changed meanwhile.
  function findMissingIcons() {
    var searching = activeIconCommand && activeIconCommand.name === "find"
      || iconCommands.some(function(command) { return command.name === "find" })
    if (!iconsLoaded || searching) return
    var requests = []
    var addresses = []
    var delays = []
    var now = Date.now()
    clients.concat(trayClients).forEach(function(client) {
      var entry = ClientIcons.iconEntry(iconsByKey, client)
      if (client.provisional || entry && !entry.outdated) return
      var address = normalizeAddress(client.address)
      var request = ClientIcons.searchRequest(client, launchersByAddress[address])
      var record = ClientIcons.searchRecord(request, now)
      var delay = ClientIcons.searchDelay(iconSearches[address], record, iconRetryInterval)
      if (delay > 0) delays.push(delay)
      if (delay !== 0) return
      iconSearches[address] = record
      requests.push(request)
      addresses.push(address)
    })
    iconRetryTimer.stop()
    if (delays.length) {
      iconRetryTimer.interval = Math.min.apply(null, delays)
      iconRetryTimer.start()
    }
    if (requests.length) runIconCommand("find", { clients: requests }, addresses)
  }

  // Finds every icon again except the hand-picked ones. The current icons stay until then.
  function refreshIcons() {
    if (iconsRefreshing) return
    iconRefreshFailed = false
    var searchable = clients.concat(trayClients).filter(function(client) { return !client.provisional })
    var addresses = searchable.map(function(client) { return normalizeAddress(client.address) })
    var requests = searchable.map(function(client, index) {
      return ClientIcons.searchRequest(client, launchersByAddress[addresses[index]])
    })
    runIconCommand("refresh", { clients: requests, broken: Object.keys(failedImages) }, addresses)
  }

  // Searches the latest title once the wait is over, even if nothing else happens.
  Timer {
    id: iconRetryTimer
    onTriggered: root.findMissingIcons()
  }

  // Commands run one at a time, in order.
  function runIconCommand(name, request, addresses) {
    iconCommands = iconCommands.concat([{ name: name, request: request, addresses: addresses || [] }])
    startIconCommand()
  }

  function startIconCommand() {
    if (activeIconCommand || !iconCommands.length) return
    activeIconCommand = iconCommands[0]
    iconCommands = iconCommands.slice(1)
    var request = Object.assign({ background: iconBackground }, activeIconCommand.request)
    clientIconsProcess.command = ["python3", clientIconsScript, activeIconCommand.name, JSON.stringify(request)]
    clientIconsProcess.running = true
  }

  function finishIconCommand(raw) {
    var command = activeIconCommand
    activeIconCommand = null
    var icons = null
    try { icons = JSON.parse(raw).icons } catch (error) {}
    var refresh = command.name === "refresh"
    if (icons) {
      var partial = refresh || command.name === "find" || command.name === "pick"
      iconsByKey = partial
        ? ClientIcons.mergeIcons(iconsByKey, icons, command.request.clients || [], refresh) : icons
    }
    if (!icons && command.name === "pick")
      Quickshell.execDetached(["notify-send", "Open Clients", "That icon could not be used. Choose another one."])
    if (command.addresses.length) {
      var misses = Object.assign({}, iconMisses)
      command.addresses.forEach(function(address) { misses[address] = true })
      iconMisses = misses
    }
    if (command.name !== "find") {
      if (command.name === "load") iconsLoaded = true
      iconSearches = ({})
    }
    if (refresh) {
      iconRefreshFailed = !icons
      if (icons) failedImages = ({})
      command.addresses.forEach(function(address, index) {
        iconSearches[address] = ClientIcons.searchRecord(command.request.clients[index], Date.now())
      })
    }
    findMissingIcons()
    startIconCommand()
  }

  Process {
    id: clientIconsProcess
    command: []
    stdout: StdioCollector { id: clientIconsOut; waitForEnd: true }
    onExited: root.finishIconCommand(clientIconsOut.text)
  }

  // A cached image is gone. Several can fail at once, so they are restored together,
  // and each image only once, so a broken one cannot cause endless reloads.
  function handleIconFailed(client) {
    var entry = ClientIcons.iconEntry(iconsByKey, client)
    if (!entry || failedImages[entry.image]) return
    failedImages[entry.image] = true
    imagesToRestore.push(entry.image)
    Qt.callLater(restoreFailedIcons)
  }

  // Dropping the entries first makes the images reload, as their paths stay the same.
  function restoreFailedIcons() {
    var next = ({})
    for (var key in iconsByKey)
      if (imagesToRestore.indexOf(iconsByKey[key].image) < 0) next[key] = iconsByKey[key]
    imagesToRestore = []
    iconsByKey = next
    runIconCommand("load", {})
  }

  // A launcher is one more hint for the finder; it never replaces an icon.
  function offerLauncher(client, launch) {
    if (!launch || (!launch.icon && !launch.iconFile)) return
    launchersByAddress[normalizeAddress(client.address)] = launch
    findMissingIcons()
  }

  function applyDesktopLaunch(launch) {
    if (!launch || (!launch.icon && !launch.iconFile)) return
    ClientIcons.recordPendingLaunch(launch, Date.now())
    clients.concat(trayClients).forEach(function(client) {
      if (ClientIcons.findExactLaunchMatch(client, launch)) offerLauncher(client, launch)
    })
  }

  function handleDesktopWatchLine(line) {
    var trimmed = String(line || "").trim()
    if (!trimmed) return
    var parsed
    try { parsed = JSON.parse(trimmed) } catch (e) { return }
    applyDesktopLaunch(parsed)
  }

  Process {
    id: desktopLaunchWatcher
    command: ["python3", root.desktopIconsScript, "watch"]
    stdout: SplitParser {
      onRead: function(line) { root.handleDesktopWatchLine(line) }
    }
    onExited: {
      if (!desktopWatchRestartTimer.running) desktopWatchRestartTimer.restart()
    }
  }

  Timer {
    id: desktopWatchRestartTimer
    interval: 5000
    repeat: false
    onTriggered: if (!desktopLaunchWatcher.running) desktopLaunchWatcher.running = true
  }

  function queuePidProbe(pids) {
    if (!pids || !pids.length) return
    var next = queuedProbePids.slice()
    for (var i = 0; i < pids.length; i++) {
      var p = String(pids[i])
      if (p && next.indexOf(p) < 0) next.push(p)
    }
    queuedProbePids = next
    if (!pidProbeProcess.running) flushPidProbeQueue()
  }

  function flushPidProbeQueue() {
    if (pidProbeProcess.running || !queuedProbePids.length) return
    var batch = queuedProbePids.slice(0, 24)
    queuedProbePids = queuedProbePids.slice(batch.length)
    pidProbeProcess.command = ["python3", root.desktopIconsScript, "probe-pids"].concat(batch)
    pidProbeProcess.running = true
  }

  function handlePidProbeResult(raw) {
    var parsed
    try { parsed = JSON.parse(String(raw || "{}")) } catch (e) { return }
    var all = clients.concat(trayClients)
    for (var i = 0; i < all.length; i++) {
      var client = all[i]
      var pidStr = String(client.pid || "")
      if (!pidStr || !Object.prototype.hasOwnProperty.call(parsed, pidStr)) continue
      var probe = parsed[pidStr]
      if (!ClientIcons.shouldAcceptPidAttribution(client, probe)) continue
      offerLauncher(client, probe)
    }
  }

  Process {
    id: pidProbeProcess
    command: []
    stdout: StdioCollector { id: pidProbeOut; waitForEnd: true }
    onExited: function(exitCode) {
      if (exitCode === 0) root.handlePidProbeResult(pidProbeOut.text)
      if (root.queuedProbePids.length) root.flushPidProbeQueue()
    }
  }

  function registerDesktopLaunchRef(desktopRef) {
    var ref = String(desktopRef || "").trim()
    if (!ref) return "error: desktop entry required"
    queuedDesktopRefs = queuedDesktopRefs.concat([ref])
    if (!desktopResolveProcess.running) flushDesktopResolveQueue()
    return "ok"
  }

  function flushDesktopResolveQueue() {
    if (desktopResolveProcess.running || !queuedDesktopRefs.length) return
    var nextRef = queuedDesktopRefs[0]
    queuedDesktopRefs = queuedDesktopRefs.slice(1)
    desktopResolveProcess.command = ["python3", root.desktopIconsScript, "resolve-desktop", nextRef]
    desktopResolveProcess.running = true
  }

  Process {
    id: desktopResolveProcess
    command: []
    stdout: StdioCollector { id: desktopResolveOut; waitForEnd: true }
    onExited: function(exitCode) {
      if (exitCode === 0) root.handleDesktopWatchLine(desktopResolveOut.text)
      if (root.queuedDesktopRefs.length) root.flushDesktopResolveQueue()
    }
  }

  // The newest data of a client: an open menu may hold one without its initialClass.
  function liveClient(client) {
    return clients.concat(trayClients).find(function(other) { return isSameAddress(other.address, client.address) }) || client
  }

  function pickIconForPair(clientClass, initialClass, icon) {
    var pair = { class: clientClass, initialClass: initialClass, icon: String(icon || "").trim() }
    if (!ClientIcons.clientKey(pair)) return "error: class or initialClass required"
    if (!pair.icon) return "error: icon required"
    runIconCommand("pick", pair)
    return "ok"
  }

  function unpickIconForPair(clientClass, initialClass) {
    var pair = { class: clientClass, initialClass: initialClass }
    var entry = ClientIcons.iconEntry(iconsByKey, pair)
    if (!entry || entry.kind !== "picked") return "not found"
    runIconCommand("unpick", pair)
    return "ok"
  }

  // ---- Tray state ---------------------------------------------------------

  function trayItemCount() { return trayItemTotal }

  function trayEntryCount() { return trayItemCount() + trayClients.length }

  function clampTrayHighlight() {
    var count = trayEntryCount()
    if (!count) {
      trayHighlight = -1
      hideTrayPreview(true)
      return
    }
    if (trayHighlight >= count) trayHighlight = count - 1
  }

  function isTrayClient(client) {
    return !!client && String(client.workspace && client.workspace.name) === trayWorkspaceName
  }

  function trayClientForAddress(address) {
    var target = normalizeAddress(address)
    for (var i = 0; i < trayClients.length; i++)
      if (normalizeAddress(trayClients[i].address) === target) return trayClients[i]
    return null
  }

  // Suppresses a single focus-return activewindowv2 echo (when closing a tray
  // menu via SUPER+[ / ] or hiding a parked-window preview while staying in
  // the tray) so Hyprland doesn't overwrite traySlot selection.
  property int trayFocusGuardWs: 0
  property string trayFocusGuardAddress: ""
  property double trayFocusGuardUntil: 0

  function guardTrayFocus(ws, address, ttlMs) {
    trayFocusGuardWs = Number(ws)
    trayFocusGuardAddress = normalizeAddress(address)
    trayFocusGuardUntil = Date.now() + (ttlMs || 400)
  }

  function consumeTrayFocusGuard(ws, address) {
    if (!trayFocusGuardUntil) return false
    if (Date.now() > trayFocusGuardUntil) {
      trayFocusGuardWs = 0
      trayFocusGuardAddress = ""
      trayFocusGuardUntil = 0
      return false
    }
    if (Number(ws) !== trayFocusGuardWs) return false
    if (trayFocusGuardAddress && normalizeAddress(address) !== trayFocusGuardAddress) return false
    trayFocusGuardWs = 0
    trayFocusGuardAddress = ""
    trayFocusGuardUntil = 0
    return true
  }

  // SUPER + [ / ]: step the highlighted tray program without auto-opening its
  // menu. Parked windows still preview on the workspace while selected.
  function stepTray(ws, direction) {
    var count = trayEntryCount()
    if (!count) return "empty"
    if (activeTrayMenu) {
      var active = activeClientFor(ws)
      guardTrayFocus(ws, active ? active.address : "", 400)
      activeTrayMenu.close()
    }
    var index = SlotMoves.cycleIndex(trayHighlight, direction, count)
    trayHighlight = index
    setSelectedFor(ws, traySlot)
    var items = trayItemCount()
    if (index >= items) {
      showTrayPreview(ws, trayClients[index - items].address)
      return "tray " + index
    }
    hideTrayPreview(true, true)
    return "tray " + index
  }

  // SUPER + \: open the selected tray program's menu (or toggle it closed),
  // activate menu-less tray apps directly, or restore a parked window.
  function openTrayMenu(ws) {
    if (activeTrayMenu) {
      activeTrayMenu.close()
      return "closed"
    }
    var count = trayEntryCount()
    if (!count) return "empty"
    var index = trayHighlight
    if (index < 0 || index >= count) {
      if (selectedFor(ws) !== traySlot) return "no selection"
      index = 0
      trayHighlight = 0
    }
    var items = trayItemCount()
    if (index >= items) return restoreFromTray(trayClients[index - items].address)
    hideTrayPreview(true, true)
    // Replacing an open popup makes Hyprland refocus a window, which must not
    // take the selection from the tray: that would close its menu again.
    if (State.TaskbarWindows.grabbing) guardTrayFocus(ws, "", 400)
    trayMenuRequested(ws, index)
    if (activeTrayMenu) setSelectedFor(ws, traySlot)
    return activeTrayMenu ? "menu" : "activated"
  }

  function activateTraySelection(ws) {
    var count = trayEntryCount()
    if (!count) return "empty"
    var index = trayHighlight
    if (index < 0 || index >= count) return "no selection"
    var items = trayItemCount()
    if (index >= items) return restoreFromTray(trayClients[index - items].address)
    if (activeTrayMenu) activeTrayMenu.close()
    trayActivateRequested(ws, index)
    return "activated"
  }

  // ---- parked-window preview ------------------------------------------------

  // The parked window shown while highlighted. It stays listed in trayClients
  // (see loadClients) and never enters a slot.
  property string trayPreviewAddress: ""
  property int trayPreviewWs: 0
  property string trayPreviewReturn: ""

  function isTrayPreview(address) {
    return trayPreviewAddress !== "" && normalizeAddress(address) === trayPreviewAddress
  }

  function showTrayPreview(ws, address) {
    var target = normalizeAddress(address)
    if (target === trayPreviewAddress) return "preview"
    var returnTo = trayPreviewAddress ? trayPreviewReturn : ""
    if (!trayPreviewAddress) {
      var active = activeClientFor(ws)
      returnTo = active ? normalizeAddress(active.address) : ""
    }
    hideTrayPreview(false)
    trayPreviewAddress = target
    trayPreviewWs = ws
    trayPreviewReturn = returnTo
    Quickshell.execDetached(["sh", "-c",
      "hyprctl dispatch \"$1\" >/dev/null && hyprctl dispatch \"$2\" >/dev/null && hyprctl dispatch \"$3\" >/dev/null", "sh",
      "hl.dsp.window.move({ workspace = '" + ws + "', follow = false, window = 'address:" + target + "' })",
      "function() require('splitstack').set_visible(" + ws + ", '" + target + "') end",
      "hl.dsp.focus({ window = 'address:" + target + "' })"])
    return "preview"
  }

  // Sends the previewed window back to the tray. `restore` brings back the
  // window that was visible before the preview (when nothing else takes over).
  function hideTrayPreview(restore, keepTraySelected) {
    if (!trayPreviewAddress) return
    var target = trayPreviewAddress
    var ws = trayPreviewWs
    var returnTo = trayPreviewReturn
    trayPreviewAddress = ""
    trayPreviewReturn = ""
    var commands = [trayCommand(target)]
    if (restore) {
      commands.push("function() require('splitstack').set_visible(" + ws + ", '" + (returnTo || "none") + "') end")
      if (returnTo && clientForAddress(returnTo)) {
        if (keepTraySelected) guardTrayFocus(ws, returnTo, 500)
        commands.push("hl.dsp.focus({ window = 'address:" + returnTo + "' })")
      }
    }
    var script = commands.map(function(_, i) { return "hyprctl dispatch \"$" + (i + 1) + "\" >/dev/null" }).join(" && ")
    Quickshell.execDetached(["sh", "-c", script, "sh"].concat(commands))
  }

  // Blur: the tray lost the selection (or the workspace changed).
  function syncTrayBlur() {
    if (trayPreviewAddress && (selectedFor(trayPreviewWs) !== traySlot || activeWorkspace() !== trayPreviewWs))
      hideTrayPreview(false)
    if (activeTrayMenu && selectedFor(activeWorkspace()) !== traySlot) activeTrayMenu.close()
  }

  // The TraySlot whose menu is open; keys in the tray-menu submap drive it.
  property var activeTrayMenu: null
  property bool traySubmapOn: false
  signal trayMenuRequested(int ws, int index)

  // Coalesced: moving the highlight closes one menu and opens the next in the
  // same turn, and separate dispatches could land out of order.
  function syncTraySubmap() {
    var on = !!activeTrayMenu
    if (on === traySubmapOn) return
    traySubmapOn = on
    Quickshell.execDetached(["hyprctl", "dispatch",
      "hl.dsp.submap('" + (on ? trayMenuSubmap : "reset") + "')"])
  }

  function trayMenuOpenChanged(slot, open) {
    if (open) {
      if (activeTrayMenu && activeTrayMenu !== slot) activeTrayMenu.close()
      activeTrayMenu = slot
    } else if (activeTrayMenu === slot) {
      activeTrayMenu = null
    }
    Qt.callLater(syncTraySubmap)
  }

  function trayMenuKey(action, value) {
    var menu = activeTrayMenu
    if (!menu) {
      traySubmapOn = true
      syncTraySubmap()
      return "closed"
    }
    if (action === "move") return menu.menuMove(Number(value) < 0 ? -1 : 1)
    if (action === "activate") return menu.menuActivate()
    if (action === "back") return menu.menuBack()
    menu.close()
    return "closed"
  }

  // Moving a grouped window moves its whole group, so ungroup it first.
  function trayCommand(address) {
    var target = normalizeAddress(address)
    return "function() require('splitstack').ungroup('" + target + "'); hl.dispatch(hl.dsp.window.move({ workspace = '"
      + trayWorkspaceName + "', follow = false, window = 'address:" + target + "' })) end"
  }

  function sendToTray(client) {
    if (!client) return false
    var address = normalizeAddress(client.address)
    if (!/^0x[0-9a-f]+$/.test(address)) return false
    var ws = Number(client.workspace.id)
    clients = clients.filter(function(entry) { return normalizeAddress(entry.address) !== address })
    var removed = SlotMoves.removeClient(slotsFor(ws), address)
    setSlotsFor(ws, SlotMoves.trimTrailingEmptySlots(removed.slots, SlotMoves.MIN_SLOTS))
    var parked = Object.assign({}, client)
    parked.workspace = { id: -1, name: trayWorkspaceName }
    trayClients = trayClients.concat([parked])
    if (isSameAddress(pinnedAddressFor(ws), address)) clearPinned(ws)
    forgetFocus(address)
    lastSnapshot = ""
    Quickshell.execDetached(["hyprctl", "dispatch", trayCommand(address)])
    return true
  }

  function sendSelectedToTray(ws) {
    var selected = selectedFor(ws)
    if (selected === traySlot) return "tray selected"
    var rows = rowsForSlot(ws, selected)
    if (!rows.length) return "empty"
    rows.forEach(function(client) { sendToTray(client) })
    return "ok"
  }

  function selectedParkedClient(ws) {
    if (trayPreviewAddress && trayPreviewWs === ws) {
      var previewed = trayClientForAddress(trayPreviewAddress)
      if (previewed) return previewed
    }
    if (selectedFor(ws) === traySlot) {
      var offset = trayHighlight - trayItemCount()
      if (offset >= 0 && offset < trayClients.length) return trayClients[offset]
    }
    return null
  }

  function sendActiveToTray(ws) {
    if (selectedParkedClient(ws)) return "already in tray"
    var active = activeClientFor(ws)
    if (active) return sendToTray(active) ? "ok" : "client unavailable"
    Quickshell.execDetached(["hyprctl", "dispatch",
      "function() require('splitstack').ungroup(); hl.dispatch(hl.dsp.window.move({ workspace = '" + trayWorkspaceName + "', follow = false })) end"])
    return "ok"
  }

  // Bring a parked window back to the active workspace, into a slot, focused.
  // When `requestedSlot` (>= 0) is given, place it in that exact slot (moving
  // any current occupant to the nearest empty slot).
  function restoreFromTray(address, requestedSlot) {
    var parked = trayClientForAddress(address)
    if (!parked) return "not in tray"
    var target = normalizeAddress(parked.address)
    var ws = activeWorkspace()
    var client = Object.assign({}, parked)
    client.workspace = { id: ws }
    var slots = copySlots(slotsFor(ws))
    var destination
    if (requestedSlot !== undefined && requestedSlot >= 0) {
      var inserted = SlotMoves.insertAt(slots, client.address, requestedSlot)
      if (!inserted.ok) return inserted.error
      slots = inserted.slots
      destination = inserted.destination
    } else {
      destination = slotForNewClient(ws, slots)
      slots[destination].push(client.address)
    }
    // A previewed window is already here; keep it instead of sending it back.
    if (isTrayPreview(target)) {
      trayPreviewAddress = ""
      trayPreviewReturn = ""
    }
    trayClients = trayClients.filter(function(entry) { return normalizeAddress(entry.address) !== target })
    clients = clients.concat([client])
    setSlotsFor(ws, slots)
    setSelectedFor(ws, destination)
    clampTrayHighlight()
    setActiveFor(ws, target)
    recordFocus(ws, target)
    queuePendingFocus(target)
    lastSnapshot = ""
    // One shell so move, reveal and focus run in order.
    Quickshell.execDetached(["sh", "-c",
      "hyprctl dispatch \"$1\" >/dev/null && hyprctl dispatch \"$2\" >/dev/null && hyprctl dispatch \"$3\" >/dev/null", "sh",
      "hl.dsp.window.move({ workspace = '" + ws + "', follow = false, window = 'address:" + target + "' })",
      "function() require('splitstack').set_visible(" + ws + ", '" + target + "') end",
      "hl.dsp.focus({ window = 'address:" + target + "' })"])
    return "ok"
  }

  Components.VisualSnow {
    id: visualSnow
    enabled: root.snowEnabled
    settings: root.snowSettings
  }

  function slotHotkeyHint(index, pinned) {
    if (pinned) return "SUPER + Y  switch between stack and split\nSUPER + Z  unpin"
    if (index < 0 || index >= SlotMoves.MIN_SLOTS) return ""
    var key = String(index + 1)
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
    for (var i = 0; i < SlotMoves.MIN_SLOTS; i++) result.push([])
    return result
  }

  function slotsFor(ws) { return slotsByWorkspace[String(ws)] || emptySlots() }

  function setSlotsFor(ws, slots) {
    var next = ({})
    for (var key in slotsByWorkspace) next[key] = slotsByWorkspace[key]
    next[String(ws)] = slots
    slotsByWorkspace = next
    queueOrderSync(ws)
  }

  // The slots decide the window order; splitstack's group follows it.
  property var orderSyncQueue: ({})
  property var orderSent: ({})

  function queueOrderSync(ws) {
    if (!(Number(ws) > 0)) return
    orderSyncQueue[String(ws)] = true
    orderSyncTimer.restart()
  }

  function flushOrderSync() {
    var queue = orderSyncQueue
    orderSyncQueue = ({})
    for (var ws in queue) {
      var payload = SlotMoves.orderedAddresses(slotsFor(ws)).join(" ")
      if (orderSent[ws] === payload) continue
      orderSent[ws] = payload
      Quickshell.execDetached(["hyprctl", "dispatch",
        "function() require('splitstack').set_order(" + Number(ws) + ", '" + payload + "') end"])
    }
  }

  // A config reload starts the layout with empty state.
  function resendOrder() {
    orderSent = ({})
    for (var ws in slotsByWorkspace) queueOrderSync(ws)
  }

  Timer {
    id: splitColorTimer
    interval: 40
    repeat: false
    onTriggered: Quickshell.execDetached(["hyprctl", "dispatch",
      "function() require('splitstack').set_split_color('" + SplitColor.hex(root.splitColor) + "') end"])
  }

  Timer {
    id: orderSyncTimer
    interval: 40
    repeat: false
    onTriggered: root.flushOrderSync()
  }

  function slotCountFor(ws) { return Math.max(SlotMoves.MIN_SLOTS, slotsFor(ws).length) }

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

  function anyTraySelected() {
    for (var key in selectedSlotByWorkspace)
      if (Number(selectedSlotByWorkspace[key]) === traySlot) return true
    return false
  }

  // Enables splitstack's mouse bind only while some workspace has the tray
  // selected, so ordinary clicks never spawn an IPC call.
  function syncTrayClickWatch(force) {
    var on = anyTraySelected()
    if (!force && on === trayClickWatch) return
    trayClickWatch = on
    Quickshell.execDetached(["hyprctl", "dispatch",
      "function() require('splitstack').set_tray_click_watch(" + on + ") end"])
  }

  // A click inside an app window while the tray is selected moves the
  // selection to that window's slot.
  function trayClickOff(address) {
    var client = clientForAddress(address)
    if (!client) return "not found"
    if (selectedFor(Number(client.workspace.id)) !== traySlot) return "ignored"
    return selectAddress(address)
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

  // Targets the workspace explicitly: layout messages always hit the focused
  // monitor, so a panel on another monitor would disturb the wrong workspace.
  function dispatchVisible(ws, arg) {
    Quickshell.execDetached(["hyprctl", "dispatch",
      "function() require('splitstack').set_visible(" + Number(ws) + ", '" + arg + "') end"])
  }

  // One ordered Lua call: separate hyprctl processes could focus the window
  // before it is back on its workspace.
  function dispatchVisibleFocus(ws, address) {
    Quickshell.execDetached(["hyprctl", "dispatch",
      "function() require('splitstack').set_visible(" + Number(ws) + ", '" + address + "'); "
      + "hl.dispatch(hl.dsp.focus({ window = 'address:" + address + "' })) end"])
  }

  function focusClient(client, fromHistory) {
    if (!client) return false
    var address = normalizeAddress(client.address)
    if (!/^0x[0-9a-f]+$/.test(address)) return false
    var ws = Number(client.workspace.id)
    setActiveFor(ws, address)
    if (!fromHistory) recordFocus(ws, address)
    queuePendingFocus(address)
    dispatchVisibleFocus(ws, address)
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
    var next = SlotMoves.cyclePosition(selectedFor(ws), direction, slotCountFor(ws))
    return selectSlot(ws, next)
  }

  // Held SUPER+J/K repeats faster than hyprctl round-trips. Separate
  // visibility and focus dispatches from overlapping calls then race: focus
  // can hit a window that is still hidden, Hyprland moves focus to the other
  // monitor and later repeats cycle that workspace. So a repeat burst stays
  // pinned to the workspace it started on, selection updates immediately, and
  // only the latest target is dispatched, as one ordered Lua call.
  property int cycleWs: 0
  property double cycleAt: 0
  property var pendingCycle: null

  function cycleWorkspace() {
    return !cycleWs || Date.now() - cycleAt > 400 ? activeWorkspace() : cycleWs
  }

  function cycleSlotHeld(direction) {
    cycleWs = cycleWorkspace()
    cycleAt = Date.now()
    var ws = cycleWs
    var index = SlotMoves.cyclePosition(selectedFor(ws), Number(direction), slotCountFor(ws))
    setSelectedFor(ws, index)
    var rows = rowsForSlot(ws, index)
    var address = rows.length ? normalizeAddress(rows[0].address) : ""
    if (address && !/^0x[0-9a-f]+$/.test(address)) address = ""
    if (address) {
      setActiveFor(ws, address)
      recordFocus(ws, address)
    }
    pendingCycle = { ws: ws, address: address }
    if (!cycleDispatchTimer.running) cycleDispatchTimer.start()
    return address ? "ok" : "empty"
  }

  function flushCycleDispatch() {
    var p = pendingCycle
    pendingCycle = null
    if (!p) return
    var lua = "function() require('splitstack').set_visible(" + Number(p.ws) + ", '" + (p.address || "none") + "')"
    if (p.address) {
      queuePendingFocus(p.address)
      lua += "; hl.dispatch(hl.dsp.focus({ window = 'address:" + p.address + "' }))"
    }
    var mon = Hyprland.focusedMonitor
    var wsObj = Hyprland.workspaces.values.find(function(w) { return Number(w.id) === Number(p.ws) })
    if (wsObj && wsObj.monitor && (!p.address || !mon || wsObj.monitor.name !== mon.name))
      lua += "; hl.dispatch(hl.dsp.focus({ monitor = '" + wsObj.monitor.name + "' }))"
    Quickshell.execDetached(["hyprctl", "dispatch", lua + " end"])
  }

  Timer {
    id: cycleDispatchTimer
    interval: 30
    repeat: false
    onTriggered: root.flushCycleDispatch()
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

  // Window playing an MPRIS player, or null when it can't be told apart.
  function playerSourceClient(player) {
    return PlayerSource.pick(player, clients.concat(trayClients))
  }

  // Double-click on the player: focus the window that is playing.
  function focusPlayerSource(player) {
    var client = playerSourceClient(player)
    if (client) {
      if (trayClientForAddress(client.address)) return restoreFromTray(client.address)
      var ws = Number(client.workspace.id)
      var slot = slotForAddress(ws, client.address)
      if (slot >= 0) setSelectedFor(ws, slot)
      return focusClient(client) ? "ok" : "client unavailable"
    }
    if (player && player.canRaise) { player.raise(); return "raised" }
    return "not found"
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

  // 1..9 = slots, 0 = tray (SlotMoves.TRAY_SLOT; only used by moveActiveToSlot).
  function slotIndex(number) { return SlotMoves.slotIndexForNumber(number) }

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
    // Windows opened straight onto special:tray are picked up by the next sync.
    if (String(parts[1] || "") === trayWorkspaceName) return false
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
      hidden: false,
      provisional: true
    }
    var matchedLaunch = ClientIcons.matchPendingLaunch(client, Date.now(), false)
    if (matchedLaunch) {
      var nextPending = Object.assign({}, pendingDesktopByAddress)
      nextPending[normalizeAddress(address)] = matchedLaunch
      pendingDesktopByAddress = nextPending
    }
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
    setSlotsFor(ws, SlotMoves.trimTrailingEmptySlots(removed.slots, SlotMoves.MIN_SLOTS))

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
    if (trayPreviewAddress && trayPreviewWs === ws) {
      var target = trayPreviewAddress
      var returnTo = trayPreviewReturn
      trayPreviewAddress = ""
      trayPreviewReturn = ""
      trayClients = trayClients.filter(function(entry) { return normalizeAddress(entry.address) !== target })
      var nextClosing = Object.assign({}, closingAddresses)
      nextClosing[target] = true
      closingAddresses = nextClosing
      lastSnapshot = ""
      clampTrayHighlight()
      Quickshell.execDetached(SlotMoves.closeWindowCommand(target))
      if (returnTo && clientForAddress(returnTo)) dispatchVisibleFocus(ws, returnTo)
      return "ok"
    }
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
    if (selectedFor(ws) === traySlot || selectedParkedClient(ws)) return "tray selected"
    var active = activeClientFor(ws)
    if (!active) return "no active client on this workspace"
    var source = slotForAddress(ws, String(active.address))
    if (source < 0) return "client unavailable"
    var requested = source + (direction < 0 ? -1 : 1)
    if (requested < 0) requested = 0
    return moveClientToSlot(ws, active, requested, true)
  }

  function moveActiveToSlot(ws, requested) {
    if (requested === traySlot) return sendActiveToTray(ws)
    var parked = selectedParkedClient(ws)
    if (parked) return restoreFromTray(parked.address, requested)
    if (selectedFor(ws) === traySlot) return "tray selected"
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
    // Also folds clients left in a removed 10th slot into the nearest empty one.
    var compacted = SlotMoves.compactOverflow(next, SlotMoves.MIN_SLOTS, selected)
    setSlotsFor(ws, compacted.slots)
    setSelectedFor(ws, compacted.selected)
  }

  function loadClients(raw) {
    var all
    try { all = JSON.parse(String(raw || "[]")) } catch (error) { return }
    all.forEach(SlotMoves.mapHiddenWorkspace)

    var liveAddresses = ({})
    all.forEach(function(client) { liveAddresses[normalizeAddress(client.address)] = true })

    var remainingClosing = ({})
    for (var closingAddress in closingAddresses)
      if (liveAddresses[closingAddress]) remainingClosing[closingAddress] = true
    closingAddresses = remainingClosing

    var live = all.filter(function(client) {
      return client.mapped && !client.hidden && !closingAddresses[normalizeAddress(client.address)]
    })
    if (trayPreviewAddress && !liveAddresses[trayPreviewAddress]) {
      trayPreviewAddress = ""
      trayPreviewReturn = ""
    }
    var parked = live.filter(function(client) { return root.isTrayClient(client) || root.isTrayPreview(client.address) })
    var visible = live.filter(function(client) { return !root.isTrayClient(client) && !root.isTrayPreview(client.address) })

    var signature = JSON.stringify(live.map(function(client) {
      return [client.address, client.workspace && client.workspace.id,
        client.class, client.initialClass]
    }))
    updateTitles(live)
    if (signature === lastSnapshot) return
    lastSnapshot = signature

    var nextPendingByAddr = ({})
    var nextKnown = ({})
    var livePids = ({})
    var newPidsToProbe = []
    var nowMs = Date.now()

    live.forEach(function(client) {
      var normAddr = normalizeAddress(client.address)
      nextKnown[normAddr] = true
      var pidNum = Number(client.pid || 0)
      if (pidNum > 0) {
        var pidStr = String(pidNum)
        livePids[pidStr] = true
        if (!probedPids[pidStr]) {
          probedPids[pidStr] = true
          newPidsToProbe.push(pidStr)
        }
      }

      var pendingLaunch = pendingDesktopByAddress[normAddr]
      if (pendingLaunch) {
        // Consume the pending launch; the finder uses it as a hint.
        ClientIcons.matchPendingLaunch(client, nowMs, true)
        launchersByAddress[normAddr] = pendingLaunch
      } else if (!knownAddresses[normAddr]) {
        var matched = ClientIcons.matchPendingLaunch(client, nowMs, true)
        if (matched) launchersByAddress[normAddr] = matched
      }
    })

    for (var addrKey in pendingDesktopByAddress) {
      if (!liveAddresses[addrKey]) continue
      if (!nextKnown[addrKey]) nextPendingByAddr[addrKey] = pendingDesktopByAddress[addrKey]
    }
    pendingDesktopByAddress = nextPendingByAddr
    knownAddresses = nextKnown

    var nextProbedPids = ({})
    for (var pKey in probedPids) {
      if (livePids[pKey]) nextProbedPids[pKey] = true
    }
    probedPids = nextProbedPids
    if (newPidsToProbe.length) queuePidProbe(newPidsToProbe)

    var iconStates = [iconSearches, iconMisses, launchersByAddress]
    iconStates.forEach(function(byAddress) {
      for (var gone in byAddress)
        if (!nextKnown[gone]) delete byAddress[gone]
    })

    clients = visible
    trayClients = parked
    findMissingIcons()
    clampTrayHighlight()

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

  // ---- IPC ----------------------------------------------------------------

  IpcHandler {
    target: "mik.open-clients"
    function focusSlot(value: string): string { return root.shortcut("focusSlot", () => root.selectSlot(root.activeWorkspace(), root.slotIndex(Number(value)))) }
    function trayPrev(): string { return root.shortcut("trayPrev", () => root.stepTray(root.activeWorkspace(), -1)) }
    function trayNext(): string { return root.shortcut("trayNext", () => root.stepTray(root.activeWorkspace(), 1)) }
    function openTrayMenu(): string { return root.shortcut("openTrayMenu", () => root.openTrayMenu(root.activeWorkspace())) }
    function activateTraySelection(): string { return root.shortcut("activateTraySelection", () => root.activateTraySelection(root.activeWorkspace())) }
    function sendSelectedToTray(): string { return root.shortcut("sendSelectedToTray", () => root.sendSelectedToTray(root.activeWorkspace())) }
    function sendActiveToTray(): string { return root.shortcut("sendActiveToTray", () => root.sendActiveToTray(root.activeWorkspace())) }
    function restoreFromTray(value: string): string { return root.shortcut("restoreFromTray", () => root.restoreFromTray(value)) }
    function trayState(): string { return JSON.stringify({ selected: root.selectedFor(root.activeWorkspace()) === root.traySlot, highlight: root.trayHighlight, items: root.trayItemCount(), parked: root.trayClients.map(function(c) { return c.address }), preview: root.trayPreviewAddress || null, menu: root.activeTrayMenu ? root.activeTrayMenu.menuState() : null }) }
    function cycleSlot(value: string): string { return root.shortcut("cycleSlot", () => root.cycleSlotHeld(Number(value))) }
    function taskbarNext(): string { return root.shortcut("taskbarNext", () => root.taskbarCycle(root.activeWorkspace(), 1)) }
    function taskbarPrev(): string { return root.shortcut("taskbarPrev", () => root.taskbarCycle(root.activeWorkspace(), -1)) }
    function focusHistoryBack(): string { return root.shortcut("focusHistoryBack", () => root.focusHistory(root.activeWorkspace(), -1)) }
    function focusHistoryForward(): string { return root.shortcut("focusHistoryForward", () => root.focusHistory(root.activeWorkspace(), 1)) }
    function moveActiveBy(value: string): string { return root.shortcut("moveActiveBy", () => root.moveActiveBy(root.activeWorkspace(), Number(value))) }
    function moveActiveToSlot(value: string): string { return root.shortcut("moveActiveToSlot", () => root.moveActiveToSlot(root.activeWorkspace(), root.slotIndex(Number(value)))) }
    function closeActive(): string { return root.closeActiveClient() }
    function reloadPinned(): string { root.reloadPinned(); return "ok" }
    function selectPinnedSlot(): string { return root.selectPinnedSlot() }
    function selectAddress(value: string): string { return root.selectAddress(value) }
    function trayClickOff(value: string): string { return root.trayClickOff(value) }
    function trayMenuMove(value: string): string { return root.trayMenuKey("move", value) }
    function trayMenuActivate(): string { return root.trayMenuKey("activate", "") }
    function trayMenuBack(): string { return root.trayMenuKey("back", "") }
    function trayMenuClose(): string { return root.trayMenuKey("close", "") }
    function selectedSlotIndex(): string { return String(root.selectedFor(root.activeWorkspace())) }
    function toggleSidebar(): string { return root.toggleSidebar() }
    function sidebarVisible(): string { return String(root.sidebarVisible) }
    function hideOverlay(): string { return root.hideOverlay() }
    function openSettings(): string { return root.shortcut("openSettings", () => root.openSettings()) }
    function taskbarSettings(): string { return JSON.stringify({ mode: root.taskbarMode, overlayTimeout: root.overlayTimeout, overlay: root.overlaySegment }) }
    function setTaskbarMode(value: string): string { return root.setTaskbarMode(value) }
    function setOverlayTimeout(value: string): string { return root.setOverlayTimeout(value) }
    function toggleSnow(): string { return root.toggleSnow() }
    function snowEnabled(): string { return String(root.snowEnabled) }
    function snowSettings(): string { var d = ({ enabled: root.snowEnabled }); for (var k in root.snowSettings) d[k] = root.snowSettings[k]; return JSON.stringify(d) }
    function setSnow(key: string, value: string): string { return root.setSnowSetting(key, value) }
    function registerDesktopLaunch(desktopRef: string): string { return root.registerDesktopLaunchRef(desktopRef) }
    function setDesktopIcon(clientClass: string, initialClass: string, icon: string): string { return root.pickIconForPair(clientClass, initialClass, icon) }
    function clearDesktopIcon(clientClass: string, initialClass: string): string { return root.unpickIconForPair(clientClass, initialClass) }
    function desktopIcons(): string { return JSON.stringify(root.iconsByKey) }
    function clientIcons(): string {
      return JSON.stringify(root.clients.concat(root.trayClients).map(function(c) {
        return { address: c.address, class: c.class, initialClass: c.initialClass, pid: c.pid, icon: root.iconSourceFor(c) }
      }))
    }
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
      if (name === "configreloaded") {
        root.refreshAnimationsEnabled()
        visualSnow.push()
        root.syncTrayClickWatch(true)
        root.resendOrder()
        splitColorTimer.restart()
      }
      if (name === "openwindow") root.addClientFromEvent(event)
      else if (name === "closewindow") root.handleCloseWindowEvent(event)
      else if (name === "activewindowv2") {
        var address = String(root.eventParts(event, 1)[0] || "").trim()
        var client = root.clientForAddress(address)
        // Echoes of taskbar-initiated focus were already applied optimistically.
        if (address && client && !root.consumeTrayFocusGuard(client.workspace.id, address) && !root.consumePendingFocus(address)) {
          var ws = Number(client.workspace.id)
          root.setActiveFor(ws, address)
          root.recordFocus(ws, address)
          var slot = root.slotForAddress(ws, address)
          if (slot >= 0) root.setSelectedFor(ws, slot)
        }
      }
      if (root.eventNeedsSync(name)) root.scheduleSync()
    }
    function onFocusedWorkspaceChanged() {
      root.syncTrayBlur()
      root.scheduleSync()
    }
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

  Component.onCompleted: {
    desktopLaunchWatcher.running = true
    root.runIconCommand("load", {})
    root.scheduleSync()
    root.refreshAnimationsEnabled()
    root.syncTrayClickWatch(true)
    splitColorTimer.restart()
  }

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
        readonly property string segment: root.overlayWs === panelWs ? root.overlaySegment : ""
        readonly property bool full: root.sidebarVisible
        readonly property bool showSlots: full || segment === "slots"
        readonly property bool showTray: full || segment === "tray"
        // Overlay panes float like the popups: off the screen edges, with a border.
        readonly property real gap: full ? 0 : Style.space(8)
        readonly property real paneRadius: full ? 0 : Style.cornerRadius

        // Overlay mode keeps the window mapped, empty and click-through between
        // uses: unmapping on every overlay can crash Qt's Wayland client.
        visible: root.taskbarLoaded && root.taskbarMode !== TaskbarMode.HIDDEN
        onShowTrayChanged: if (!showTray) State.TaskbarWindows.dismiss(modelData)
        onShowSlotsChanged: if (!showSlots) State.TaskbarWindows.dismiss(modelData)
        mask: full ? null : segmentRegion
        Region { id: segmentRegion; item: backdrop }
        anchors { top: true; bottom: true; right: true }
        margins { top: gap; bottom: gap; right: gap }
        implicitWidth: Style.space(244)
        color: "transparent"
        surfaceFormat.opaque: false
        // Normal reserves nothing but still keeps clear of the Omarchy bar.
        exclusionMode: full ? ExclusionMode.Auto : ExclusionMode.Normal
        WlrLayershell.namespace: "mik-open-clients"
        WlrLayershell.layer: WlrLayer.Top

        Components.TaskbarMember { window: panel }
        function openClientMenu(client, item) {
          clientMenu.openFor(client, item.mapToItem(panel.contentItem, 0, 0).y)
        }
        Components.PopupMenu {
          id: clientMenu
          dockWindow: panel
          dockInset: panel.full ? 0 : panel.width + panel.gap
          dockGap: panel.gap
          background: root.sidebarBackground
          title: ClientIcons.clientName(subject)
          options: [
            {
              label: "Choose icon",
              run: function(client) {
                var launcher = root.launchersByAddress[root.normalizeAddress(client.address)]
                iconChooser.openFor(client, launcher, clientMenu.rowTop)
              }
            },
            {
              label: "Use automatic icon",
              visible: function(client) {
                var icon = ClientIcons.iconEntry(root.iconsByKey, client)
                return Boolean(icon && icon.kind === "picked")
              },
              run: function(client) {
                var live = root.liveClient(client)
                root.unpickIconForPair(live.class, live.initialClass)
              }
            }
          ]
        }
        Components.IconChooser {
          id: iconChooser
          dockWindow: panel
          dockInset: panel.full ? 0 : panel.width + panel.gap
          dockGap: panel.gap
          script: root.clientIconsScript
          background: root.sidebarBackground
          currentIcon: client ? ClientIcons.iconEntry(root.iconsByKey, client) : null
          onIconPicked: function(client, source) {
            var live = root.liveClient(client)
            root.pickIconForPair(live.class, live.initialClass, source)
          }
        }
        // The visible area: the whole panel, or just the overlay's segment.
        Item {
          id: backdrop
          z: -1
          width: parent.width
          y: !panel.full && panel.segment === "tray" ? traySlot.y : 0
          height: panel.full ? parent.height
            : panel.segment === "tray" ? traySlot.height
            : panel.segment === "slots" ? Math.min(slotsColumn.implicitHeight, parent.height) : 0
          Rectangle { anchors.fill: parent; radius: panel.paneRadius; color: Color.bar.background }
          Rectangle { anchors.fill: parent; radius: panel.paneRadius; color: "black"; opacity: root.dimOpacity }
        }
        // The rows paint edge to edge: round them with the pane, border on top.
        Rectangle {
          id: paneShape
          anchors.fill: backdrop
          visible: false
          radius: panel.paneRadius
          layer.enabled: radius > 0
        }
        Component {
          id: paneClip
          MultiEffect {
            maskEnabled: true
            maskSource: paneShape
            maskThresholdMin: 0.5
            maskSpreadAtMin: 1.0
          }
        }
        Rectangle {
          anchors.fill: backdrop
          z: 999
          visible: !panel.full && panel.segment !== ""
          radius: panel.paneRadius
          color: "transparent"
          border.width: 1
          border.color: Util.alpha(Color.accent, Style.normalBorderAlpha)
        }
        Item {
          anchors.fill: backdrop
          z: 1000
          HoverHandler {
            enabled: !panel.full && panel.segment !== ""
            onHoveredChanged: root.overlayHovered = hovered
          }
        }
        // A press on any sidebar closes what is open. The passive handler lets the
        // press reach its target, so a right-click then still opens a menu.
        // Moving from the sidebar straight onto a client window makes Hyprland hand
        // an open popup's keyboard to the sidebar, so Escape works here too.
        Item {
          anchors.fill: parent
          z: 1000
          focus: true
          Keys.onEscapePressed: State.TaskbarWindows.dismiss()
          PointHandler {
            acceptedButtons: Qt.AllButtons
            onActiveChanged: if (active) State.TaskbarWindows.dismiss()
          }
        }

        Components.SpacesBar {
          id: spacesBar
          visible: panel.full
          anchors { left: parent.left; right: parent.right; top: parent.top }
          background: root.sidebarBackground
          animate: root.animationsEnabled
        }

        Rectangle {
          id: spacesSeparator
          visible: panel.full
          anchors { left: parent.left; right: parent.right; top: spacesBar.bottom; leftMargin: Style.space(12); rightMargin: Style.space(12) }
          height: 1
          color: root.separatorColor
        }

        Column {
          id: bottomStack
          visible: panel.full
          anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
          Components.MediaPlayer { width: parent.width; background: root.sidebarBackground; animate: root.animationsEnabled; onOpenSource: function(player) { root.focusPlayerSource(player) } }
          Components.SidebarDock { width: parent.width; background: root.sidebarBackground; animate: root.animationsEnabled; onSettingsRequested: root.openSettings() }
        }

        Flickable {
          id: slotsFlick
          visible: panel.showSlots
          anchors {
            left: parent.left; right: parent.right
            top: panel.full ? spacesSeparator.bottom : parent.top
            bottom: panel.full ? traySlot.top : parent.bottom
            // In overlay mode the list is exactly as tall as its pane.
            bottomMargin: panel.full ? 0 : Math.max(0, parent.height - slotsColumn.implicitHeight)
          }
          layer.enabled: panel.paneRadius > 0
          layer.effect: paneClip
          contentWidth: width
          contentHeight: slotsColumn.implicitHeight
          clip: true
          // Not drag-flickable: dragging rows moves clients between slots.
          interactive: false
          boundsBehavior: Flickable.StopAtBounds

          Behavior on contentY {
            enabled: root.animationsEnabled
            NumberAnimation { id: scrollAnim; duration: 180; easing.type: Easing.OutCubic }
          }

          function maxY() { return Math.max(0, contentHeight - height) }
          // Bring the selected slot into view whenever selection changes (the tray is pinned).
          function revealSlot(index) {
            var item = index === root.traySlot ? null : slotsRepeater.itemAt(index)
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
                readonly property real rowGap: Style.space(4)
                height: Math.max(Style.space(58), rowHeight * Math.max(1, rows.length)
                  + rowGap * Math.max(0, rows.length - 1) + Style.space(12))
                width: parent.width
                readonly property bool isSelected: panel.selectedSlot === index
                readonly property bool isPinned: {
                  if (!panel.pinnedAddress) return false
                  var normPinned = root.normalizeAddress(panel.pinnedAddress)
                  for (var i = 0; i < rows.length; i++)
                    if (root.normalizeAddress(rows[i].address) === normPinned) return true
                  return false
                }
                color: root.sidebarBackground
                border.width: 0

                Item {
                  visible: slot.isSelected
                  anchors.fill: parent
                  clip: true
                  Rectangle { anchors.fill: parent; color: Color.bar.background }
                  // Subtle looping coin-style shine sweeping across the selected slot.
                  Rectangle {
                    id: selShine
                    visible: root.animationsEnabled && !slot.isPinned
                    width: Style.space(70)
                    height: parent.height * 3
                    anchors.verticalCenter: parent.verticalCenter
                    rotation: 20
                    x: -width * 2
                    gradient: Gradient {
                      orientation: Gradient.Horizontal
                      GradientStop { position: 0.0; color: "transparent" }
                      GradientStop { position: 0.5; color: Util.alpha(Color.accent, 0.25) }
                      GradientStop { position: 1.0; color: "transparent" }
                    }
                    opacity: 0
                    SequentialAnimation {
                      running: slot.isSelected && !slot.isPinned && root.animationsEnabled
                      loops: Animation.Infinite
                      ParallelAnimation {
                        NumberAnimation { target: selShine; property: "x"; from: -selShine.width * 0.5; to: selShine.parent.width - selShine.width * 0.5; duration: 2200 }
                        SequentialAnimation {
                          NumberAnimation { target: selShine; property: "opacity"; from: 0; to: 1; duration: 1100; easing.type: Easing.InOutSine }
                          NumberAnimation { target: selShine; property: "opacity"; from: 1; to: 0; duration: 1100; easing.type: Easing.InOutSine }
                        }
                      }
                      PauseAnimation { duration: 2600 }
                    }
                  }
                }

                Shape {
                  visible: slot.isSelected || slot.isPinned
                  anchors { left: parent.left; verticalCenter: parent.verticalCenter }
                  width: Style.space(7)
                  height: Style.space(12)
                  preferredRendererType: Shape.CurveRenderer
                  ShapePath {
                    strokeWidth: 0
                    strokeColor: "transparent"
                    fillColor: slot.isPinned ? root.splitColor : Color.accent
                    startX: 0; startY: 0
                    PathLine { x: Style.space(7); y: Style.space(6) }
                    PathLine { x: 0; y: Style.space(12) }
                    PathLine { x: 0; y: 0 }
                  }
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
                    text: String(slot.index + 1)
                    color: slot.isPinned ? root.splitColor : slot.isSelected ? Color.bar.text : Color.accent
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
                    spacing: slot.rows.length > 1 ? slot.rowGap : 0
                    Text {
                      visible: !slot.rows.length
                      width: parent.width
                      height: slot.rowHeight
                      text: "-"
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
                          source: root.iconSourceFor(clientRow.client)
                          onFailed: root.handleIconFailed(clientRow.client)
                        }
                        Text {
                          anchors.left: iconTile.right
                          anchors.leftMargin: 4
                          anchors.right: parent.right
                          anchors.verticalCenter: parent.verticalCenter
                          text: root.titleFor(clientRow.client) || "?"
                          color: clientRow.isPinnedClient ? root.splitColor : Color.bar.text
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
                          acceptedButtons: Qt.MiddleButton | Qt.RightButton
                          propagateComposedEvents: false
                          onPressed: function(mouse) {
                            if (mouse.button === Qt.RightButton) panel.openClientMenu(clientRow.client, clientRow)
                            else root.closeClient(clientRow.client)
                          }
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

        // Wheel cycles the selected window slot; the list follows via revealSlot.
        MouseArea {
          visible: slotsFlick.visible
          anchors { left: slotsFlick.left; right: slotsFlick.right; top: slotsFlick.top; bottom: slotsFlick.bottom }
          acceptedButtons: Qt.NoButton
          property real pending: 0
          onWheel: function(wheel) {
            var delta = wheel.angleDelta.y || wheel.angleDelta.x
            if (!delta && wheel.pixelDelta.y) delta = wheel.pixelDelta.y * 4
            wheel.accepted = true
            if (!delta) return
            // Touchpads send small deltas: step once per notch-worth (120).
            pending += delta
            if (Math.abs(pending) < 120) return
            root.scrollSlots(panel.panelWs, pending)
            pending = 0
          }
        }

        // Slot 0: system tray + windows parked on special:tray, pinned under the slot list.
        Components.TraySlot {
          id: traySlot
          visible: panel.showTray
          anchors { left: parent.left; right: parent.right; bottom: panel.full ? bottomStack.top : parent.bottom }
          height: implicitHeight
          layer.enabled: panel.paneRadius > 0
          layer.effect: paneClip
          background: root.sidebarBackground
          animate: root.animationsEnabled
          selected: panel.selectedSlot === root.traySlot
          divider: panel.full && slotsFlick.contentHeight > slotsFlick.height
          highlightIndex: root.trayHighlight
          hiddenClients: root.trayClients
          onTileSelected: function(index) { root.trayHighlight = index }
          onRestoreClient: function(address) { root.restoreFromTray(address) }
          clientTitle: root.titleFor
          clientIconSource: root.iconSourceFor
          onIconFailed: function(client) { root.handleIconFailed(client) }
          onClientMenuRequested: function(client, tile) { panel.openClientMenu(client, tile) }
          Connections {
            target: root
            function onTrayActivateRequested(ws, index) { if (ws === panel.panelWs) traySlot.activateEntry(index) }
            function onTrayMenuRequested(ws, index) { if (ws === panel.panelWs) traySlot.openMenuForEntry(index) }
          }
          onMenuOpenChanged: root.trayMenuOpenChanged(traySlot, menuOpen)
          Component.onDestruction: if (root.activeTrayMenu === traySlot) root.trayMenuOpenChanged(traySlot, false)
        }

        Rectangle {
          visible: panel.showSlots && slotsFlick.contentHeight > slotsFlick.height
          anchors.right: slotsFlick.right
          anchors.rightMargin: Style.space(2)
          // Kept clear of rounded pane corners.
          readonly property real trackHeight: slotsFlick.height - 2 * panel.paneRadius
          y: slotsFlick.y + panel.paneRadius + slotsFlick.visibleArea.yPosition * trackHeight
          width: Style.space(3)
          height: Math.max(Style.space(20), slotsFlick.visibleArea.heightRatio * trackHeight)
          radius: width / 2
          color: Color.accent
          opacity: scrollAnim.running ? 0.7 : 0.25
          Behavior on opacity { enabled: root.animationsEnabled; NumberAnimation { duration: 250 } }
        }
      }
    }
  }
}
