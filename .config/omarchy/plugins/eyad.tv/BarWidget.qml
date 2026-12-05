import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// Bar icon + popup for the tv app, shown only while it runs. The popup shows
// what's on (from the playlist's programme guide, when it has one), searches
// every channel and programme, and lists favorites and recent channels; picking
// one switches TV to it, and each row can open it in the corner TV (tv --pip)
// instead. Up/Down choose a row, Enter watches it, Shift+Enter opens it in the
// corner. While a corner TV is open the bar shows both numbers, and the popup
// can hand it the sound, swap the two, or close it. Scroll changes channel,
// middle-click goes back to the last one, right-click opens TV's own channel menu.
//
// The tv mpv script writes what this shows ($XDG_RUNTIME_DIR/tv/now.json, pip.json,
// channels.json); commands go back through `tv --ctl`. Channel and programme names
// come from the user's playlist and guide, so every Text here is PlainText.
Panel {
  id: root
  moduleName: "eyad.tv"
  ipcTarget: "eyad.tv"
  manageIpc: false

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  readonly property color foreground: bar ? bar.foreground : Commons.Color.foreground
  readonly property color dim: Qt.darker(foreground, 1.55)
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family
  readonly property string tvGlyph: "\u{f07f4}"   // television-classic; the living room's is the flat TV
  readonly property string pipGlyph: "\u{eb7f}"
  readonly property string runDir: {
    var xdg = Quickshell.env("XDG_RUNTIME_DIR")
    return xdg ? xdg + "/tv" : "/tmp/tv-" + (Quickshell.env("USER") || "user")
  }

  property var now: null          // the playing channel; null: TV isn't running
  property var pip: null          // the corner TV's
  property var _nowFileData: null
  property var _pipFileData: null
  property int _deadNowPid: -1
  property int _deadPipPid: -1
  property var lists: ({ channels: [], favorites: [], recent: [] })
  readonly property bool running: now !== null || pip !== null
  readonly property int resultLimit: 12
  property real clock: Date.now() / 1000   // seconds; ticks while the guide is on screen
  property int selected: 0                 // keyboard choice in navList

  function parseRole(text) {
    try {
      var data = JSON.parse(String(text || ""))
      return data && typeof data === "object" && data.pid ? data : null
    } catch (e) {
      return null
    }
  }

  function ctl(args) { Quickshell.execDetached(["tv", "--ctl"].concat(args)) }
  function play(n) { ctl(["play", String(n)]); root.close() }
  function pipCtl(args) { Quickshell.execDetached(["tv", "--pip-ctl"].concat(args)) }
  function playInCorner(n) { Quickshell.execDetached(["tv", "--pip", String(n)]); root.close() }
  function soundToCorner() { pipCtl(["unmute"]); ctl(["mute"]) }
  function soundToMain() { ctl(["unmute"]); pipCtl(["mute"]) }
  // The two TVs trade windows and roles: no stream reopens, so it's instant.
  function swap() { if (now && pip) Quickshell.execDetached(["tv", "--swap"]) }

  // The mpv script names categories in English; the catalogs translate them.
  function category(name) { return name ? strings.t("category." + name, name) : "" }
  function where(c) {
    return [category(c.category), c.language].filter(function(b) { return b }).join(" · ")
  }
  function time(seconds) {
    return new Date(seconds * 1000).toLocaleTimeString(Qt.locale(Commons.I18n.formatLocale), Locale.ShortFormat)
  }

  function channel(n) { return lists.channels[n - 1] || null }
  function numbers(ns) {
    var out = []
    for (var i = 0; i < ns.length; i++) {
      var c = channel(ns[i])
      if (c && (!now || c.n !== now.number)) out.push(c)
    }
    return out
  }
  readonly property bool searching: search.text.trim() !== ""
  readonly property var favoriteChannels: numbers(lists.favorites || [])
  readonly property var recentChannels: numbers(lists.recent || []).slice(0, 8)
  // Every word must appear in the name, category, language or what's on; a number
  // matches the channel number.
  readonly property var results: {
    var q = search.text.toLowerCase().trim()
    if (q === "") return []
    var words = q.split(/\s+/)
    var out = []
    var all = lists.channels || []
    for (var i = 0; i < all.length && out.length < resultLimit; i++) {
      var c = all[i]
      var hay = (c.name + " " + c.category + " " + category(c.category) + " " + c.language + " "
                 + (c.programme || "")).toLowerCase()
      if (String(c.n) === q || words.every(function(w) { return hay.indexOf(w) >= 0 })) out.push(c)
    }
    return out
  }
  // The rows Up/Down move through: the results, or favorites then recent.
  readonly property var navList: searching ? results : favoriteChannels.concat(recentChannels)
  onNavListChanged: if (selected >= navList.length) selected = Math.max(0, navList.length - 1)

  function move(step) {
    if (navList.length === 0) return
    selected = (selected + step + navList.length) % navList.length
  }
  function choose(corner) {
    var c = navList[selected]
    if (!c) return
    if (corner) playInCorner(c.n)
    else play(c.n)
  }

  readonly property var programme: now && now.programme ? now.programme : null
  readonly property var upNext: now && now.next ? now.next : null

  visible: running
  implicitWidth: running ? button.implicitWidth : 0
  implicitHeight: button.implicitHeight

  onOpenedChanged: if (opened) {
    search.text = ""
    selected = 0
    clock = Date.now() / 1000
    nowFile.reload()
    pipFile.reload()
    channelsFile.reload()
    Qt.callLater(function() { search.forceActiveFocus() })
  }

  // Watch now.json / pip.json in-process instead of spawning a shell every 3s
  // while TV is closed. `tv --bar` only runs while a role file exists, to drop
  // stale files left behind by a crashed mpv.
  FileView {
    id: nowFile
    path: root.runDir + "/now.json"
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: {
      var d = root.parseRole(text())
      root._nowFileData = d
      if (d && d.pid !== root._deadNowPid) root.now = d
      else if (!d) { root._deadNowPid = -1; root.now = null }
    }
    onLoadFailed: { root._nowFileData = null; root._deadNowPid = -1; root.now = null }
  }
  FileView {
    id: pipFile
    path: root.runDir + "/pip.json"
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: {
      var d = root.parseRole(text())
      root._pipFileData = d
      if (d && d.pid !== root._deadPipPid) root.pip = d
      else if (!d) { root._deadPipPid = -1; root.pip = null }
    }
    onLoadFailed: { root._deadPipPid = -1; root._pipFileData = null; root.pip = null }
  }
  Process {
    id: aliveCheck
    command: ["sh", "-c", "tv --bar; echo; tv --bar --pip"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var lines = text.split("\n")
        var main = lines[0].trim(), corner = lines.slice(1).join("").trim()
        if (main === "") {
          if (root._nowFileData && root._nowFileData.pid) root._deadNowPid = root._nowFileData.pid
          root.now = null
        } else {
          root._deadNowPid = -1
          try { root.now = JSON.parse(main) } catch (e) { root.now = null }
        }
        if (corner === "") {
          if (root._pipFileData && root._pipFileData.pid) root._deadPipPid = root._pipFileData.pid
          root.pip = null
        } else {
          root._deadPipPid = -1
          try { root.pip = JSON.parse(corner) } catch (e) { root.pip = null }
        }
      }
    }
  }
  // The mpv script replaces role files atomically, which inotify on the file path can
  // miss; in-process reloads cost no subprocesses when TV isn't running.
  Timer {
    interval: root.opened ? 1000 : 3000
    repeat: true
    running: true
    triggeredOnStart: true
    onTriggered: {
      nowFile.reload()
      pipFile.reload()
      if ((root.now !== null || root.pip !== null) && !aliveCheck.running)
        aliveCheck.running = true
    }
  }
  // The programme's progress, only while the popup shows it.
  Timer {
    interval: 15000
    repeat: true
    running: root.opened && root.programme !== null
    onTriggered: root.clock = Date.now() / 1000
  }

  FileView {
    id: channelsFile
    path: root.runDir + "/channels.json"
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: {
      try { root.lists = JSON.parse(text()) } catch (e) {}
    }
  }

  IpcHandler {
    target: root.ipcTarget
    // Only while TV runs: there's nothing to show (or anchor to) otherwise.
    function open(): void { if (root.running) root.open() }
    function close(): void { root.close() }
    function toggle(): void { if (root.running || root.opened) root.toggle() }
  }

  // Wide enough for the icon and its channel number, with a small gap to the
  // neighbours, so a three-digit number never runs into them.
  TextMetrics {
    id: numberMetrics
    font.family: root.fontFamily
    font.pixelSize: Style.bar.iconFont
    text: button.labelText
  }

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    fixedWidth: root.bar && root.bar.vertical ? -1
      : Style.bar.iconSlot + (button.labelText !== "" ? Math.ceil(numberMetrics.advanceWidth) + Style.space(4) : 0)
    text: root.tvGlyph
    labelText: (root.now ? String(root.now.number) : "") + (root.pip ? "·" + root.pip.number : "")
    active: root.opened
    tooltipText: root.opened || !root.now ? ""
      : [root.now.name + (root.now.favorite ? " ★" : ""),
         root.where(root.now),
         root.programme ? root.time(root.programme.start) + "–" + root.time(root.programme.stop) + "  " + root.programme.title : "",
         root.pip ? strings.t("corner.label").arg(root.pip.number).arg(root.pip.name) : "",
         strings.t("tooltip.hint")].filter(function(l) { return l }).join("\n")
    onPressed: function(b) {
      if (b === Qt.MiddleButton) root.ctl(["last"])
      else if (b === Qt.RightButton) root.ctl(["menu"])
      else root.toggle()
    }
    onWheelMoved: function(delta) { root.ctl([delta > 0 ? "prev" : "next"]) }
  }

  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: search
    contentWidth: panel.fittedContentWidth(Style.space(380))
    contentHeight: panel.fittedContentHeight(column.implicitHeight, Style.space(620))

    PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      blocked: search.activeFocus
      onCloseRequested: root.close()
      onTextKey: function(t) {
        if (t === "/") search.forceActiveFocus()
        else if (t === "s") root.ctl(["star"])
      }

      Flickable {
        id: flick
        anchors.fill: parent
        contentWidth: width
        contentHeight: column.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        interactive: contentHeight > height
        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

        Column {
          id: column
          width: flick.width
          spacing: Style.space(10)

          PanelHero {
            id: hero
            width: parent.width
            title: root.now ? root.now.number + "  " + root.now.name : strings.t("title")
            meta: root.now ? root.where(root.now) : ""
            foreground: root.foreground
            fontFamily: root.fontFamily
            iconComponent: Component {
              Text {
                textFormat: Text.PlainText
                text: root.tvGlyph
                color: root.foreground
                font.family: root.fontFamily
                font.pixelSize: Style.font.display
              }
            }
            trailingControl: Component {
              Row {
                spacing: Style.space(2)
                // The corner TV's row has its own sound control.
                PanelActionButton {
                  visible: root.now !== null && root.pip === null
                  iconText: root.now && root.now.muted ? "󰖁" : "󰕾"
                  tooltipText: root.now && root.now.muted ? strings.t("sound.unmute") : strings.t("sound.mute")
                  foreground: hero.foreground
                  fontFamily: hero.fontFamily
                  onClicked: root.ctl([root.now && root.now.muted ? "unmute" : "mute"])
                }
                PanelActionButton {
                  iconText: root.now && root.now.favorite ? "★" : "☆"
                  tooltipText: root.now && root.now.favorite ? strings.t("star.remove") : strings.t("star.add")
                  foreground: hero.foreground
                  fontFamily: hero.fontFamily
                  onClicked: root.ctl(["star"])
                }
              }
            }
          }

          // ---- what's on, from the programme guide ----
          Column {
            visible: root.programme !== null || root.upNext !== null
            width: parent.width
            spacing: Style.space(4)

            RowLayout {
              visible: root.programme !== null
              width: parent.width
              spacing: Style.space(8)
              PlainText {
                Layout.fillWidth: true
                elide: Text.ElideRight
                text: root.programme ? root.programme.title : ""
                font.pixelSize: Style.font.body
                font.bold: true
              }
              PlainText {
                text: root.programme
                  ? strings.tn("programme.left", minutesLeft).arg(Commons.I18n.formatNumber(minutesLeft)) : ""
                readonly property int minutesLeft: root.programme ? Math.max(1, Math.ceil((root.programme.stop - root.clock) / 60)) : 0
                color: root.dim
                font.pixelSize: Style.font.caption
              }
            }
            // How far through it is.
            Rectangle {
              visible: root.programme !== null
              width: parent.width
              height: Style.space(3)
              radius: height / 2
              color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.15)
              Rectangle {
                readonly property real done: root.programme && root.programme.stop > root.programme.start
                  ? Math.max(0, Math.min(1, (root.clock - root.programme.start) / (root.programme.stop - root.programme.start))) : 0
                width: parent.width * done
                height: parent.height
                radius: parent.radius
                color: Commons.Color.accent
                anchors.left: parent.left
              }
            }
            // Its times, and what's next.
            RowLayout {
              width: parent.width
              spacing: Style.space(12)
              PlainText {
                visible: root.programme !== null
                text: root.programme ? root.time(root.programme.start) + "–" + root.time(root.programme.stop) : ""
                color: root.dim
                font.pixelSize: Style.font.caption
              }
              PlainText {
                Layout.fillWidth: true
                elide: Text.ElideRight
                horizontalAlignment: root.programme ? Text.AlignRight : Text.AlignLeft
                visible: root.upNext !== null
                text: root.upNext ? strings.t("programme.next").arg(root.time(root.upNext.start)).arg(root.upNext.title) : ""
                color: root.dim
                font.pixelSize: Style.font.caption
              }
            }
          }

          // ---- the corner TV ----
          RowLayout {
            visible: root.pip !== null
            width: parent.width
            spacing: Style.space(8)
            PlainText {
              text: root.pipGlyph
              font.pixelSize: Style.font.icon
              Layout.alignment: Qt.AlignVCenter
            }
            PlainText {
              Layout.fillWidth: true
              elide: Text.ElideRight
              text: root.pip ? strings.t("corner.label").arg(root.pip.number).arg(root.pip.name)
                + (root.pip.programme ? " · " + root.pip.programme.title : "") : ""
              font.pixelSize: Style.font.bodySmall
              Layout.alignment: Qt.AlignVCenter
            }
            // Where the sound is; a click moves it to the other TV.
            PanelActionButton {
              readonly property bool cornerHasSound: root.pip !== null && root.pip.muted === false
              iconText: cornerHasSound ? "󰕾" : "󰖁"
              tooltipText: cornerHasSound ? strings.t("corner.soundThere") : strings.t("corner.soundHere")
              foreground: root.foreground
              fontFamily: root.fontFamily
              onClicked: cornerHasSound ? root.soundToMain() : root.soundToCorner()
            }
            PanelActionButton {
              visible: root.now !== null
              iconText: "󰓡"
              tooltipText: strings.t("corner.swap")
              foreground: root.foreground
              fontFamily: root.fontFamily
              onClicked: root.swap()
            }
            PanelActionButton {
              iconText: "󰅖"
              tooltipText: strings.t("corner.close")
              foreground: root.foreground
              fontFamily: root.fontFamily
              onClicked: { root.pipCtl(["quit"]); root.soundToMain() }
            }
          }

          TextField {
            id: search
            width: parent.width
            foreground: root.foreground
            font.family: root.fontFamily
            placeholderText: strings.tn("search.placeholder", count).arg(Commons.I18n.formatNumber(count))
            readonly property int count: (root.lists.channels || []).length
            onTextChanged: root.selected = 0
            Keys.onPressed: function(event) {
              if (event.key === Qt.Key_Escape) {
                if (text !== "") text = ""
                else root.close()
                event.accepted = true
              } else if (event.key === Qt.Key_Down || event.key === Qt.Key_Tab) {
                root.move(1)
                event.accepted = true
              } else if (event.key === Qt.Key_Up || event.key === Qt.Key_Backtab) {
                root.move(-1)
                event.accepted = true
              } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                root.choose(event.modifiers & Qt.ShiftModifier)
                event.accepted = true
              }
            }
          }

          // ---- search results ----
          Column {
            visible: root.searching
            width: parent.width
            spacing: Style.space(2)
            Repeater {
              model: root.searching ? root.results : []
              ChannelRow {
                required property var modelData
                required property int index
                width: parent.width
                channel: modelData
                current: root.selected === index
              }
            }
            PlainText {
              visible: root.results.length === 0
              width: parent.width
              text: strings.t("search.none")
              color: root.dim
              font.pixelSize: Style.font.bodySmall
            }
          }

          // ---- favorites and recent, while not searching ----
          PanelSectionHeader {
            visible: !root.searching && root.favoriteChannels.length > 0
            text: strings.t("section.favorites")
            foreground: root.foreground
            fontFamily: root.fontFamily
          }
          Column {
            visible: !root.searching
            width: parent.width
            spacing: Style.space(2)
            Repeater {
              model: root.favoriteChannels
              ChannelRow {
                required property var modelData
                required property int index
                width: parent.width
                channel: modelData
                current: !root.searching && root.selected === index
              }
            }
          }
          PanelSectionHeader {
            visible: !root.searching && root.recentChannels.length > 0
            text: strings.t("section.recent")
            foreground: root.foreground
            fontFamily: root.fontFamily
          }
          Column {
            visible: !root.searching
            width: parent.width
            spacing: Style.space(2)
            Repeater {
              model: root.recentChannels
              ChannelRow {
                required property var modelData
                required property int index
                width: parent.width
                channel: modelData
                current: !root.searching && root.selected === root.favoriteChannels.length + index
              }
            }
          }
          PlainText {
            visible: !root.searching && (root.lists.favorites || []).length === 0
            width: parent.width
            wrapMode: Text.Wrap
            text: strings.t("hint.star")
            color: root.dim
            font.pixelSize: Style.font.caption
          }
          PlainText {
            visible: root.navList.length > 0
            width: parent.width
            wrapMode: Text.Wrap
            text: strings.t("hint.keys")
            color: root.dim
            font.pixelSize: Style.font.caption
          }
        }
      }
    }
  }

  component PlainText: Text {
    textFormat: Text.PlainText
    color: root.foreground
    font.family: root.fontFamily
  }

  component ChannelRow: CursorSurface {
    id: row
    property var channel: ({})

    hasCursor: rowMouse.containsMouse
    foreground: root.foreground
    implicitHeight: rowLayout.implicitHeight + Style.spacing.rowPaddingX

    MouseArea {
      id: rowMouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      acceptedButtons: Qt.LeftButton | Qt.MiddleButton
      // Shift+click or middle-click: in the corner TV.
      onClicked: function(mouse) {
        if (mouse.button === Qt.MiddleButton || (mouse.modifiers & Qt.ShiftModifier)) root.playInCorner(row.channel.n)
        else root.play(row.channel.n)
      }
    }

    RowLayout {
      id: rowLayout
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      anchors.leftMargin: Style.space(10)
      anchors.rightMargin: Style.space(10)
      spacing: Style.space(10)

      PlainText {
        text: Commons.I18n.formatNumber(row.channel.n)
        color: root.dim
        font.pixelSize: Style.font.bodySmall
        horizontalAlignment: Text.AlignRight
        Layout.preferredWidth: Style.space(30)
        Layout.alignment: Qt.AlignVCenter
      }
      ColumnLayout {
        Layout.fillWidth: true
        spacing: Style.space(1)
        PlainText {
          Layout.fillWidth: true
          text: (row.channel.favorite ? "★ " : "") + row.channel.name
          font.pixelSize: Style.font.body
          elide: Text.ElideRight
        }
        // What's on when the guide knows, else where the channel is filed.
        PlainText {
          Layout.fillWidth: true
          text: row.channel.programme
            ? "▶ " + row.channel.programme
            : [root.category(row.channel.category), row.channel.language, row.channel.tags].filter(function(b) { return b }).join(" · ")
          color: root.dim
          font.pixelSize: Style.font.caption
          elide: Text.ElideRight
        }
      }
      PanelActionButton {
        id: cornerButton
        opacity: rowMouse.containsMouse || row.current || cornerButton._hot ? 1 : 0.35
        iconText: root.pipGlyph
        tooltipText: strings.t("row.corner")
        foreground: root.foreground
        fontFamily: root.fontFamily
        Layout.alignment: Qt.AlignVCenter
        onClicked: root.playInCorner(row.channel.n)
      }
    }
  }
}
