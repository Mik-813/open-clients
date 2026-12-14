import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Services.Mpris
import Quickshell.Widgets
import qs.Commons
import "../lib/ArtTint.js" as ArtTint

// Now-playing band for any MPRIS player (browsers included). Spans the full
// sidebar width; behind it the blurred track artwork fades down into transparency.
Item {
  id: root

  // Bound by the host to Hyprland's animations:enabled; gates every animation.
  property bool animate: true

  readonly property var players: Mpris.players ? Mpris.players.values : []

  // Players the user dismissed with the chip close icon, keyed by playerKey(). They
  // come back on their own as soon as they start playing again.
  property var hidden: ({})
  // Player the user explicitly picked from the channel list ("" = automatic).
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
  // Channels the user can switch between: anything that can play or has a track.
  readonly property var channels: {
    var list = root.visiblePlayers
    var out = []
    for (var i = 0; i < list.length; i++) {
      var p = list[i]
      if (p.canPlay || p.isPlaying || p.trackTitle) out.push(p)
    }
    return out
  }
  readonly property var player: {
    var list = root.channels.length ? root.channels : root.visiblePlayers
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

  function choose(p) { root.selectedKey = root.playerKey(p) }
  // Starting playback from the band is exclusive: every other playing player pauses.
  function playExclusive(p) {
    if (!p) return
    var list = root.players || []
    for (var i = 0; i < list.length; i++) {
      var other = list[i]
      if (other !== p && other.isPlaying && other.canPause) other.pause()
    }
    root.selectedKey = root.playerKey(p)
    root.autoKey = root.selectedKey
    if (p.canPlay) p.play()
    else if (p.canTogglePlaying) p.togglePlaying()
  }
  function toggle(p) {
    if (!p) return
    if (p.isPlaying) { if (p.canPause) p.pause() }
    else root.playExclusive(p)
  }
  function dismiss(p) {
    if (!p) return
    var key = root.playerKey(p)
    if (root.selectedKey === key) root.selectedKey = ""
    if (root.autoKey === key) root.autoKey = ""
    root.setHidden(key, true)
    if (p.canPause) p.pause()
  }

  // A player that starts playing (from anywhere) becomes the selected channel;
  // a dismissed one is unhidden.
  Instantiator {
    model: root.players
    delegate: Connections {
      required property var modelData
      target: modelData
      function onIsPlayingChanged() {
        if (!modelData.isPlaying) return
        var key = root.playerKey(modelData)
        if (root.isHidden(modelData)) root.setHidden(key, false)
        root.selectedKey = key
        root.autoKey = key
      }
    }
  }

  readonly property bool hasPlayer: player !== null
  readonly property string title: player ? String(player.trackTitle || player.identity || "Unknown") : ""
  readonly property string artist: player ? String(player.trackArtist || player.identity || "") : ""
  readonly property string artUrl: player ? String(player.trackArtUrl || "") : ""
  readonly property real length: player && player.lengthSupported ? Number(player.length) || 0 : 0
  property real position: 0
  readonly property real progress: length > 0 ? Math.max(0, Math.min(1, position / length)) : 0

  // --- Color ---------------------------------------------------------------
  readonly property color fg: Color.foreground
  // Surface the band sits on; the sidebar passes its own (darker) background.
  property color background: Color.bar.background
  readonly property color surface: background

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
  // Light themes ink accent-filled glyphs with the theme background; the dimmed
  // sidebar surface reads muddy there.
  readonly property bool lightTheme: luminance(Color.background) > luminance(fg)
  readonly property color accentInk: lightTheme ? Color.background : surface
  // Ink for glyphs drawn on top of the accent (play button).
  readonly property color accentGlyph: contrast(accent, accentInk) >= contrast(accent, fg) ? accentInk : fg
  // Channel play buttons use the raw theme accent as their fill.
  readonly property color themeAccentGlyph: contrast(Color.accent, accentInk) >= contrast(Color.accent, fg) ? accentInk : fg

  // --- Geometry ------------------------------------------------------------
  readonly property int radius: Style.cornerRadius
  readonly property int innerRadius: Math.round(Style.cornerRadius / 2)
  readonly property int pad: Style.spacing.xxl

  visible: hasPlayer
  implicitHeight: hasPlayer ? content.implicitHeight + pad * 2 : 0
  Behavior on implicitHeight { enabled: root.animate; NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }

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

  // --- Background: the track artwork, scaled to fill and heavily blurred,
  // strongest at the top edge and fading down into full transparency.
  readonly property bool hasArt: backdrop.status === Image.Ready

  // Dominant artwork colours decide how the backdrop is toned (see ArtTint.js).
  ColorQuantizer {
    id: artColors
    source: root.artUrl
    depth: 3
    rescaleSize: 64
  }
  // Grey level (0..1) the artwork backdrop is toned to in light themes; dark
  // themes get no white wash.
  readonly property real artLightness: 0.74
  readonly property var artBackdrop: ArtTint.backdropFor(artColors.colors, root.background, root.fg, { target: root.artLightness })

  Item {
    id: artLayer
    anchors.fill: parent
    clip: true
    visible: false
    layer.enabled: true

    Image {
      id: backdrop
      anchors.fill: parent
      // Bleed past the edges so the blur does not darken the borders.
      anchors.margins: -Style.space(24)
      source: root.artUrl
      asynchronous: true
      cache: true
      fillMode: Image.PreserveAspectCrop
      sourceSize.width: 160
      sourceSize.height: 160
      visible: false
    }
    MultiEffect {
      anchors.fill: backdrop
      source: backdrop
      blurEnabled: true
      blur: 1.0
      blurMax: 64
      saturation: 0.15
    }
    // Tint toward the sidebar surface, then a white wash (light themes only),
    // sized per cover so the text stays readable.
    Rectangle {
      anchors.fill: parent
      color: Qt.rgba(root.background.r, root.background.g, root.background.b, root.artBackdrop.tint)
      Behavior on color { enabled: root.animate; ColorAnimation { duration: 250 } }
    }
    Rectangle {
      anchors.fill: parent
      color: Qt.rgba(1, 1, 1, root.artBackdrop.lift)
      Behavior on color { enabled: root.animate; ColorAnimation { duration: 250 } }
    }
  }
  Rectangle {
    id: artMask
    anchors.fill: parent
    visible: false
    layer.enabled: true
    gradient: Gradient {
      GradientStop { position: 0.0; color: Qt.rgba(0, 0, 0, 1.0) }
      GradientStop { position: 0.35; color: Qt.rgba(0, 0, 0, 0.7) }
      GradientStop { position: 1.0; color: Qt.rgba(0, 0, 0, 0.0) }
    }
  }
  MultiEffect {
    anchors.fill: parent
    source: artLayer
    visible: root.hasArt
    maskEnabled: true
    maskSource: artMask
    // Threshold 0.5 with spread 1.0 maps mask alpha 0..1 linearly to opacity.
    maskThresholdMin: 0.5
    maskSpreadAtMin: 1.0
    opacity: root.hasArt ? 1 : 0
    Behavior on opacity { enabled: root.animate; NumberAnimation { duration: 250 } }
  }

  // Double-click above the seek line (backdrop, cover, title) asks the host to
  // bring up the app that is playing. Sits behind the content, so the channel
  // rows keep their own click handling.
  signal openSource(var player)
  MouseArea {
    anchors { left: parent.left; right: parent.right; top: parent.top }
    height: content.y + coverRow.y + coverRow.height + content.spacing / 2
    enabled: root.hasPlayer
    onDoubleClicked: root.openSource(root.player)
  }

  // --- Content ---------------------------------------------------------------
  Column {
    id: content
    anchors { left: parent.left; right: parent.right; top: parent.top; margins: root.pad }
    spacing: Style.spacing.xl
    visible: root.hasPlayer

    // Channel list: every player that can play. Click selects it, double-click
    // or the row's play button starts it (pausing all others), the close icon hides it.
    Column {
      width: parent.width
      spacing: Style.spacing.xxs
      visible: root.channels.length > 1

      Text {
        text: "CHANNELS"
        color: Util.alpha(root.fg, 0.45)
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
        font.weight: Font.DemiBold
        font.letterSpacing: 1
        bottomPadding: Style.spacing.xxs
      }

      Repeater {
        model: root.channels
        delegate: Item {
          id: chip
          required property var modelData
          readonly property bool selected: modelData === root.player
          readonly property bool playing: modelData.isPlaying
          readonly property bool hovered: chipMouse.containsMouse || closeMouse.containsMouse || playMouse.containsMouse
          readonly property string iconSource: {
            var name = String(modelData.desktopEntry || "")
            if (!name) return ""
            var entry = DesktopEntries.byId(name)
            var icon = entry && entry.icon ? String(entry.icon) : name
            return Quickshell.iconPath(icon, true)
          }
          width: parent.width
          height: Style.space(26)

          Rectangle {
            anchors.fill: parent
            radius: root.innerRadius
            color: chip.selected
              ? Util.alpha(root.accent, Style.selectedFillAlpha)
              : (chip.hovered ? Style.hoverFill : Style.normalFill)
            Behavior on color { enabled: root.animate; ColorAnimation { duration: 140 } }
          }
          Rectangle {
            anchors { left: parent.left; top: parent.top; bottom: parent.bottom; topMargin: Style.spacing.sm; bottomMargin: Style.spacing.sm }
            width: Style.space(2)
            radius: width / 2
            color: root.accent
            opacity: chip.selected ? 1 : 0
            Behavior on opacity { enabled: root.animate; NumberAnimation { duration: 140 } }
          }
          MouseArea {
            id: chipMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: root.choose(chip.modelData)
            onDoubleClicked: root.playExclusive(chip.modelData)
          }

          Item {
            id: chipIcon
            anchors { left: parent.left; leftMargin: Style.spacing.md + Style.space(2); verticalCenter: parent.verticalCenter }
            width: Style.space(14)
            height: width
            IconImage {
              anchors.fill: parent
              visible: chip.iconSource !== ""
              implicitSize: parent.width
              source: chip.iconSource
              asynchronous: true
            }
            Text {
              anchors.centerIn: parent
              visible: chip.iconSource === ""
              text: "󰎆"
              color: chip.selected ? root.accent : Util.alpha(root.fg, 0.65)
              font.family: Style.font.family
              font.pixelSize: Style.font.bodySmall
            }
          }
          Text {
            anchors {
              left: chipIcon.right; leftMargin: Style.spacing.md
              right: closeGlyph.visible ? closeGlyph.left : playGlyph.left; rightMargin: Style.spacing.sm
              verticalCenter: parent.verticalCenter
            }
            readonly property string name: String(chip.modelData.identity || chip.modelData.desktopEntry || "Player")
            readonly property string track: String(chip.modelData.trackTitle || "")
            text: track ? name + " - " + track : name
            textFormat: Text.PlainText
            elide: Text.ElideRight
            color: chip.selected ? root.fg : Util.alpha(root.fg, 0.7)
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
            font.weight: chip.selected ? Font.DemiBold : Font.Normal
          }
          Text {
            id: closeGlyph
            anchors { right: playGlyph.left; rightMargin: Style.spacing.sm; verticalCenter: parent.verticalCenter }
            visible: chip.hovered
            text: "󰅖"
            color: closeMouse.containsMouse ? root.fg : Util.alpha(root.fg, 0.5)
            font.family: Style.font.family
            font.pixelSize: Style.font.bodySmall
            MouseArea {
              id: closeMouse
              anchors.fill: parent
              anchors.margins: -Style.spacing.xs
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: root.dismiss(chip.modelData)
            }
          }
          Rectangle {
            id: playGlyph
            anchors { right: parent.right; rightMargin: Style.spacing.sm; verticalCenter: parent.verticalCenter }
            width: Style.space(18)
            height: width
            radius: Math.min(width / 2, root.innerRadius)
            color: Color.accent
            opacity: chip.playing || playMouse.containsMouse ? 1 : 0.85
            Behavior on opacity { enabled: root.animate; NumberAnimation { duration: 140 } }
            Text {
              anchors.centerIn: parent
              anchors.horizontalCenterOffset: chip.playing ? 0 : 1
              text: chip.playing ? "󰏤" : "󰐊"
              color: root.themeAccentGlyph
              font.family: Style.font.family
              font.pixelSize: Style.font.bodySmall
            }
            MouseArea {
              id: playMouse
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: root.toggle(chip.modelData)
            }
          }
        }
      }
    }

    // Cover + text
    Item {
      id: coverRow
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
          Behavior on opacity { enabled: root.animate; NumberAnimation { duration: 250 } }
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
            width: root.animate ? implicitWidth : titleClip.width
            elide: root.animate ? Text.ElideNone : Text.ElideRight
            color: root.fg
            font.family: Style.font.family
            font.pixelSize: Style.font.subtitle
            font.weight: Font.DemiBold
            // Long titles drift slowly back and forth instead of eliding.
            SequentialAnimation on x {
              running: root.animate && titleClip.overflow && root.visible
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
          Behavior on height { enabled: root.animate; NumberAnimation { duration: 140 } }

          Rectangle {
            width: parent.width * root.progress
            height: parent.height
            radius: parent.radius
            color: root.accent
            Behavior on width { enabled: root.animate && !seekArea.pressed; NumberAnimation { duration: 480 } }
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
          Behavior on scale { enabled: root.animate; NumberAnimation { duration: 140; easing.type: Easing.OutBack } }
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
          Behavior on color { enabled: root.animate; ColorAnimation { duration: 140 } }
        }
        Text {
          anchors.centerIn: parent
          anchors.horizontalCenterOffset: control.icon === "󰐊" ? 1 : 0
          text: control.icon
          color: control.primary ? root.accentGlyph : root.fg
          font.family: Style.font.family
          font.pixelSize: control.primary ? Style.font.heading : Style.font.title
        }
        scale: mouse.pressed ? 0.88 : 1
        Behavior on scale { enabled: root.animate; NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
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
        onClicked: root.toggle(root.player)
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
