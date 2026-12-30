import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "../lib/DisplaySpaces.js" as DisplaySpaces

// Zen-style spaces pinned to the top of the sidebar, above the slot list.
Column {
  id: root

  readonly property color accent: Color.accent
  readonly property color text: Color.bar.text
  readonly property color hoverFill: Style.hoverFillFor(Color.bar.text, Color.accent, Color.urgent)
  property color background: Color.bar.background
  property bool animate: true

  spacing: Style.space(8)
  topPadding: Style.space(8)
  bottomPadding: topPadding

  function focusSpace(space) {
    Quickshell.execDetached(["hyprctl", "dispatch",
      DisplaySpaces.focusExpression(space, root.monitorName, root.monitorName in root.blocks)])
  }

  // ---- spaces model ------------------------------------------------------
  readonly property var dockWindow: root.QsWindow.window
  readonly property var dockScreen: dockWindow ? dockWindow.screen : null
  readonly property var monitor: dockScreen ? Hyprland.monitorFor(dockScreen) : null
  readonly property int activeWsId: monitor && monitor.activeWorkspace ? Number(monitor.activeWorkspace.id) : 0
  readonly property string defaultIcon: "\uf015"
  readonly property string unnamedIcon: "\uf10c"

  property var spaces: []
  property bool spacesLoaded: false

  // Omarchy's display -> workspace block mapping (default/hypr/monitor-workspaces.lua).
  readonly property string monitorName: monitor ? monitor.name : ""
  property var blocks: ({})
  property var merged: ({})
  readonly property int block: monitorName in blocks ? blocks[monitorName]
    : activeWsId > 0 ? DisplaySpaces.blockOf(activeWsId) : 0

  readonly property var displaySpaces: DisplaySpaces.spacesFor({
    spaces: root.spaces,
    workspaces: Hyprland.workspaces.values.map(function(ws) {
      return { id: Number(ws.id), monitor: ws.monitor ? ws.monitor.name : "" }
    }),
    blocks: root.blocks,
    merged: root.merged,
    monitor: root.monitorName,
    block: root.block,
    activeId: root.activeWsId
  })

  function defaultSpaces() { return [{ id: 1, name: "Main", icon: root.defaultIcon }] }

  function parseSpaces(raw) {
    var list = []
    try {
      var data = JSON.parse(raw)
      var arr = Array.isArray(data) ? data : (data.spaces || [])
      for (var i = 0; i < arr.length; i++) {
        var id = Math.round(Number(arr[i].id))
        if (!(id > 0) || list.some(function(s) { return s.id === id })) continue
        list.push({ id: id, name: String(arr[i].name || ""), icon: String(arr[i].icon || "") })
      }
    } catch (e) {}
    return list
  }

  function saveSpaces(list) {
    root.spaces = list
    spacesFile.setText(JSON.stringify({ spaces: list }, null, 2) + "\n")
  }

  function indexOfSpace(id) {
    for (var i = 0; i < spaces.length; i++) if (spaces[i].id === id) return i
    return -1
  }

  function nextFreeId() {
    var used = spaces.map(function(s) { return s.id })
    var ws = Hyprland.workspaces.values
    for (var i = 0; i < ws.length; i++) used.push(Number(ws[i].id))
    return DisplaySpaces.nextFreeId(root.block, used)
  }

  readonly property string blocksDir: (Quickshell.env("XDG_STATE_HOME") || Quickshell.env("HOME") + "/.local/state")
    + "/omarchy/monitors"

  FileView {
    path: root.blocksDir + "/workspaces"
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: root.blocks = DisplaySpaces.parseBlocks(text())
    onLoadFailed: root.blocks = ({})
  }

  FileView {
    path: root.blocksDir + "/workspaces-merged"
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: root.merged = DisplaySpaces.parseMerged(text())
    onLoadFailed: root.merged = ({})
  }

  FileView {
    id: spacesFile
    path: Quickshell.env("HOME") + "/.cache/omarchy/open-clients/spaces.json"
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: {
      var list = root.parseSpaces(text())
      // An empty read after startup is usually a half-written file; keep state.
      if (!list.length && root.spacesLoaded) return
      root.spacesLoaded = true
      if (list.length) root.spaces = list
      else root.saveSpaces(root.defaultSpaces())
    }
    onLoadFailed: {
      root.spacesLoaded = true
      root.saveSpaces(root.defaultSpaces())
    }
  }

  // ---- editor state ------------------------------------------------------
  property bool editorOpen: false
  property bool editorIsNew: true
  property int editorId: 0
  property string editorName: ""
  property string editorIcon: ""

  readonly property var iconChoices: [
    "\uf015", "\uf121", "\uf120", "\uf0b1", "\uf02d", "\uf0e0",
    "\uf086", "\uf001", "\uf008", "\uf11b", "\uf1fc", "\uf030",
    "\uf0ac", "\uf0c3", "\uf135", "\uf0f4", "\uf07b", "\uf188",
    "\uf09b", "\uf013", "\uf005", "\uf004", "\uf186", "\uf0e7"
  ]

  function openEditor(space, isNew) {
    root.editorIsNew = isNew
    root.editorId = space.storeId
    root.editorName = space.name || ""
    root.editorIcon = space.icon || (isNew ? root.iconChoices[0] : root.unnamedIcon)
    root.editorOpen = true
  }

  function addSpace() {
    var id = root.nextFreeId()
    if (id) root.openEditor({ storeId: id, name: "", icon: "" }, true)
  }

  function commitEditor(name, icon) {
    var entry = { id: root.editorId, name: String(name).trim(), icon: String(icon).trim() || root.unnamedIcon }
    var list = root.spaces.slice()
    var idx = root.indexOfSpace(entry.id)
    if (idx === -1) list.push(entry)
    else list[idx] = entry
    root.saveSpaces(list)
    root.editorOpen = false
    if (root.editorIsNew) root.focusSpace({ id: entry.id, guest: false })
  }

  function removeEditorSpace() {
    var idx = root.indexOfSpace(root.editorId)
    if (idx === -1 || root.spaces.length <= 1) return
    var list = root.spaces.slice()
    list.splice(idx, 1)
    root.saveSpaces(list)
    root.editorOpen = false
  }

  // ---- spaces: horizontal tabs, wrapped into evenly filled centered rows --
  Item {
    id: spacesBox
    anchors.horizontalCenter: parent.horizontalCenter
    width: parent.width - Style.space(16)
    height: Style.space(28)

    readonly property int rowHeight: Style.space(28)
    readonly property int gap: Style.space(4)
    readonly property int tabPad: Style.space(8)
    // The "+" sits absolutely at the left edge; the same inset on both sides
    // keeps the tab rows truly centered without the button taking part in layout.
    readonly property int sideInset: addButton.x + addButton.width + gap
    property var positions: []

    function scheduleLayout() { Qt.callLater(spacesBox.relayout) }

    function relayout() {
      var widths = []
      var tabs = []
      for (var i = 0; i < spacesRepeater.count; i++) {
        var it = spacesRepeater.itemAt(i)
        if (!it) { spacesBox.scheduleLayout(); return }
        widths.push(it.width)
        tabs.push(it)
      }

      var inset = spacesBox.sideInset
      var avail = Math.max(spacesBox.rowHeight, spacesBox.width - inset * 2)
      var gap = spacesBox.gap
      var n = widths.length
      var rowWidth = function(start, end) {
        var w = 0
        for (var j = start; j < end; j++) w += widths[j] + (j > start ? gap : 0)
        return w
      }
      // Fewest rows whose even split (same item count per row) fits.
      var perRow = 1
      for (var r = 1; r <= n; r++) {
        var per = Math.ceil(n / r)
        var fits = true
        for (var s = 0; s < n; s += per) {
          if (rowWidth(s, Math.min(n, s + per)) > avail + 0.5) { fits = false; break }
        }
        if (fits) { perRow = per; break }
      }

      var pos = []
      var rows = Math.max(1, Math.ceil(n / perRow))
      for (var row = 0; row < rows; row++) {
        var start = row * perRow
        var end = Math.min(n, start + perRow)
        var x = inset + Math.max(0, Math.round((avail - rowWidth(start, end)) / 2))
        var y = row * (spacesBox.rowHeight + gap)
        for (var k = start; k < end; k++) {
          pos.push({ x: x, y: y })
          x += widths[k] + gap
        }
      }
      spacesBox.positions = pos
      spacesBox.height = rows * spacesBox.rowHeight + (rows - 1) * gap
    }

    onWidthChanged: scheduleLayout()
    Connections {
      target: root
      function onActiveWsIdChanged() { spacesBox.scheduleLayout() }
      function onDisplaySpacesChanged() { spacesBox.scheduleLayout() }
    }
    Component.onCompleted: scheduleLayout()

    Repeater {
      id: spacesRepeater
      model: root.displaySpaces
      onCountChanged: spacesBox.scheduleLayout()

      Item {
        id: spaceTab
        required property var modelData
        required property int index
        readonly property bool active: modelData.id === root.activeWsId
        readonly property var pos: spacesBox.positions[index] || null
        readonly property bool hovered: spaceMouse.containsMouse
        // Unnamed space with its own icon: show just the icon.
        readonly property bool iconOnly: !modelData.name && !!modelData.icon
        x: pos ? pos.x : 0
        y: pos ? pos.y : 0
        opacity: pos ? 1 : 0
        // Ink (painted pixel) bounds, so padding is measured from what is visible
        // rather than from glyph cells with their uneven side bearings.
        readonly property real iconInkW: iconInk.tightBoundingRect.width
        // Monospace labels have near-symmetric side bearings, so their advance is the ink.
        readonly property real nameInkW: Math.min(nameText.implicitWidth, nameText.width)
        readonly property real nameGap: Style.space(6)
        readonly property real inkLeft: iconText.x + iconInk.tightBoundingRect.x
        readonly property real inkRight: iconOnly
          ? inkLeft + iconInkW
          : nameText.x + nameInkW
        width: iconOnly
          ? Math.max(spacesBox.rowHeight, Math.ceil(spacesBox.tabPad * 2 + iconInkW))
          : Math.min(spacesBox.width - spacesBox.sideInset * 2,
              Math.ceil(spacesBox.tabPad * 2 + iconInkW + nameGap + nameText.implicitWidth))
        height: spacesBox.rowHeight
        onWidthChanged: spacesBox.scheduleLayout()
        onInkLeftChanged: spacesBox.scheduleLayout()
        onInkRightChanged: spacesBox.scheduleLayout()

        TextMetrics {
          id: iconInk
          font: iconText.font
          text: iconText.text
        }
        Text {
          id: iconText
          anchors.verticalCenter: parent.verticalCenter
          // Positioned by ink, not by cell: icon-only tabs center their ink,
          // labelled tabs start their ink exactly tabPad from the left.
          x: spaceTab.iconOnly
            ? Math.round((spaceTab.width - spaceTab.iconInkW) / 2 - iconInk.tightBoundingRect.x)
            : Math.round(spacesBox.tabPad - iconInk.tightBoundingRect.x)
          text: spaceTab.modelData.icon || root.unnamedIcon
          color: spaceTab.active ? root.accent : Util.alpha(root.text, spaceTab.hovered ? 0.9 : spaceTab.modelData.stored ? 0.55 : 0.35)
          font.family: Style.font.family
          font.pixelSize: Style.font.icon
          Behavior on color { enabled: root.animate; ColorAnimation { duration: 160 } }
        }
        Text {
          id: nameText
          visible: !spaceTab.iconOnly
          x: Math.round(spaceTab.inkLeft + spaceTab.iconInkW + spaceTab.nameGap)
          width: Math.max(0, spaceTab.width - spacesBox.tabPad - x)
          anchors.verticalCenter: parent.verticalCenter
          text: spaceTab.modelData.name || "Unnamed"
          elide: Text.ElideRight
          color: spaceTab.active ? root.accent : Util.alpha(root.text, spaceTab.hovered ? 0.9 : spaceTab.modelData.name ? 0.55 : 0.35)
          font.family: Style.font.family
          font.pixelSize: Style.font.bodySmall
          font.italic: !spaceTab.modelData.name
          font.weight: spaceTab.active ? Font.DemiBold : Font.Normal
          Behavior on color { enabled: root.animate; ColorAnimation { duration: 160 } }
        }
        MouseArea {
          id: spaceMouse
          anchors.fill: parent
          hoverEnabled: true
          acceptedButtons: Qt.LeftButton | Qt.RightButton
          cursorShape: Qt.PointingHandCursor
          onContainsMouseChanged: {
            if (containsMouse) root.requestTooltip(spaceTab, DisplaySpaces.tooltipFor(spaceTab.modelData))
            else root.dropTooltip(spaceTab)
          }
          onClicked: function(mouse) {
            root.dropTooltip(spaceTab)
            if (mouse.button === Qt.RightButton) root.openEditor(spaceTab.modelData, false)
            else root.focusSpace(spaceTab.modelData)
          }
        }
      }
    }

    Item {
      id: addButton
      // Overlaid at the start, outside the tab layout, in the same column as the
      // slot numbers below (OpenClients.qml: row leftMargin 7, number width 33).
      // Sits on the first row, so it lines up with that row's icons.
      x: 7 - spacesBox.x
      y: 0
      width: Style.space(33)
      height: spacesBox.rowHeight

      // 10px bars (2px stroke), vertically centered on the painted ink of a tab icon.
      Text {
        id: iconRef
        visible: false
        anchors.verticalCenter: parent.verticalCenter
        text: root.unnamedIcon
        font.family: Style.font.family
        font.pixelSize: Style.font.icon
      }
      TextMetrics {
        id: iconRefInk
        font: iconRef.font
        text: iconRef.text
      }
      Item {
        id: plusGlyph
        readonly property int stroke: 2
        readonly property int len: 10
        readonly property color tint: addMouse.containsMouse ? Qt.lighter(root.accent, 1.25) : root.accent
        x: Math.round((parent.width - len) / 2)
        y: Math.round(iconRef.y + iconRef.baselineOffset + iconRefInk.tightBoundingRect.y
          + iconRefInk.tightBoundingRect.height / 2 - len / 2)
        width: len
        height: len
        Rectangle { x: Math.round((plusGlyph.len - plusGlyph.stroke) / 2); width: plusGlyph.stroke; height: plusGlyph.len; color: plusGlyph.tint }
        Rectangle { y: Math.round((plusGlyph.len - plusGlyph.stroke) / 2); width: plusGlyph.len; height: plusGlyph.stroke; color: plusGlyph.tint }
      }
      MouseArea {
        id: addMouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onContainsMouseChanged: {
          if (containsMouse) root.requestTooltip(addButton, root.nextFreeId() ? "New space" : "All 10 workspaces of this display are in use")
          else root.dropTooltip(addButton)
        }
        onClicked: { root.dropTooltip(addButton); root.addSpace() }
      }
    }
  }

  // ---- tooltip (Omarchy bar style, shown after a short hover delay) ------
  property Item tipTarget: null
  property string tipText: ""
  property bool tipShown: false

  function requestTooltip(item, text) {
    root.tipShown = false
    root.tipTarget = item
    root.tipText = text
    tipTimer.restart()
  }

  function dropTooltip(item) {
    if (root.tipTarget !== item) return
    tipTimer.stop()
    root.tipShown = false
    root.tipTarget = null
  }

  Timer {
    id: tipTimer
    interval: 400
    onTriggered: root.tipShown = root.tipTarget !== null
  }

  PopupWindow {
    id: tipWindow
    visible: root.tipShown && root.tipTarget !== null && root.tipText !== "" && root.dockWindow !== null
    color: "transparent"
    implicitWidth: Math.ceil(tipBubble.implicitWidth)
    implicitHeight: Math.ceil(tipBubble.implicitHeight)

    anchor {
      id: tipAnchor
      window: root.dockWindow
      adjustment: PopupAdjustment.Slide
      edges: Edges.Top | Edges.Left
      gravity: Edges.Bottom | Edges.Right
      rect.width: 1
      rect.height: 1

      onAnchoring: {
        var target = root.tipTarget
        if (!target || !root.dockWindow || !root.dockWindow.contentItem) return
        var localX = target.width / 2 - tipWindow.implicitWidth / 2
        var localY = target.height + 6
        var p = root.dockWindow.contentItem.mapFromItem(target, localX, localY)
        tipAnchor.rect.x = Math.round(p.x)
        tipAnchor.rect.y = Math.round(p.y)
      }
    }

    BorderSurface {
      id: tipBubble
      implicitWidth: tipLabel.implicitWidth + 20
      implicitHeight: tipLabel.implicitHeight + 14
      color: Commons.Color.tooltip.background
      borderSpec: Border.surfaceSpec("tooltip", "border", Commons.Color.tooltip.border, 1)
      radius: Style.cornerRadius

      Text {
        id: tipLabel
        textFormat: Text.PlainText
        anchors.centerIn: parent
        text: root.tipText
        color: Commons.Color.tooltip.text
        font.family: Style.font.family
        font.pixelSize: Style.font.body
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
      }
    }
  }

  // ---- space editor (own layer surface so it can take keyboard focus) ----
  PanelWindow {
    id: editorWindow
    screen: root.dockScreen
    visible: root.editorOpen && root.dockScreen !== null
    anchors { right: true; top: true }
    margins.right: Style.space(8)
    margins.top: {
      if (!root.dockWindow || !root.dockWindow.contentItem) return Style.space(48)
      var p = spacesBox.mapToItem(root.dockWindow.contentItem, 0, spacesBox.height)
      return Math.max(Style.space(8), p.y + Style.space(8))
    }
    implicitWidth: Style.space(280)
    implicitHeight: editorCard.implicitHeight
    color: "transparent"
    exclusionMode: ExclusionMode.Normal
    exclusiveZone: 0
    WlrLayershell.namespace: "mik-open-clients-space-editor"
    WlrLayershell.layer: WlrLayer.Overlay
    // OnDemand, not Exclusive: an exclusive layer swallows every click outside
    // it, so the editor could never be dismissed with the mouse.
    WlrLayershell.keyboardFocus: root.editorOpen ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None

    // Clicking outside the editor and the sidebar dismisses it (same as
    // Omarchy's PopupCard); presses on the sidebar itself are handled there.
    HyprlandFocusGrab {
      active: root.editorOpen && editorWindow.visible
      windows: root.dockWindow ? [editorWindow, root.dockWindow] : [editorWindow]
      onCleared: root.editorOpen = false
    }

    onVisibleChanged: {
      if (!visible) return
      nameInput.text = root.editorName
      customInput.text = root.iconChoices.indexOf(root.editorIcon) === -1 ? root.editorIcon : ""
      editorCard.pickedIcon = root.editorIcon
      focusTimer.restart()
    }
    Timer { id: focusTimer; interval: 30; onTriggered: { nameInput.forceActiveFocus(); nameInput.selectAll() } }

    Rectangle {
      id: editorCard
      property string pickedIcon: ""
      readonly property string chosenIcon: customInput.text.trim() || pickedIcon

      function save() { root.commitEditor(nameInput.text, editorCard.chosenIcon) }
      function cancel() { root.editorOpen = false }

      width: parent.width
      implicitHeight: editorColumn.implicitHeight + Style.space(24)
      radius: Style.cornerRadius
      color: root.background
      border.width: 1
      border.color: Util.alpha(root.accent, Style.normalBorderAlpha)

      FocusScope {
        id: editorScope
        anchors.fill: parent
        focus: true
        Keys.onEscapePressed: editorCard.cancel()
        Keys.onReturnPressed: editorCard.save()
        Keys.onEnterPressed: editorCard.save()

        Column {
          id: editorColumn
          anchors { left: parent.left; right: parent.right; top: parent.top; margins: Style.space(12) }
          spacing: Style.space(10)

          Text {
            text: root.editorIsNew ? "New space" : "Edit space"
            color: root.text
            font.family: Style.font.family
            font.pixelSize: Style.font.subtitle
            font.weight: Font.DemiBold
          }

          Row {
            width: parent.width
            spacing: Style.space(8)

            Rectangle {
              width: Style.space(32)
              height: Style.space(32)
              radius: Style.cornerRadius
              color: Util.alpha(root.accent, Style.selectedFillAlpha)
              Text {
                anchors.centerIn: parent
                text: editorCard.chosenIcon || root.unnamedIcon
                color: root.accent
                font.family: Style.font.family
                font.pixelSize: Style.font.iconLarge
              }
            }
            Rectangle {
              width: parent.width - Style.space(40)
              height: Style.space(32)
              radius: Style.cornerRadius
              color: Util.alpha(root.text, Style.normalFillAlpha)
              border.width: 1
              border.color: Util.alpha(nameInput.activeFocus ? root.accent : root.text, nameInput.activeFocus ? Style.selectedBorderAlpha : Style.hoverBorderAlpha)
              TextInput {
                id: nameInput
                anchors { fill: parent; leftMargin: Style.space(8); rightMargin: Style.space(8) }
                verticalAlignment: TextInput.AlignVCenter
                clip: true
                color: root.text
                selectionColor: Util.alpha(root.accent, Style.selectionFillAlpha)
                selectedTextColor: root.text
                font.family: Style.font.family
                font.pixelSize: Style.font.body
                maximumLength: 40
                KeyNavigation.tab: customInput
                Text {
                  anchors.verticalCenter: parent.verticalCenter
                  visible: !nameInput.text
                  text: "Space name"
                  color: Util.alpha(root.text, 0.35)
                  font: nameInput.font
                }
              }
            }
          }

          Grid {
            id: iconGrid
            columns: 8
            spacing: Style.space(4)
            readonly property real cell: (editorColumn.width - spacing * (columns - 1)) / columns

            Repeater {
              model: root.iconChoices
              Rectangle {
                id: iconCell
                required property string modelData
                readonly property bool picked: !customInput.text.trim() && editorCard.pickedIcon === modelData
                width: iconGrid.cell
                height: Style.space(28)
                radius: Style.cornerRadius
                color: picked ? Util.alpha(root.accent, Style.selectedFillAlpha)
                  : (cellMouse.containsMouse ? root.hoverFill : "transparent")
                border.width: picked ? 1 : 0
                border.color: root.accent
                Text {
                  anchors.centerIn: parent
                  text: iconCell.modelData
                  color: iconCell.picked ? root.accent : root.text
                  font.family: Style.font.family
                  font.pixelSize: Style.font.icon
                }
                MouseArea {
                  id: cellMouse
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: { editorCard.pickedIcon = iconCell.modelData; customInput.text = "" }
                }
              }
            }
          }

          Rectangle {
            width: parent.width
            height: Style.space(28)
            radius: Style.cornerRadius
            color: Util.alpha(root.text, Style.normalFillAlpha)
            border.width: 1
            border.color: Util.alpha(customInput.activeFocus ? root.accent : root.text, customInput.activeFocus ? Style.selectedBorderAlpha : Style.hoverBorderAlpha)
            TextInput {
              id: customInput
              anchors { fill: parent; leftMargin: Style.space(8); rightMargin: Style.space(8) }
              verticalAlignment: TextInput.AlignVCenter
              clip: true
              color: root.text
              selectionColor: Util.alpha(root.accent, Style.selectionFillAlpha)
              selectedTextColor: root.text
              font.family: Style.font.family
              font.pixelSize: Style.font.body
              maximumLength: 8
              KeyNavigation.tab: nameInput
              Text {
                anchors.verticalCenter: parent.verticalCenter
                visible: !customInput.text
                text: "Or paste any glyph / emoji"
                color: Util.alpha(root.text, 0.35)
                font: customInput.font
              }
            }
          }

          Item {
            width: parent.width
            height: Style.space(28)

            Repeater {
              model: [
                { key: "remove", label: "Remove", show: !root.editorIsNew && root.indexOfSpace(root.editorId) !== -1 && root.spaces.length > 1 },
                { key: "cancel", label: "Cancel", show: true },
                { key: "save", label: "Save", show: true }
              ]
              Rectangle {
                id: btn
                required property var modelData
                visible: modelData.show
                readonly property bool primary: modelData.key === "save"
                x: modelData.key === "remove" ? 0
                  : modelData.key === "cancel" ? parent.width - width * 2 - Style.space(6)
                  : parent.width - width
                width: Style.space(70)
                height: parent.height
                radius: Style.cornerRadius
                color: primary ? (btnMouse.containsMouse ? Util.alpha(root.accent, 0.85) : root.accent)
                  : (btnMouse.containsMouse ? root.hoverFill : Util.alpha(root.text, Style.normalFillAlpha))
                border.width: primary ? 0 : 1
                border.color: modelData.key === "remove" ? Util.alpha(Color.urgent, 0.6) : Util.alpha(root.text, Style.hoverBorderAlpha)
                Text {
                  anchors.centerIn: parent
                  text: btn.modelData.label
                  color: btn.primary ? root.background : (btn.modelData.key === "remove" ? Color.urgent : root.text)
                  font.family: Style.font.family
                  font.pixelSize: Style.font.bodySmall
                  font.weight: btn.primary ? Font.DemiBold : Font.Normal
                }
                MouseArea {
                  id: btnMouse
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: {
                    if (btn.modelData.key === "save") editorCard.save()
                    else if (btn.modelData.key === "cancel") editorCard.cancel()
                    else root.removeEditorSpace()
                  }
                }
              }
            }
          }
        }
      }
    }
  }

}
