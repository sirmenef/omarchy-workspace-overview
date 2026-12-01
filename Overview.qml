import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import QtQuick
import qs.Commons

Item {
  id: root

  // Injected by omarchy-shell when the plugin loads.
  property var shell: null
  property var manifest: null

  property bool opened: false

  // [{ mon: HyprlandMonitor, entries: [{ id, ws }] }] - workspaces grouped by
  // the monitor they live on, which is how the design lays them out.
  property var monitorGroups: []

  // Drag-to-monitor state. dragWsId is the workspace being dragged; the
  // DropArea on each monitor section reads it on drop.
  property bool dragging: false
  property int dragWsId: -1
  property string dragFromMonitor: ""
  property int totalWindows: 0
  property int totalWorkspaces: 0

  // Hyprland fires valuesChanged constantly. Replacing monitorGroups tears
  // down and rebuilds every delegate, which is what made the grid flash
  // mid-drag, so skip the rebuild when nothing actually changed.
  property string lastSignature: ""

  // ---- design tokens (from the Modernist mockup) -------------------------
  readonly property color cInk:        "#131211"
  readonly property color cCardFocus:  "#1b1a19"
  readonly property color cCard:       "#171615"
  readonly property color cTile:       "#201e1d"
  readonly property color cTileActive: "#242221"
  readonly property color cLine:       "#302d2c"
  readonly property color cRule:       "#3a3736"
  readonly property color cTextHi:     "#f8f4f4"
  readonly property color cText:       "#d7d3d3"
  readonly property color cTextMid:    "#9b9797"
  readonly property color cTextLow:    "#7d7979"
  readonly property color cTextFaint:  "#605d5d"

  // Accent follows the Omarchy theme so the overlay restyles with everything
  // else. For the mockup's fixed orange-red, set these to "#ec3013"/"#ff563c".
  readonly property color cAccent: Color.accent
  readonly property color cAccentText: Color.accent

  // The mockup is drawn on a 1920-wide canvas; scale every dimension from it
  // so the proportions survive on any resolution.
  readonly property real u: panel.width > 0 ? panel.width / 1920 : 1
  function du(px) {
    return Math.round(px * root.u)
  }

  // The mockup is set in Archivo. If it isn't installed fontconfig substitutes
  // a sans, which still reads closer to the design than the mono bar font.
  // Install it with: omarchy pkg aur add ttf-archivo-variable
  readonly property string headingFamily: "Archivo"
  readonly property string bodyFamily: "Archivo"

  // ------------------------------------------------------------------------

  function rebuild() {
    var ids = [1, 2, 3, 4, 5]
    var values = Hyprland.workspaces.values

    for (var i = 0; i < values.length; i++) {
      var wid = values[i].id
      if (wid > 0 && wid <= 10 && ids.indexOf(wid) === -1)
        ids.push(wid)
    }
    ids.sort(function (a, b) {
      return a - b
    })

    var groups = []
    var byName = ({})
    var windows = 0

    for (var j = 0; j < ids.length; j++) {
      var found = null
      for (var k = 0; k < values.length; k++)
        if (values[k].id === ids[j]) {
          found = values[k]
          break
        }

      if (found && found.toplevels)
        windows += found.toplevels.values.length

      var mon = found && found.monitor ? found.monitor : Hyprland.focusedMonitor
      var key = mon ? mon.name : "?"

      if (byName[key] === undefined) {
        byName[key] = groups.length
        groups.push({ mon: mon, entries: [] })
      }
      groups[byName[key]].entries.push({ id: ids[j], ws: found })
    }

    var sig = ""
    for (var g = 0; g < groups.length; g++) {
      sig += (groups[g].mon ? groups[g].mon.name : "?") + "{"
      for (var e = 0; e < groups[g].entries.length; e++) {
        var en = groups[g].entries[e]
        sig += en.id + ":"
          + (en.ws && en.ws.toplevels ? en.ws.toplevels.values.length : -1) + ","
      }
      sig += "}"
    }
    sig += "|focus=" + (Hyprland.focusedWorkspace ? Hyprland.focusedWorkspace.id : 0)

    if (sig === root.lastSignature)
      return
    root.lastSignature = sig

    root.monitorGroups = groups
    root.totalWindows = windows
    root.totalWorkspaces = ids.length
  }

  function tileColumns(n) {
    return n <= 1 ? 1 : (n <= 4 ? 2 : 3)
  }

  function open(payloadJson) {
    root.opened = true
  }

  function close() {
    root.opened = false
  }

  function dismiss() {
    root.opened = false
    if (root.shell && typeof root.shell.hide === "function")
      root.shell.hide((root.manifest && root.manifest.id) || "io.github.sirmenef.workspace-overview")
  }

  // Dismiss before dispatching: the overlay holds exclusive keyboard focus,
  // and Hyprland restores focus to the previous window as the layer surface
  // goes away, which can undo a jump made while it was still up.
  function jumpTo(id) {
    dismiss()
    Hyprland.dispatch("hl.dsp.focus({ workspace = " + id + " })")
  }

  // Reparent a workspace onto another monitor. Deliberately does NOT dismiss:
  // rearranging usually means moving several in a row.
  function moveWorkspaceToMonitor(wsId, monitorName) {
    if (wsId < 0 || !monitorName)
      return
    Hyprland.dispatch("hl.dsp.workspace.move({ workspace = " + wsId
      + ", monitor = \"" + monitorName + "\" })")
    Qt.callLater(function () {
      Hyprland.refreshWorkspaces()
      Hyprland.refreshToplevels()
      root.rebuild()
    })
  }

  function focusWindow(toplevel) {
    dismiss()
    // Quickshell reports the address without the 0x prefix that Hyprland's
    // address: selector requires; without it the dispatch is a silent no-op.
    var addr = String(toplevel.address)
    if (addr.indexOf("0x") !== 0)
      addr = "0x" + addr
    Hyprland.dispatch("hl.dsp.focus({ window = \"address:" + addr + "\" })")
  }

  onOpenedChanged: {
    if (!opened)
      return
    Hyprland.refreshWorkspaces()
    Hyprland.refreshToplevels()
    root.lastSignature = ""
    rebuild()
    Qt.callLater(function () {
      keys.forceActiveFocus()
    })
  }

  Connections {
    target: Hyprland.workspaces
    function onValuesChanged() {
      root.rebuild()
    }
  }

  PanelWindow {
    id: panel

    visible: root.opened
    anchors {
      top: true
      bottom: true
      left: true
      right: true
    }
    color: "transparent"
    WlrLayershell.namespace: "omarchy-workspace-overview"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: root.opened ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    exclusionMode: ExclusionMode.Ignore

    // Full-bleed ink ground, not a floating card - the mockup covers the screen.
    Rectangle {
      anchors.fill: parent
      color: root.cInk
    }

    // Accent bloom from the top edge.
    Rectangle {
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.top: parent.top
      height: parent.height * 0.55
      gradient: Gradient {
        GradientStop { position: 0.0; color: Qt.rgba(root.cAccent.r, root.cAccent.g, root.cAccent.b, 0.07) }
        GradientStop { position: 1.0; color: "transparent" }
      }
    }

    MouseArea {
      anchors.fill: parent
      onClicked: root.dismiss()
    }

    FocusScope {
      id: keys

      anchors.fill: parent
      focus: root.opened

      Keys.onEscapePressed: root.dismiss()
      Keys.onPressed: function (event) {
        // Number keys jump straight to a workspace, as the legend promises.
        if (event.key >= Qt.Key_1 && event.key <= Qt.Key_9) {
          root.jumpTo(event.key - Qt.Key_0)
          event.accepted = true
        } else if (event.key === Qt.Key_0) {
          root.jumpTo(10)
          event.accepted = true
        }
      }

      // Follows the cursor while dragging a workspace card. z keeps it above
      // the scroller regardless of declaration order.
      Item {
        id: dragProxy

        visible: root.dragging
        width: root.du(326)
        height: root.du(190)
        z: 100
        scale: root.dragging ? 1.0 : 0.92

        Behavior on scale {
          NumberAnimation { duration: 140; easing.type: Easing.OutBack }
        }
        Drag.active: root.dragging
        Drag.keys: ["omarchy-workspace"]
        Drag.hotSpot.x: width / 2
        Drag.hotSpot.y: height / 2

        Rectangle {
          anchors.fill: parent
          color: root.cCardFocus
          opacity: 0.92
          border.width: 2
          border.color: root.cAccent

          Text {
            anchors.centerIn: parent
            text: root.dragWsId > 0 ? String(root.dragWsId) : ""
            color: root.cAccentText
            font.family: root.headingFamily
            font.weight: Font.ExtraBold
            font.pixelSize: root.du(42)
          }
        }
      }

      Item {
        id: page

        // Reveal, matching the mockup's "slide up + fade" at 0.42s.
        opacity: 0
        transform: Translate { id: pageShift; y: root.du(26) }

        ParallelAnimation {
          running: root.opened

          NumberAnimation {
            target: page; property: "opacity"
            from: 0; to: 1; duration: 260; easing.type: Easing.OutCubic
          }
          NumberAnimation {
            target: pageShift; property: "y"
            from: root.du(26); to: 0; duration: 420; easing.type: Easing.OutCubic
          }
        }

        anchors.fill: parent
        anchors.leftMargin: root.du(88)
        anchors.rightMargin: root.du(88)
        anchors.topMargin: root.du(56)
        anchors.bottomMargin: root.du(44)

        // ---- masthead ------------------------------------------------------
        Item {
          id: masthead

          anchors.left: parent.left
          anchors.right: parent.right
          anchors.top: parent.top
          height: root.du(74)

          Column {
            anchors.left: parent.left
            anchors.bottom: parent.bottom
            anchors.bottomMargin: root.du(16)
            spacing: root.du(4)

            Text {
              text: "OVERVIEW"
              color: root.cAccentText
              font.family: root.bodyFamily
              font.pixelSize: root.du(12)
              font.letterSpacing: root.du(12) * 0.22
            }

            Text {
              text: "Workspaces"
              color: root.cTextHi
              font.family: root.headingFamily
              font.weight: Font.ExtraBold
              font.pixelSize: root.du(34)
              font.letterSpacing: -root.du(34) * 0.015
            }
          }

          Row {
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.bottomMargin: root.du(20)
            spacing: root.du(14)

            Text {
              text: root.totalWorkspaces + " workspaces"
              color: root.cTextLow
              font.family: root.bodyFamily
              font.pixelSize: root.du(13)
              font.letterSpacing: root.du(13) * 0.06
              anchors.verticalCenter: parent.verticalCenter
            }

            Rectangle {
              width: 1
              height: root.du(14)
              color: root.cRule
              anchors.verticalCenter: parent.verticalCenter
            }

            Text {
              text: root.totalWindows + " windows"
              color: root.cTextLow
              font.family: root.bodyFamily
              font.pixelSize: root.du(13)
              font.letterSpacing: root.du(13) * 0.06
              anchors.verticalCenter: parent.verticalCenter
            }

            Rectangle {
              width: 1
              height: root.du(14)
              color: root.cRule
              anchors.verticalCenter: parent.verticalCenter
            }

            Text {
              text: root.monitorGroups.length
                + (root.monitorGroups.length === 1 ? " monitor" : " monitors")
              color: root.cTextLow
              font.family: root.bodyFamily
              font.pixelSize: root.du(13)
              font.letterSpacing: root.du(13) * 0.06
              anchors.verticalCenter: parent.verticalCenter
            }
          }

          Rectangle {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: 2
            color: root.cRule
          }
        }

        // ---- monitor sections (scrollable) ---------------------------------
        Flickable {
          id: scroller

          // The clip region is widened past the content margins by `bleed`, and
          // the sections are inset by the same amount. Cards keep their exact
          // position, but a hovered card - which scales slightly past its layout
          // box - has room before the clip edge. Without this the first card in
          // each row had its highlight sliced off at the left.
          readonly property int bleed: root.du(14)

          anchors.left: parent.left
          anchors.right: parent.right
          anchors.leftMargin: -bleed
          anchors.rightMargin: -bleed
          anchors.top: masthead.bottom
          anchors.topMargin: root.du(40)
          anchors.bottom: footer.top
          anchors.bottomMargin: root.du(24)
          clip: true
          contentWidth: width
          contentHeight: sections.height
          boundsBehavior: Flickable.StopAtBounds
          interactive: contentHeight > height

          // Thin indicator, only while there is somewhere to scroll.
          Rectangle {
            anchors.right: parent.right
            anchors.rightMargin: scroller.bleed
            width: 2
            radius: 1
            color: root.cRule
            visible: scroller.interactive
            // The mockup has no scrollbar, so only surface it while moving.
            opacity: scroller.moving ? 1 : 0

            Behavior on opacity {
              NumberAnimation { duration: 220 }
            }
            height: scroller.height * (scroller.height / Math.max(1, scroller.contentHeight))
            y: scroller.contentHeight > scroller.height
              ? scroller.contentY * (scroller.height - height)
                / (scroller.contentHeight - scroller.height)
              : 0
          }

        Column {
          id: sections

          x: scroller.bleed
          width: scroller.width - scroller.bleed * 2
          spacing: root.du(44)

          Repeater {
            model: root.monitorGroups

            Column {
              id: section

              required property var modelData

              readonly property var mon: modelData.mon
              readonly property var entries: modelData.entries
              readonly property bool isFocusedMonitor: mon && Hyprland.focusedMonitor
                && mon.name === Hyprland.focusedMonitor.name
              property bool dropHover: false

              width: parent.width
              spacing: root.du(18)

              // section header
              Item {
                width: parent.width
                height: root.du(34)

                Row {
                  anchors.left: parent.left
                  anchors.bottom: parent.bottom
                  anchors.bottomMargin: root.du(10)
                  spacing: root.du(16)

                  Text {
                    text: section.mon ? section.mon.name : "?"
                    color: root.cTextHi
                    font.family: root.headingFamily
                    font.weight: Font.ExtraBold
                    font.pixelSize: root.du(18)
                    font.letterSpacing: root.du(18) * 0.1
                    anchors.bottom: parent.bottom
                  }

                  Text {
                    text: {
                      if (!section.mon)
                        return ""
                      var ipc = section.mon.lastIpcObject
                      var hz = ipc && ipc.refreshRate
                        ? " · " + Math.round(ipc.refreshRate) + " Hz" : ""
                      var pri = section.isFocusedMonitor ? " · primary" : ""
                      return section.mon.width + " × " + section.mon.height + hz + pri
                    }
                    color: root.cTextLow
                    font.family: root.bodyFamily
                    font.pixelSize: root.du(13)
                    font.letterSpacing: root.du(13) * 0.06
                    anchors.bottom: parent.bottom
                  }
                }

                Rectangle {
                  anchors.right: parent.right
                  anchors.bottom: parent.bottom
                  anchors.bottomMargin: root.du(8)
                  visible: section.isFocusedMonitor
                  width: focusedLabel.implicitWidth + root.du(18)
                  height: root.du(20)
                  color: root.cAccent

                  Text {
                    id: focusedLabel

                    anchors.centerIn: parent
                    text: "FOCUSED"
                    color: root.cInk
                    font.family: root.bodyFamily
                    font.weight: Font.DemiBold
                    font.pixelSize: root.du(11)
                    font.letterSpacing: root.du(11) * 0.14
                  }
                }

                Rectangle {
                  anchors.left: parent.left
                  anchors.right: parent.right
                  anchors.bottom: parent.bottom
                  height: 2
                  color: root.cRule
                }
              }

              // workspace cards - Flow so more than a row's worth wraps
              // instead of running off the edge of the screen.
              // The Item wrapper exists so a DropArea can cover the whole
              // card row: dropping a workspace here reparents it to this
              // monitor.
              Item {
                width: parent.width
                height: cardsFlow.height

                DropArea {
                  anchors.fill: parent
                  keys: ["omarchy-workspace"]
                  onEntered: section.dropHover = true
                  onExited: section.dropHover = false
                  onDropped: {
                    section.dropHover = false
                    root.moveWorkspaceToMonitor(root.dragWsId,
                      section.mon ? section.mon.name : "")
                  }
                }

                Rectangle {
                  anchors.fill: parent
                  anchors.margins: -root.du(6)
                  opacity: section.dropHover && root.dragging && section.mon
                    && section.mon.name !== root.dragFromMonitor ? 1 : 0
                  color: Qt.rgba(root.cAccent.r, root.cAccent.g, root.cAccent.b, 0.05)
                  border.width: 2
                  border.color: root.cAccent
                  z: 5

                  Behavior on opacity {
                    NumberAnimation { duration: 140 }
                  }
                }

                Flow {
                  id: cardsFlow
                  width: parent.width
                  spacing: root.du(20)

                  move: Transition {
                    NumberAnimation {
                      properties: "x,y"
                      duration: 220
                      easing.type: Easing.OutCubic
                    }
                  }
                  add: Transition {
                    NumberAnimation {
                      properties: "opacity"
                      from: 0
                      to: 1
                      duration: 180
                    }
                  }

                  Repeater {
                    model: section.entries

                    Rectangle {
                      id: cardRect

                      required property var modelData
                      required property int index

                      // Staggered rise, mirroring the mockup's per-card delays.
                      property real revealShift: root.du(16)
                      property real revealFade: 0

                      SequentialAnimation {
                        running: root.opened

                        PauseAnimation { duration: 60 + cardRect.index * 45 }
                        ParallelAnimation {
                          NumberAnimation {
                            target: cardRect; property: "revealShift"
                            from: root.du(16); to: 0
                            duration: 420; easing.type: Easing.OutCubic
                          }
                          NumberAnimation {
                            target: cardRect; property: "revealFade"
                            from: 0; to: 1; duration: 300
                          }
                        }
                      }

                      transform: Translate { y: cardRect.revealShift }

                      readonly property int wsId: modelData.id
                      readonly property var ws: modelData.ws
                      readonly property var windows: ws && ws.toplevels ? ws.toplevels.values : []
                      readonly property bool isEmpty: windows.length === 0
                      readonly property bool isFocused: Hyprland.focusedWorkspace
                        && Hyprland.focusedWorkspace.id === wsId
                      // HoverHandler rather than cardMouse.containsMouse: the
                      // window tiles are declared after the MouseArea and sit on
                      // top of it, so hovering the thumbnails - i.e. most of the
                      // card - never reached it.
                      readonly property bool hovered: cardHover.hovered && !root.dragging

                      HoverHandler {
                        id: cardHover
                      }
                      readonly property bool beingDragged: root.dragging
                        && root.dragWsId === wsId

                      width: root.du(326)
                      height: root.du(190)
                      color: isEmpty && !isFocused
                        ? "transparent"
                        : (isFocused ? root.cCardFocus : root.cCard)
                      border.width: 2
                      // Hover lifts the border to the accent - brightening reads
                      // as interactive, where the old opacity dip read as disabled.
                      border.color: hovered
                        ? root.cAccent
                        : (isFocused
                          ? root.cAccent
                          : (isEmpty ? Qt.rgba(1, 1, 1, 0.07) : root.cLine))

                      // The card being dragged sits back so the ghost reads as
                      // the thing you are carrying.
                      scale: beingDragged ? 0.97 : (hovered ? 1.02 : 1.0)
                      opacity: (beingDragged ? 0.4 : 1.0) * revealFade
                      z: hovered ? 2 : 0

                      Behavior on scale {
                        NumberAnimation { duration: 130; easing.type: Easing.OutCubic }
                      }
                      Behavior on opacity {
                        NumberAnimation { duration: 130 }
                      }
                      Behavior on border.color {
                        ColorAnimation { duration: 130 }
                      }

                      // Subtle wash under the tiles so the whole card responds,
                      // not just its outline.
                      Rectangle {
                        anchors.fill: parent
                        anchors.margins: 2
                        color: root.cTextHi
                        opacity: cardRect.hovered ? 0.055 : 0

                        Behavior on opacity {
                          NumberAnimation { duration: 130 }
                        }
                      }

                      MouseArea {
                        id: cardMouse

                        anchors.fill: parent
                        hoverEnabled: true
                        // Stop the Flickable stealing the press, or a drag turns
                        // into a scroll the moment it crosses the flick threshold.
                        preventStealing: true

                        property point pressPos
                        property bool armed: false

                        onPressed: function (mouse) {
                          pressPos = Qt.point(mouse.x, mouse.y)
                          armed = true
                        }

                        onPositionChanged: function (mouse) {
                          if (!armed)
                            return
                          if (!root.dragging) {
                            var dx = mouse.x - pressPos.x
                            var dy = mouse.y - pressPos.y
                            if (Math.sqrt(dx * dx + dy * dy) < root.du(12))
                              return
                            root.dragWsId = cardRect.wsId
                            root.dragFromMonitor = section.mon ? section.mon.name : ""
                            root.dragging = true
                          }
                          var p = mapToItem(keys, mouse.x, mouse.y)
                          dragProxy.x = p.x - dragProxy.width / 2
                          dragProxy.y = p.y - dragProxy.height / 2
                        }

                        // A press that never became a drag is just a click.
                        onReleased: {
                          armed = false
                          if (root.dragging) {
                            dragProxy.Drag.drop()
                            root.dragging = false
                            root.dragWsId = -1
                            root.dragFromMonitor = ""
                          } else {
                            root.jumpTo(cardRect.wsId)
                          }
                        }

                        onCanceled: {
                          armed = false
                          root.dragging = false
                          root.dragWsId = -1
                          root.dragFromMonitor = ""
                        }
                      }

                      Behavior on opacity {
                        NumberAnimation { duration: 90 }
                      }

                      // card title bar
                      Rectangle {
                        id: titleBar

                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.margins: parent.border.width
                        height: root.du(30)
                        color: cardRect.isFocused && !cardRect.isEmpty
                          ? root.cAccent : "transparent"

                        Rectangle {
                          anchors.left: parent.left
                          anchors.right: parent.right
                          anchors.bottom: parent.bottom
                          height: 2
                          visible: !(cardRect.isFocused && !cardRect.isEmpty)
                          color: cardRect.isFocused
                            ? root.cAccent
                            : (cardRect.isEmpty ? Qt.rgba(1, 1, 1, 0.07) : root.cLine)
                        }

                        Text {
                          anchors.left: parent.left
                          anchors.leftMargin: root.du(10)
                          anchors.verticalCenter: parent.verticalCenter
                          text: cardRect.wsId === 10 ? "0" : String(cardRect.wsId)
                          color: cardRect.isFocused && !cardRect.isEmpty
                            ? root.cInk
                            : (cardRect.isFocused ? root.cAccentText
                              : (cardRect.isEmpty ? root.cTextFaint : root.cTextMid))
                          font.family: root.headingFamily
                          font.weight: Font.ExtraBold
                          font.pixelSize: root.du(15)
                          font.letterSpacing: root.du(15) * 0.04
                        }

                        Text {
                          anchors.right: parent.right
                          anchors.rightMargin: root.du(10)
                          anchors.verticalCenter: parent.verticalCenter
                          visible: cardRect.isFocused
                          text: "CURRENT"
                          color: cardRect.isEmpty
                            ? root.cAccentText : Qt.rgba(0.07, 0.07, 0.07, 0.72)
                          font.family: root.bodyFamily
                          font.weight: Font.DemiBold
                          font.pixelSize: root.du(11)
                          font.letterSpacing: root.du(11) * 0.14
                        }
                      }

                      // empty-state label
                      Text {
                        anchors.left: parent.left
                        anchors.bottom: parent.bottom
                        anchors.leftMargin: root.du(10)
                        anchors.bottomMargin: root.du(10)
                        visible: cardRect.isEmpty
                        text: "EMPTY"
                        color: root.cTextFaint
                        font.family: root.bodyFamily
                        font.pixelSize: root.du(11)
                        font.letterSpacing: root.du(11) * 0.16
                      }

                      // window tiles
                      Grid {
                        id: tiles

                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: titleBar.bottom
                        anchors.bottom: parent.bottom
                        anchors.margins: root.du(8)
                        visible: !cardRect.isEmpty
                        columns: root.tileColumns(cardRect.windows.length)
                        rows: Math.ceil(cardRect.windows.length / columns)
                        spacing: root.du(6)

                        readonly property real tw: (width - spacing * (columns - 1)) / columns
                        readonly property real th: (height - spacing * (rows - 1)) / rows

                        Repeater {
                          model: cardRect.windows

                          Rectangle {
                            id: tile

                            required property var modelData

                            readonly property bool isActive: modelData.activated

                            width: tiles.tw
                            height: tiles.th
                            color: isActive ? root.cTileActive : root.cTile
                            border.width: 1
                            border.color: isActive ? root.cRule : root.cLine

                            // The mockup puts an accent rule on the active
                            // window's tile.
                            Rectangle {
                              anchors.left: parent.left
                              anchors.right: parent.right
                              anchors.top: parent.top
                              height: 2
                              visible: tile.isActive
                              color: root.cAccent
                              z: 2
                            }

                            // Live capture, kept as the tile's content - the
                            // mockup used placeholder icons because it was drawn
                            // before we knew hidden workspaces were capturable.
                            ScreencopyView {
                              id: view

                              // Only capture while the overview is open and the
                              // window has a real size. The plugin stays loaded
                              // (keepLoaded), and a capture of a zero-sized
                              // window retries forever, logging two warnings
                              // per frame - enough to fill /run/user in hours.
                              readonly property var ipcSize: tile.modelData.lastIpcObject
                                ? tile.modelData.lastIpcObject.size : null
                              readonly property bool captureable: root.opened
                                && tile.width > 2 && tile.height > 2
                                && !(ipcSize && (ipcSize[0] <= 0 || ipcSize[1] <= 0))
                              captureSource: captureable ? tile.modelData.wayland : null
                              // Capturing every window off-screen while a drag
                              // is in flight is what makes it stutter; freeze on
                              // the last frame until the drop lands.
                              live: captureable && !root.dragging

                              readonly property real ar: sourceSize.height > 0
                                ? sourceSize.width / sourceSize.height : 1.78

                              anchors.centerIn: parent
                              width: Math.min(parent.width - 2, (parent.height - 2) * ar)
                              height: width / ar
                            }

                            Text {
                              anchors.centerIn: parent
                              width: parent.width - root.du(10)
                              visible: !view.hasContent
                              text: tile.modelData.title
                              color: root.cTextLow
                              elide: Text.ElideRight
                              horizontalAlignment: Text.AlignHCenter
                              font.family: root.bodyFamily
                              font.pixelSize: root.du(11)
                              font.letterSpacing: root.du(11) * 0.1
                            }

                            MouseArea {
                              anchors.fill: parent
                              onClicked: root.focusWindow(tile.modelData)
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
        }

        }

        // ---- legend (reserved footer, never overlapped by content) ---------
        Column {
          id: footer

          anchors.left: parent.left
          anchors.right: parent.right
          anchors.bottom: parent.bottom
          spacing: root.du(14)

          Rectangle {
            width: root.du(510)
            height: 1
            color: root.cRule
          }

          Row {
            spacing: root.du(18)

            Repeater {
              model: [
                { k: "1–9", v: "jump to workspace" },
                { k: "ESC", v: "close" },
                { k: "CLICK", v: "focus a window" },
                { k: "DRAG", v: "move workspace to another monitor" }
              ]

              Row {
                required property var modelData

                spacing: root.du(9)

                Rectangle {
                  width: keyLabel.implicitWidth + root.du(14)
                  height: root.du(22)
                  color: "transparent"
                  border.width: 1
                  border.color: root.cRule
                  anchors.verticalCenter: parent.verticalCenter

                  Text {
                    id: keyLabel

                    anchors.centerIn: parent
                    text: modelData.k
                    color: root.cText
                    font.family: root.bodyFamily
                    font.pixelSize: root.du(11)
                    font.letterSpacing: root.du(11) * 0.1
                  }
                }

                Text {
                  text: modelData.v
                  color: root.cTextLow
                  font.family: root.bodyFamily
                  font.pixelSize: root.du(13)
                  anchors.verticalCenter: parent.verticalCenter
                }
              }
            }
          }
        }
      }
    }
  }
}
