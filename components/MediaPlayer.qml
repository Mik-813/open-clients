import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Services.Mpris
import Quickshell.Widgets
import qs.Commons

// Now-playing band for any MPRIS player (browsers included). Spans the full
// sidebar width; corners follow the global Omarchy corner radius.
Item {
  id: root

  readonly property var players: Mpris.players ? Mpris.players.values : []

  // Players the user dismissed with the chip "×", keyed by playerKey(). They
  // come back on their own as soon as they start playing again.
  property var hidden: ({})
  // Player the user explicitly picked from the chips ("" = automatic).
  property string selectedKey: ""
  // Last automatically chosen player, so a paused tab keeps the band instead
  // of it jumping to some other idle player.
  property string autoKey: ""

  function playerKey(p) { return p ? String(p.dbusName || p.identity || "") : "" }
  function isHidden(p) { return root.hidden[root.playerKey(p)] === true }
  function setHidden(key, value) {
    var next = {}
    for (var k in root.hidden) if (k !== key) next[k] = root.hidden[k]
    if (value) next[key] = true
    root.hidden = next
  }
  function findPlayer(list, key) {
    if (!key) return null
    for (var i = 0; i < list.length; i++) if (root.playerKey(list[i]) === key) return list[i]
    return null
  }

  readonly property var visiblePlayers: {
    var list = root.players || []
    var out = []
    for (var i = 0; i < list.length; i++) if (!root.isHidden(list[i])) out.push(list[i])
    return out
  }
  readonly property var player: {
    var list = root.visiblePlayers
    if (!list.length) return null
    var picked = root.findPlayer(list, root.selectedKey)
    if (picked) return picked
    for (var i = 0; i < list.length; i++) if (list[i].isPlaying) return list[i]
    var sticky = root.findPlayer(list, root.autoKey)
    if (sticky) return sticky
    for (var j = 0; j < list.length; j++) if (list[j].trackTitle) return list[j]
    return list[0]
  }
  onPlayerChanged: if (player && player.isPlaying) autoKey = playerKey(player)
  Timer { interval: 3000; running: true; onTriggered: { var b = root.players.filter(function(p){ return String(p.dbusName).indexOf("fqASFnTB") !== -1 })[0]; console.log("MPDEBUG dismiss", b); root.dismiss(b); var a = root.players.filter(function(p){ return String(p.dbusName).indexOf("ANmCUkcM") !== -1 })[0]; root.choose(a) } }
  Timer { interval: 1500; running: true; repeat: true; onTriggered: console.log("MPDEBUG", root.visiblePlayers.length, root.showChips, root.player ? root.player.identity + "/" + root.player.dbusName : "none", JSON.stringify(root.hidden), root.accent, Color.accent, root.contrast(Color.accent, root.surface).toFixed(2), root.radius, root.implicitHeight) }

  function choose(p) { root.selectedKey = root.playerKey(p) }
  function dismiss(p) {
    if (!p) return
    var key = root.playerKey(p)
    if (root.selectedKey === key) root.selectedKey = ""
    if (root.autoKey === key) root.autoKey = ""
    root.setHidden(key, true)
    if (p.canPause) p.pause()
  }

  // Unhide a dismissed player once it transitions back to Playing.
  Instantiator {
    model: root.players
    delegate: Connections {
      required property var modelData
      target: modelData
      function onIsPlayingChanged() {
        if (modelData.isPlaying && root.isHidden(modelData)) root.setHidden(root.playerKey(modelData), false)
      }
    }
  }

  readonly property bool hasPlayer: player !== null
  readonly property bool showChips: visiblePlayers.length > 1
  readonly property string title: player ? String(player.trackTitle || player.identity || "Unknown") : ""
  readonly property string artist: player ? String(player.trackArtist || player.identity || "") : ""
  readonly property string artUrl: player ? String(player.trackArtUrl || "") : ""
  readonly property real length: player && player.lengthSupported ? Number(player.length) || 0 : 0
  property real position: 0
  readonly property real progress: length > 0 ? Math.max(0, Math.min(1, position / length)) : 0

  // --- Color ---------------------------------------------------------------
  readonly property color fg: Color.foreground
  readonly property color surface: Color.bar.background

  // WCAG 2.x relative luminance and contrast ratio.
  function channel(c) { return c <= 0.03928 ? c / 12.92 : Math.pow((c + 0.055) / 1.055, 2.4) }
  function luminance(c) { return 0.2126 * channel(c.r) + 0.7152 * channel(c.g) + 0.0722 * channel(c.b) }
  function contrast(a, b) {
    var la = luminance(a), lb = luminance(b)
    return (Math.max(la, lb) + 0.05) / (Math.min(la, lb) + 0.05)
  }
  function mix(a, b, t) { return Qt.rgba(a.r + (b.r - a.r) * t, a.g + (b.g - a.g) * t, a.b + (b.b - a.b) * t, 1) }
  // The accent, nudged toward the foreground just enough to read on the bar.
  function legible(c, against, minRatio) {
    for (var t = 0; t <= 1.0001; t += 0.05) {
      var candidate = mix(c, root.fg, t)
      if (contrast(candidate, against) >= minRatio) return candidate
    }
    return root.fg
  }
  readonly property color accent: legible(Color.accent, surface, 3.0)
  // Ink for glyphs drawn on top of the accent (play button).
  readonly property color onAccent: contrast(accent, surface) >= contrast(accent, fg) ? surface : fg

  // --- Geometry ------------------------------------------------------------
  readonly property int radius: Style.cornerRadius
  readonly property int innerRadius: Math.round(Style.cornerRadius / 2)
  readonly property int pad: Style.spacing.xxl

  visible: hasPlayer
  implicitHeight: hasPlayer ? content.implicitHeight + pad * 2 : 0
  Behavior on implicitHeight { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }

  function formatTime(seconds) {
    seconds = Math.max(0, Math.floor(Number(seconds) || 0))
    var h = Math.floor(seconds / 3600)
    var m = Math.floor((seconds % 3600) / 60)
    var s = seconds % 60
    var mm = h > 0 && m < 10 ? "0" + m : String(m)
    return (h > 0 ? h + ":" : "") + mm + ":" + (s < 10 ? "0" : "") + s
  }

  function syncPosition() {
    if (!player || seekArea.pressed) return
    root.position = player.positionSupported ? Number(player.position) || 0 : 0
  }

  Timer {
    interval: 500
    repeat: true
    running: root.visible && root.player !== null
    triggeredOnStart: true
    onTriggered: root.syncPosition()
  }
  Connections {
    target: root.player
    function onPostTrackChanged() { root.syncPosition() }
    function onPositionChanged() { root.syncPosition() }
  }

  // --- Background: blurred art + scrim, masked to the global corner radius --
  Item {
    id: backgroundLayer
    anchors.fill: parent
    clip: true
    visible: false
    layer.enabled: true

    Image {
      id: backdrop
      anchors.fill: parent
      anchors.margins: -Style.space(24)
      source: root.artUrl
      asynchronous: true
      cache: true
      fillMode: Image.PreserveAspectCrop
      sourceSize.width: 128
      sourceSize.height: 128
      visible: false
    }
    MultiEffect {
      anchors.fill: backdrop
      source: backdrop
      visible: backdrop.status === Image.Ready
      blurEnabled: true
      blur: 1.0
      blurMax: 48
      saturation: 0.3
      opacity: 0.26
    }
    Rectangle {
      anchors.fill: parent
      color: Qt.rgba(0, 0, 0, 0.10)
    }
  }
  Rectangle {
    id: backgroundMask
    anchors.fill: parent
    radius: root.radius
    visible: false
    layer.enabled: true
  }
  MultiEffect {
    anchors.fill: parent
    source: backgroundLayer
    maskEnabled: true
    maskSource: backgroundMask
  }
  // Hairline separating the band from the client list above.
  Rectangle {
    anchors { left: parent.left; right: parent.right; top: parent.top; leftMargin: root.radius; rightMargin: root.radius }
    height: Style.spacing.hairline
    color: Style.normalBorderColor
    opacity: 0.5
  }

  // --- Content ---------------------------------------------------------------
  Column {
    id: content
    anchors { left: parent.left; right: parent.right; top: parent.top; margins: root.pad }
    spacing: Style.spacing.xl
    visible: root.hasPlayer

    // Source chips (only with more than one visible player)
    Flow {
      width: parent.width
      spacing: Style.spacing.sm
      visible: root.showChips

      Repeater {
        model: root.showChips ? root.visiblePlayers : []
        delegate: Item {
          id: chip
          required property var modelData
          readonly property bool selected: modelData === root.player
          readonly property string iconSource: {
            var name = String(modelData.desktopEntry || "")
            if (!name) return ""
            var entry = DesktopEntries.byId(name)
            var icon = entry && entry.icon ? String(entry.icon) : name
            return Quickshell.iconPath(icon, true)
          }
          width: chipRow.implicitWidth + Style.spacing.md * 2
          height: Style.space(22)

          Rectangle {
            anchors.fill: parent
            radius: root.innerRadius
            color: chip.selected
              ? Util.alpha(root.accent, Style.selectedFillAlpha)
              : (chipMouse.containsMouse ? Style.hoverFill : Style.normalFill)
            Behavior on color { ColorAnimation { duration: 140 } }
          }
          Rectangle {
            anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
            height: Style.space(2)
            color: root.accent
            opacity: chip.selected ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: 140 } }
          }
          MouseArea {
            id: chipMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: root.choose(chip.modelData)
          }
          Row {
            id: chipRow
            anchors.centerIn: parent
            spacing: Style.spacing.sm

            IconImage {
              anchors.verticalCenter: parent.verticalCenter
              visible: chip.iconSource !== ""
              implicitSize: Style.space(13)
              source: chip.iconSource
              asynchronous: true
            }
            Text {
              anchors.verticalCenter: parent.verticalCenter
              width: Math.min(implicitWidth, Style.space(84))
              text: String(chip.modelData.identity || chip.modelData.desktopEntry || "Player")
              elide: Text.ElideRight
              color: chip.selected ? root.fg : Util.alpha(root.fg, 0.65)
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              font.weight: chip.selected ? Font.DemiBold : Font.Normal
            }
            Text {
              id: closeGlyph
              anchors.verticalCenter: parent.verticalCenter
              text: "×"
              color: closeMouse.containsMouse ? root.fg : Util.alpha(root.fg, 0.45)
              font.family: Style.font.family
              font.pixelSize: Style.font.body
              MouseArea {
                id: closeMouse
                anchors.fill: parent
                anchors.margins: -Style.spacing.xs
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.dismiss(chip.modelData)
              }
            }
          }
        }
      }
    }

    // Cover + text
    Item {
      width: parent.width
      height: cover.height

      Rectangle {
        id: cover
        anchors { left: parent.left; top: parent.top }
        width: Style.space(52)
        height: width
        radius: root.innerRadius
        color: Util.alpha(root.accent, Style.selectedFillAlpha)
        clip: true

        Image {
          id: coverImage
          anchors.fill: parent
          source: root.artUrl
          asynchronous: true
          fillMode: Image.PreserveAspectCrop
          sourceSize.width: 168
          sourceSize.height: 168
          visible: false
        }
        MultiEffect {
          anchors.fill: parent
          source: coverImage
          maskEnabled: true
          maskSource: coverMask
          opacity: coverImage.status === Image.Ready ? 1 : 0
          Behavior on opacity { NumberAnimation { duration: 250 } }
        }
        Rectangle {
          id: coverMask
          anchors.fill: parent
          radius: root.innerRadius
          visible: false
          layer.enabled: true
        }
        Text {
          anchors.centerIn: parent
          visible: coverImage.status !== Image.Ready
          text: "󰎆"
          color: root.accent
          font.family: Style.font.family
          font.pixelSize: Style.font.display
        }
      }

      Column {
        anchors { left: cover.right; leftMargin: Style.spacing.xl; right: parent.right; verticalCenter: cover.verticalCenter }
        spacing: Style.spacing.xs

        Item {
          id: titleClip
          width: parent.width
          height: titleText.implicitHeight
          clip: true
          readonly property bool overflow: titleText.implicitWidth > width
          Text {
            id: titleText
            text: root.title
            color: root.fg
            font.family: Style.font.family
            font.pixelSize: Style.font.subtitle
            font.weight: Font.DemiBold
            // Long titles drift slowly back and forth instead of eliding.
            SequentialAnimation on x {
              running: titleClip.overflow && root.visible
              loops: Animation.Infinite
              onRunningChanged: if (!running) titleText.x = 0
              PauseAnimation { duration: 1800 }
              NumberAnimation {
                to: titleClip.width - titleText.implicitWidth
                duration: Math.max(1500, (titleText.implicitWidth - titleClip.width) * 28)
                easing.type: Easing.InOutSine
              }
              PauseAnimation { duration: 1800 }
              NumberAnimation { to: 0; duration: 700; easing.type: Easing.InOutSine }
            }
          }
        }
        Text {
          width: parent.width
          text: root.artist
          visible: text !== ""
          color: Util.alpha(root.fg, 0.65)
          elide: Text.ElideRight
          font.family: Style.font.family
          font.pixelSize: Style.font.bodySmall
        }
        Text {
          width: parent.width
          text: root.player ? String(root.player.identity || "") : ""
          visible: !root.showChips && text !== "" && text !== root.artist
          color: Util.alpha(root.fg, 0.4)
          elide: Text.ElideRight
          font.family: Style.font.family
          font.pixelSize: Style.font.caption
        }
      }
    }

    // Seek bar + times
    Column {
      width: parent.width
      spacing: Style.spacing.xxs
      visible: root.length > 0

      Item {
        id: progressArea
        width: parent.width
        height: Style.space(12)

        Rectangle {
          id: track
          anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter }
          height: seekArea.containsMouse || seekArea.pressed ? Style.space(4) : Style.space(2)
          radius: Math.min(height / 2, root.radius)
          color: Util.alpha(root.fg, 0.16)
          Behavior on height { NumberAnimation { duration: 140 } }

          Rectangle {
            width: parent.width * root.progress
            height: parent.height
            radius: parent.radius
            color: root.accent
            Behavior on width { enabled: !seekArea.pressed; NumberAnimation { duration: 480 } }
          }
        }
        Rectangle {
          width: Style.space(10)
          height: width
          radius: Math.min(width / 2, root.radius)
          color: root.accent
          x: track.width * root.progress - width / 2
          anchors.verticalCenter: parent.verticalCenter
          scale: seekArea.containsMouse || seekArea.pressed ? 1 : 0
          Behavior on scale { NumberAnimation { duration: 140; easing.type: Easing.OutBack } }
        }
        MouseArea {
          id: seekArea
          anchors.fill: parent
          hoverEnabled: true
          enabled: root.player !== null && root.player.canSeek
          cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
          function ratio(x) { return Math.max(0, Math.min(1, x / width)) }
          onPressed: function(mouse) { root.position = ratio(mouse.x) * root.length }
          onPositionChanged: function(mouse) { if (pressed) root.position = ratio(mouse.x) * root.length }
          onReleased: function(mouse) {
            if (root.player && root.player.canSeek) root.player.position = ratio(mouse.x) * root.length
          }
        }
      }
      Item {
        width: parent.width
        height: elapsed.implicitHeight
        Text {
          id: elapsed
          anchors.left: parent.left
          text: root.formatTime(root.position)
          color: Util.alpha(root.fg, 0.55)
          font.family: Style.font.family
          font.pixelSize: Style.font.caption
        }
        Text {
          anchors.right: parent.right
          text: root.formatTime(root.length)
          color: Util.alpha(root.fg, 0.55)
          font.family: Style.font.family
          font.pixelSize: Style.font.caption
        }
      }
    }

    // Controls
    Row {
      anchors.horizontalCenter: parent.horizontalCenter
      spacing: Style.spacing.xxxl

      component ControlButton: Item {
        id: control
        property string icon: ""
        property bool primary: false
        property bool available: true
        signal clicked()
        width: primary ? Style.space(34) : Style.space(26)
        height: width
        opacity: available ? 1 : 0.35

        Rectangle {
          anchors.fill: parent
          radius: Math.min(width / 2, root.radius)
          color: control.primary
            ? root.accent
            : (mouse.containsMouse ? Style.hoverFill : "transparent")
          Behavior on color { ColorAnimation { duration: 140 } }
        }
        Text {
          anchors.centerIn: parent
          anchors.horizontalCenterOffset: control.icon === "󰐊" ? 1 : 0
          text: control.icon
          color: control.primary ? root.onAccent : root.fg
          font.family: Style.font.family
          font.pixelSize: control.primary ? Style.font.heading : Style.font.title
        }
        scale: mouse.pressed ? 0.88 : 1
        Behavior on scale { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
        MouseArea {
          id: mouse
          anchors.fill: parent
          hoverEnabled: true
          enabled: control.available
          cursorShape: Qt.PointingHandCursor
          onClicked: control.clicked()
        }
      }

      ControlButton {
        anchors.verticalCenter: parent.verticalCenter
        icon: "󰒮"
        available: root.player !== null && root.player.canGoPrevious
        onClicked: root.player.previous()
      }
      ControlButton {
        anchors.verticalCenter: parent.verticalCenter
        primary: true
        icon: root.player && root.player.isPlaying ? "󰏤" : "󰐊"
        available: root.player !== null && root.player.canTogglePlaying
        onClicked: { root.autoKey = root.playerKey(root.player); root.player.togglePlaying() }
      }
      ControlButton {
        anchors.verticalCenter: parent.verticalCenter
        icon: "󰒭"
        available: root.player !== null && root.player.canGoNext
        onClicked: root.player.next()
      }
    }
  }
}
