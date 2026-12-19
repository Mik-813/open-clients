import QtQuick
import QtQuick.Shapes
import QtQuick.Controls
import Quickshell
import Quickshell.Services.SystemTray
import Quickshell.Widgets
import qs.Commons
import qs.Ui

// "Slot 0" of the sidebar taskbar: the system tray (StatusNotifier items) plus
// windows parked on the hidden special:tray workspace. Pinned below the slot
// list with the same gutter, row and tile geometry as the slot rows in
// OpenClients.qml. Apps are always visible as an icon grid (only showing
// "Tray empty" when nothing is present); the last-selected tile keeps a
// low-opacity selection border while the tray is not active.
Item {
  id: root

  property color background: Color.bar.background
  property bool animate: true
  property bool selected: false
  // Hairline above the row, shown while the slot list above it scrolls.
  property bool divider: false
  property int highlightIndex: -1
  // Client objects parked on special:tray (see OpenClients.qml trayClients).
  property var hiddenClients: []
  // Geometry shared with the slot delegates in OpenClients.qml.
  property real sideMargin: 7
  property real gutterWidth: Style.space(33)
  property real tileSize: Style.space(46)
  property real verticalPadding: Style.space(6)
  property real minHeight: Style.space(58)

  signal selectRequested()
  signal tileSelected(int index)
  signal restoreClient(string address)
  signal iconCropped(string address, string originalSource, string cachedPath)
  signal iconFailed(string address, string failedSource)

  readonly property color hoverFill: Style.hoverFillFor(Color.bar.text, Color.accent, Color.urgent)
  readonly property var trayItems: SystemTray.items.values
  // Real tray items first, then parked windows; indices match OpenClients'
  // trayHighlight.
  readonly property var entries: {
    var out = []
    for (var i = 0; i < trayItems.length; i++)
      if (trayItems[i].status !== Status.Passive) out.push({ kind: "tray", item: trayItems[i] })
    for (var j = 0; j < hiddenClients.length; j++) out.push({ kind: "window", client: hiddenClients[j] })
    return out
  }
  readonly property bool showIcons: entries.length > 0
  readonly property real areaWidth: width - sideMargin * 2 - gutterWidth - 1
  readonly property int maxPerRow: Math.max(1, Math.floor(areaWidth / tileSize))
  readonly property int rowCount: Math.ceil(entries.length / maxPerRow)
  readonly property int perRow: rowCount > 0 ? Math.ceil(entries.length / rowCount) : 1
  readonly property real gridHeight: showIcons ? rowCount * tileSize : 0

  // Same rhythm as a slot: max(58, rows * 46 + 12).
  implicitHeight: Math.max(minHeight, (showIcons ? gridHeight : tileSize) + verticalPadding * 2)

  // ---- activation ---------------------------------------------------------

  function activateEntry(index) {
    var entry = entries[index]
    if (!entry) return "empty"
    if (entry.kind === "window") {
      restoreClient(String(entry.client.address))
      return "restored"
    }
    var item = entry.item
    if (item.onlyMenu) {
      var tile = tileRepeater.itemAt(index)
      if (tile) openTrayMenu(item, tile)
      return "menu"
    }
    item.activate()
    return "activated"
  }

  // Open the app's menu with the first row highlighted; menu-less items
  // activate directly and parked windows restore into a slot.
  function openMenuForEntry(index) {
    var entry = entries[index]
    if (!entry) return "empty"
    if (entry.kind === "window") {
      restoreClient(String(entry.client.address))
      return "restored"
    }
    var item = entry.item
    var tile = tileRepeater.itemAt(index)
    if (item.menu && tile) {
      openTrayMenu(item, tile)
      return "menu"
    }
    item.activate()
    return "activated"
  }

  // ---- keyboard menu navigation -------------------------------------------

  property int menuHighlight: -1

  function menuRowNavigable(i) {
    var row = trayMenuRepeater.itemAt(i)
    return !!row && row.navigable
  }

  function menuMove(direction) {
    if (!menuOpen) return "closed"
    var count = trayMenuRepeater.count
    if (!count) return "empty"
    var step = direction < 0 ? -1 : 1
    var i = menuHighlight < 0 ? (step > 0 ? -1 : count) : menuHighlight
    for (var n = 0; n < count; n++) {
      i = (i + step + count) % count
      if (menuRowNavigable(i)) {
        menuHighlight = i
        revealMenuRow(i)
        return "ok"
      }
    }
    return "empty"
  }

  function revealMenuRow(i) {
    var row = trayMenuRepeater.itemAt(i)
    if (!row) return
    if (row.y < trayMenuFlick.contentY) trayMenuFlick.contentY = row.y
    else if (row.y + row.height > trayMenuFlick.contentY + trayMenuFlick.height)
      trayMenuFlick.contentY = row.y + row.height - trayMenuFlick.height
  }

  function menuActivate() {
    if (!menuOpen) return "closed"
    if (!menuRowNavigable(menuHighlight)) return menuMove(1)
    var row = trayMenuRepeater.itemAt(menuHighlight)
    if (row.modelData.hasChildren) {
      trayMenuFlick.contentY = 0
      enterSubmenu(row.modelData, row.rowText)
      return "submenu"
    }
    row.modelData.triggered()
    close()
    return "triggered"
  }

  function menuBack() {
    if (!menuOpen) return "closed"
    if (submenuDepth > 0) {
      trayMenuFlick.contentY = 0
      leaveSubmenu()
      return "back"
    }
    close()
    return "closed"
  }

  function menuState() {
    var row = trayMenuRepeater.itemAt(menuHighlight)
    return { depth: submenuDepth, highlight: menuHighlight, text: row ? row.rowText : "" }
  }

  // The model fills asynchronously after opening or changing level.
  function highlightFirstMenuRow() {
    menuHighlight = -1
    if (menuOpen) menuMove(1)
  }

  onCurrentChildrenChanged: Qt.callLater(highlightFirstMenuRow)

  // ---- context menu -------------------------------------------------------
  // QsMenuEntry/SystemTrayItem.display() needs Quickshell in QApplication
  // mode, which Omarchy's shell is not, so the menu is rendered in-shell the
  // same way Omarchy's bar tray does it (QsMenuOpener + submenu stack).

  property bool menuOpen: false
  property var activeTrayItem: null
  property var activeTrayAnchor: null
  property var submenuStack: []
  property bool menuLevelSettling: false
  readonly property int submenuDepth: submenuStack.length
  readonly property string currentTitle: submenuDepth > 0 ? submenuStack[submenuDepth - 1].title : ""
  readonly property var currentChildren: submenuDepth > 0
    ? submenuStack[submenuDepth - 1].opener.children
    : trayMenuOpener.children

  // PopupCard positions itself from the bar edge; the sidebar is on the right.
  QtObject {
    id: popupHost
    property string position: "right"
    property var activePopout: null
    function requestPopout(key) { activePopout = key }
    function releasePopout(key) { if (activePopout === key) activePopout = null }
  }

  Component {
    id: submenuOpenerComponent
    QsMenuOpener {}
  }

  Timer {
    id: menuLevelSettleTimer
    interval: 250
    onTriggered: root.menuLevelSettling = false
  }

  function settleMenuLevel() {
    menuLevelSettling = true
    menuLevelSettleTimer.restart()
  }

  function resetTrayMenu() {
    menuLevelSettling = false
    menuLevelSettleTimer.stop()
    trayMenuFlick.contentY = 0
    // Deepest opener first: a child entry is owned by its parent's model.
    var openers = submenuStack
    submenuStack = []
    for (var i = openers.length - 1; i >= 0; i--) openers[i].opener.destroy()
  }

  function enterSubmenu(entry, title) {
    var opener = submenuOpenerComponent.createObject(root, { menu: entry })
    if (!opener) return
    var stack = submenuStack.slice()
    stack.push({ opener: opener, title: title })
    submenuStack = stack
    settleMenuLevel()
  }

  function leaveSubmenu() {
    if (!submenuStack.length) return
    var stack = submenuStack.slice()
    var top = stack.pop()
    submenuStack = stack
    top.opener.destroy()
    settleMenuLevel()
  }

  function close() { menuOpen = false }

  function openTrayMenu(item, anchorItem, mouse) {
    if (!item) return
    if (!item.menu) {
      var point = anchorItem.QsWindow.contentItem.mapFromItem(anchorItem,
        mouse ? mouse.x : anchorItem.width / 2, mouse ? mouse.y : anchorItem.height / 2)
      item.display(anchorItem.QsWindow.window, point.x, point.y)
      return
    }
    resetTrayMenu()
    activeTrayItem = item
    activeTrayAnchor = anchorItem
    menuOpen = true
  }

  QsMenuOpener {
    id: trayMenuOpener
    menu: root.activeTrayItem ? root.activeTrayItem.menu : null
  }

  PopupCard {
    id: trayMenuPopup
    anchorItem: root.activeTrayAnchor || root
    owner: root
    bar: popupHost
    open: root.menuOpen
    onVisibleChanged: if (!visible) root.resetTrayMenu()
    padding: Style.space(8)
    borderColor: Util.alpha(Color.popups.text, 0.45)
    contentWidth: trayMenuPopup.fittedContentWidth(Style.space(232))
    contentHeight: trayMenuPopup.fittedContentHeight(menuHeaderHeight + trayMenuColumn.implicitHeight, Style.space(420))

    readonly property int menuHeaderHeight: menuHeader.visible ? menuHeader.implicitHeight : 0

    Column {
      id: trayMenuLayout
      anchors.fill: parent
      spacing: 0

      Column {
        id: menuHeader
        visible: root.submenuDepth > 0
        width: trayMenuLayout.width
        spacing: 0

        Item {
          width: menuHeader.width
          implicitHeight: Style.space(30)

          Rectangle {
            anchors.fill: parent
            radius: Math.max(2, Style.cornerRadius)
            color: backMouse.containsMouse ? Style.hoverFillFor(Color.popups.text, Color.popups.text) : "transparent"
          }
          Text {
            anchors.verticalCenter: parent.verticalCenter
            anchors.left: parent.left
            width: Style.space(22)
            horizontalAlignment: Text.AlignHCenter
            text: "\uf053"
            color: Color.popups.text
            font.family: Style.font.family
            font.pixelSize: Style.font.bodySmall
          }
          Text {
            textFormat: Text.PlainText
            anchors.verticalCenter: parent.verticalCenter
            anchors.left: parent.left
            anchors.leftMargin: Style.space(28)
            anchors.right: parent.right
            anchors.rightMargin: Style.space(10)
            text: root.currentTitle
            color: Color.popups.text
            font.family: Style.font.family
            font.pixelSize: Style.font.bodySmall
            elide: Text.ElideRight
          }
          MouseArea {
            id: backMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: {
              if (root.menuLevelSettling) return
              trayMenuFlick.contentY = 0
              root.leaveSubmenu()
            }
          }
        }

        Item {
          width: menuHeader.width
          implicitHeight: Style.space(11)
          Rectangle {
            anchors { left: parent.left; right: parent.right; leftMargin: Style.space(10); rightMargin: Style.space(10); verticalCenter: parent.verticalCenter }
            height: 1
            color: Color.popups.border
            opacity: 0.45
          }
        }
      }

      Flickable {
        id: trayMenuFlick
        width: trayMenuLayout.width
        height: trayMenuLayout.height - trayMenuPopup.menuHeaderHeight
        contentWidth: width
        contentHeight: trayMenuColumn.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        flickableDirection: Flickable.VerticalFlick
        interactive: contentHeight > height
        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

        Column {
          id: trayMenuColumn
          width: trayMenuFlick.width
          spacing: 0

          Repeater {
            id: trayMenuRepeater
            model: root.currentChildren
            onCountChanged: if (root.menuHighlight < 0 || !root.menuRowNavigable(root.menuHighlight)) Qt.callLater(root.highlightFirstMenuRow)

            delegate: Item {
              id: menuRow
              required property var modelData
              required property int index

              readonly property string rowText: String(modelData.text || "")
              readonly property string activeTitle: root.activeTrayItem ? String(root.activeTrayItem.title || root.activeTrayItem.id || "") : ""
              readonly property bool atRoot: root.submenuDepth === 0
              readonly property bool rootTitleEntry: atRoot && index === 0 && modelData.hasChildren && rowText.toLowerCase() === activeTitle.toLowerCase()
              readonly property bool leadingSeparator: atRoot && modelData.isSeparator && index <= 1
              readonly property bool hiddenRow: rootTitleEntry || leadingSeparator
              readonly property bool navigable: !hiddenRow && !modelData.isSeparator && modelData.enabled
              readonly property bool keyHighlighted: root.menuHighlight === index && navigable

              visible: !hiddenRow
              width: trayMenuColumn.width
              implicitHeight: hiddenRow ? 0 : (modelData.isSeparator ? Style.space(11) : Style.space(30))
              opacity: modelData.enabled ? 1.0 : 0.45

              Rectangle {
                visible: menuRow.modelData.isSeparator
                anchors { left: parent.left; right: parent.right; leftMargin: Style.space(10); rightMargin: Style.space(10); verticalCenter: parent.verticalCenter }
                height: 1
                color: Color.popups.border
                opacity: 0.45
              }
              Rectangle {
                visible: !menuRow.modelData.isSeparator
                anchors.fill: parent
                radius: Math.max(2, Style.cornerRadius)
                color: menuRow.keyHighlighted ? Style.hoverFillFor(Color.popups.text, Color.popups.text) : "transparent"
              }
              Text {
                textFormat: Text.PlainText
                visible: !menuRow.modelData.isSeparator && menuRow.modelData.buttonType !== QsMenuButtonType.None
                anchors.verticalCenter: parent.verticalCenter
                anchors.left: parent.left
                width: Style.space(22)
                horizontalAlignment: Text.AlignHCenter
                text: menuRow.modelData.checkState === Qt.Checked ? "\uf00c" : ""
                color: Color.popups.text
                font.family: Style.font.family
                font.pixelSize: Style.font.bodySmall
              }
              Image {
                id: menuIcon
                visible: !menuRow.modelData.isSeparator && String(menuRow.modelData.icon || "") !== ""
                anchors.verticalCenter: parent.verticalCenter
                anchors.left: parent.left
                anchors.leftMargin: Style.space(24)
                width: Style.space(16)
                height: Style.space(16)
                fillMode: Image.PreserveAspectFit
                sourceSize.width: width * Screen.devicePixelRatio
                sourceSize.height: height * Screen.devicePixelRatio
                source: menuRow.modelData.icon
              }
              Text {
                textFormat: Text.PlainText
                visible: !menuRow.modelData.isSeparator
                anchors.verticalCenter: parent.verticalCenter
                anchors.left: parent.left
                anchors.leftMargin: menuIcon.visible ? Style.space(46) : Style.space(28)
                anchors.right: submenuGlyph.left
                anchors.rightMargin: Style.space(8)
                text: menuRow.rowText
                color: Color.popups.text
                font.family: Style.font.family
                font.pixelSize: Style.font.bodySmall
                elide: Text.ElideRight
              }
              Text {
                id: submenuGlyph
                visible: !menuRow.modelData.isSeparator && menuRow.modelData.hasChildren
                anchors.verticalCenter: parent.verticalCenter
                anchors.right: parent.right
                anchors.rightMargin: Style.space(10)
                text: "\uf054"
                color: Color.popups.text
                font.family: Style.font.family
                font.pixelSize: Style.font.bodySmall
              }
              MouseArea {
                id: rowMouse
                anchors.fill: parent
                hoverEnabled: true
                enabled: !menuRow.modelData.isSeparator && menuRow.modelData.enabled
                cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                onContainsMouseChanged: if (containsMouse && menuRow.navigable) root.menuHighlight = menuRow.index
                onClicked: {
                  if (root.menuLevelSettling) return
                  if (menuRow.modelData.hasChildren) {
                    trayMenuFlick.contentY = 0
                    root.enterSubmenu(menuRow.modelData, menuRow.rowText)
                  } else {
                    menuRow.modelData.triggered()
                    root.close()
                  }
                }
              }
            }
          }
        }
      }
    }
  }

  // ---- row ----------------------------------------------------------------

  Rectangle {
    anchors.fill: parent
    color: root.background
  }

  Rectangle {
    visible: root.selected
    anchors.fill: parent
    color: "transparent"
    clip: true
    Rectangle { anchors.fill: parent; color: Color.bar.background }
    // Subtle looping coin-style shine sweeping across the selected slot.
    Rectangle {
      id: selShine
      visible: root.animate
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
        running: root.selected && root.animate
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
    Shape {
      anchors { left: parent.left; verticalCenter: parent.verticalCenter }
      width: Style.space(7)
      height: Style.space(12)
      preferredRendererType: Shape.CurveRenderer
      ShapePath {
        strokeWidth: 0
        strokeColor: "transparent"
        fillColor: Color.accent
        startX: 0; startY: 0
        PathLine { x: Style.space(7); y: Style.space(6) }
        PathLine { x: 0; y: Style.space(12) }
        PathLine { x: 0; y: 0 }
      }
    }
  }

  Rectangle {
    visible: root.divider && !root.selected
    anchors { left: parent.left; right: parent.right; top: parent.top }
    height: 1
    color: Util.alpha(Color.bar.text, 0.10)
  }

  // Clicking the tray row outside a tile selects the tray slot (and nothing more).
  MouseArea {
    anchors.fill: parent
    acceptedButtons: Qt.LeftButton
    cursorShape: root.selected ? Qt.ArrowCursor : Qt.PointingHandCursor
    onClicked: root.selectRequested()
  }

  Text {
    id: gutter
    x: root.sideMargin
    width: root.gutterWidth
    anchors.verticalCenter: parent.verticalCenter
    text: "0"
    color: root.selected ? Color.bar.text : Color.accent
    font.family: Style.font.family
    font.pixelSize: Style.font.title
    font.weight: Font.Bold
    horizontalAlignment: Text.AlignHCenter
    HoverHandler { id: gutterHover }
    PanelToolTip {
      visible: gutterHover.hovered
      text: "SUPER + 0 select tray slot\nSUPER + [ / ] select tray program\nSUPER + \\ open menu / activate / restore\nSUPER + SHIFT + 0 send focused window to tray"
    }
  }

  // Empty placeholder: laid out like a client row (icon tile + title).
  Item {
    id: summary
    visible: !root.showIcons
    x: root.sideMargin + root.gutterWidth + 1
    width: root.areaWidth
    height: root.tileSize
    anchors.verticalCenter: parent.verticalCenter

    Text {
      id: summaryGlyph
      width: root.tileSize
      height: root.tileSize
      text: "\uf187"
      color: Color.bar.text
      opacity: 0.55
      font.family: Style.font.family
      font.pixelSize: Math.round(root.tileSize * 0.40)
      horizontalAlignment: Text.AlignHCenter
      verticalAlignment: Text.AlignVCenter
    }
    Text {
      anchors.left: summaryGlyph.right
      anchors.leftMargin: 4
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      text: "Tray empty"
      color: Color.bar.text
      opacity: 0.45
      font.family: Style.font.family
      font.pixelSize: Style.font.body
      elide: Text.ElideRight
      maximumLineCount: 1
    }
  }

  Grid {
    visible: root.showIcons
    x: root.sideMargin + root.gutterWidth + 1
    anchors.verticalCenter: parent.verticalCenter
    columns: root.perRow

    Repeater {
      id: tileRepeater
      model: root.showIcons ? root.entries : []

      Item {
        id: tile
        required property var modelData
        required property int index
        readonly property bool isWindow: modelData.kind === "window"
        readonly property bool lastSelected: root.highlightIndex === index
        readonly property bool highlighted: root.selected && lastSelected
        readonly property bool hot: tileMouse.containsMouse || highlighted
        width: root.tileSize
        height: root.tileSize

        Rectangle {
          anchors.fill: parent
          anchors.margins: Style.space(4)
          radius: Style.cornerRadius
          color: tileMouse.containsMouse ? root.hoverFill : "transparent"
          border.width: (tile.highlighted || tile.lastSelected) ? Style.space(2) : 0
          border.color: tile.highlighted ? Color.accent : Util.alpha(Color.accent, 0.35)
        }

        Item {
          anchors.fill: parent
          opacity: tile.hot ? 1.0 : (tile.lastSelected ? 0.75 : 0.55)
          Behavior on opacity { enabled: root.animate; NumberAnimation { duration: 120 } }

          IconImage {
            visible: !tile.isWindow
            anchors.centerIn: parent
            implicitSize: Math.round(root.tileSize * 0.45)
            source: tile.isWindow ? "" : String(tile.modelData.item.icon || "")
            asynchronous: true
          }
          Loader {
            active: tile.isWindow
            anchors.fill: parent
            sourceComponent: ClientIcon {
              client: tile.modelData.client
              onIconCropped: function(address, originalSource, cachedPath) {
                root.iconCropped(address, originalSource, cachedPath)
              }
              onIconFailed: function(address, failedSource) {
                root.iconFailed(address, failedSource)
              }
            }
          }
          // Marks parked windows apart from real tray icons.
          Text {
            visible: tile.isWindow
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.margins: Style.space(5)
            text: "\uf2d0"
            color: Color.accent
            font.family: Style.font.family
            font.pixelSize: Style.font.bodySmall
          }
        }

        PanelToolTip {
          visible: tileMouse.containsMouse && text !== ""
          text: tile.isWindow
            ? String(tile.modelData.client.title || tile.modelData.client.class || "") + "\nClick to restore"
            : String(tile.modelData.item.tooltipTitle || tile.modelData.item.title || tile.modelData.item.id || "")
        }

        MouseArea {
          id: tileMouse
          anchors.fill: parent
          hoverEnabled: true
          acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
          cursorShape: Qt.PointingHandCursor
          onPressed: function(mouse) {
            if (mouse.button !== Qt.RightButton || tile.isWindow) return
            root.tileSelected(tile.index)
            root.openTrayMenu(tile.modelData.item, tile, mouse)
            mouse.accepted = true
          }
          onClicked: function(mouse) {
            if (tile.isWindow) {
              if (mouse.button !== Qt.MiddleButton) root.restoreClient(String(tile.modelData.client.address))
              return
            }
            var item = tile.modelData.item
            if (mouse.button === Qt.MiddleButton) { root.tileSelected(tile.index); item.secondaryActivate(); return }
            if (mouse.button === Qt.RightButton) return
            root.tileSelected(tile.index)
            if (item.onlyMenu) { root.openTrayMenu(item, tile, mouse); return }
            item.activate()
          }
          onWheel: function(wheel) {
            if (tile.isWindow) { wheel.accepted = false; return }
            tile.modelData.item.scroll(wheel.angleDelta.y || wheel.angleDelta.x, wheel.angleDelta.x !== 0 && wheel.angleDelta.y === 0)
          }
        }
      }
    }
  }
}
