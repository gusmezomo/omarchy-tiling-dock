import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "DockModel.js" as DockModel

// One screen's dock. It stays mapped and only hides its contents, so switching
// to a floating workspace does not wait on a fresh layer surface. While hidden the
// mask is empty and clicks fall through to the windows below.
PanelWindow {
  id: window
  // Right-to-left languages read this window mirrored.
  Binding { target: window.contentItem; property: "LayoutMirroring.enabled"; value: Commons.I18n.rightToLeft }
  Binding { target: window.contentItem; property: "LayoutMirroring.childrenInherit"; value: true }


  property var dock: null

  readonly property string position: dock ? dock.position : "bottom"
  readonly property bool vertical: dock ? dock.vertical : false
  readonly property var monitor: Hyprland.monitorFor(screen)
  readonly property var workspace: monitor ? monitor.activeWorkspace : null
  readonly property int workspaceId: workspace ? workspace.id : -1
  // The most fullscreen window on the workspace, as Hyprland counts it: 1 is
  // maximized, and 2 or 3 fullscreen.
  readonly property int fullscreenMode: {
    var mode = 0
    var toplevels = Hyprland.toplevels.values
    for (var i = 0; i < toplevels.length; i++) {
      var toplevel = toplevels[i]
      if (!toplevel.workspace || toplevel.workspace.id !== workspaceId) continue
      var ipc = toplevel.lastIpcObject
      mode = Math.max(mode, ipc && ipc.fullscreen ? ipc.fullscreen : 0)
    }
    return mode
  }
  // Shown on every workspace, tiled or floating (the stock dock only shows on floating ones).
  readonly property bool shown: !!dock && fullscreenMode < 2
  // With auto-hide on, the dock waits off screen until the pointer reaches its
  // edge, and stays while the pointer, a menu, or a drag still needs it. A
  // maximized window hides the dock the same way, so it can still be called up.
  // Windows on this monitor's active workspace. With auto-hide on, an empty
  // workspace keeps the dock on screen; it only tucks away once an app is open.
  readonly property int workspaceWindowCount: {
    var count = 0
    var toplevels = Hyprland.toplevels.values
    for (var i = 0; i < toplevels.length; i++) {
      if (toplevels[i].workspace && toplevels[i].workspace.id === workspaceId) count++
    }
    return count
  }
  readonly property bool autohide: !!dock && (dock.visibility === "hidden" || (dock.visibility === "first-app" && workspaceWindowCount > 0) || fullscreenMode === 1)
  property bool revealed: false
  readonly property bool menuOpen: menuItem !== null || settingsMenu
  readonly property bool tucked: autohide && !(revealed || menuOpen || dragging || insertIndex >= 0)
  readonly property bool contentShown: shown && !tucked

  readonly property int gap: Style.spacing.xs
  readonly property int iconSize: Math.round(36 * Style.fontScale)
  // Each app has a square slot with its icon in the middle, and the slots run
  // straight to the edge of the dock.
  readonly property int iconInset: Style.spacing.md
  readonly property int slotSize: iconSize + iconInset * 2
  // Extra cross-axis room along the outer edge in "number" mode so the
  // workspace pill sits cleanly inside the dock panel without pushing icons
  // against the opposite border.
  readonly property int numberExtraDepth: window.indicators === "number" ? Math.max(3, Math.round(3 * Style.fontScale)) : 0
  readonly property int slotDepth: slotSize + numberExtraDepth
  // Nudge icons slightly inward in "dot" mode so the dot sits cleanly along
  // the outer edge without crowding the icon or the panel border.
  readonly property int dotIconOffset: window.indicators === "dot" ? Math.max(1, Math.round(Style.fontScale)) : 0
  readonly property int iconX: position === "left" ? iconInset + numberExtraDepth + dotIconOffset
    : position === "right" ? iconInset - dotIconOffset
    : iconInset
  readonly property int iconY: position === "top" ? iconInset + numberExtraDepth + dotIconOffset
    : position === "bottom" ? iconInset - dotIconOffset
    : iconInset
  // A pinned app that is not running is drawn faded, but not so far that it
  // gets lost against the wallpaper.
  readonly property real idleOpacity: 0.85
  // The panel behind the icons: none, glassy or opaque.
  readonly property string background: dock ? dock.background : "none"
  readonly property real glassOpacity: dock ? dock.glassOpacity : 0.4
  readonly property string iconColors: dock ? dock.iconColors : "original"
  readonly property string indicators: dock ? dock.indicators : "dot"
  readonly property real themeBrightness: dock ? dock.themeBrightness : 0.5
  readonly property real themeContrast: dock ? dock.themeContrast : 0.5
  readonly property color activeThemeColor: dock ? dock.activeThemeColor : Commons.Color.accent
  readonly property string themeColorToken: dock ? dock.themeColorToken : "accent"
  readonly property var themePalette: dock ? dock.themePalette : []
  readonly property string currentThemeName: dock ? dock.currentThemeName : ""
  // Room inward of the dock for its menus: an app's menu has up to three rows,
  // and the apps button's settings strip is as deep as its groups.
  readonly property int appMenuDepth: vertical ? Style.space(180)
    : Style.spacing.popupRowHeight * 3 + Style.spacing.sm * 2 + Style.normalBorderWidth * 2
  readonly property int popupRoom: Math.max(appMenuDepth, vertical ? settingsPanel.width : settingsPanel.height) + gap * 2
  // Icons pop away from the screen edge.
  readonly property int popOrigin: position === "top" ? Item.Top
    : position === "left" ? Item.Left
    : position === "right" ? Item.Right
    : Item.Bottom

  // The app being dragged along the dock, how far the pointer has taken it,
  // and the slot it would land in.
  property int dragIndex: -1
  property int dropIndex: -1
  property real dragOffset: 0
  readonly property bool dragging: dragIndex >= 0
  // Off while a drop resets the slots: they snap to where the reorder puts
  // them rather than sliding back from where they stepped aside. Set before
  // the drag state changes, so the slots never see the reset animated.
  property bool animateShifts: true
  // After a drop the slots have moved under a pointer that has not, so what
  // they think is hovered is stale until it moves again.
  property bool hoverStale: false
  property point dropPoint
  // Where an app dragged in from the app grid would land, or -1.
  property int insertIndex: -1

  // Where this window sits on its screen, which a point from the app grid's
  // fullscreen surface is given in: against its edge, clear of the space
  // other surfaces such as the bar reserve. Hyprland lists that space as
  // left, top, right, bottom.
  function origin() {
    var reserved = monitor && monitor.lastIpcObject && monitor.lastIpcObject.reserved ? monitor.lastIpcObject.reserved : [0, 0, 0, 0]
    var left = reserved[0] || 0, top = reserved[1] || 0, right = reserved[2] || 0, bottom = reserved[3] || 0
    var x = window.position === "right" ? screen.width - right - window.width : left
    var y = window.position === "bottom" ? screen.height - bottom - window.height : top
    return Qt.point(x, y)
  }

  // An app from the app grid lands where the pointer is, once it is over the
  // dock or close to it on the inward side.
  function moveExternalDrag(screenX, screenY) {
    var at = window.origin()
    var point = Qt.point(screenX - at.x - body.x, screenY - at.y - body.y)
    var reach = window.slotSize
    var along = window.vertical ? point.y : point.x
    var across = window.vertical ? point.x : point.y
    var length = window.vertical ? body.height : body.width
    var depth = window.vertical ? body.width : body.height
    var near = along >= -window.slotSize && along <= length + window.slotSize && across >= -reach && across <= depth + reach
    if (window.shown && window.autohide && near) window.revealed = true
    window.insertIndex = window.shown && near ? window.slotIndexAt(point) : -1
  }

  function dropExternalDrag(screenX, screenY, key) {
    window.moveExternalDrag(screenX, screenY)
    window.settleShifts()
    if (window.insertIndex >= 0 && key && window.dock) window.dock.pinAt(key, window.insertIndex)
    window.endExternalDrag()
  }

  function endExternalDrag() {
    window.insertIndex = -1
    if (window.autohide) hideTimer.restart()
  }

  // The slot a point along the dock falls before, counting from the first app.
  function slotIndexAt(point) {
    var along = window.vertical ? point.y : point.x
    var first = window.slotSize
    var count = window.dock ? window.dock.itemModel.count : 0
    return Math.max(0, Math.min(count, Math.round((along - first) / window.slotSize)))
  }
  property var menuItem: null
  property Item menuSlot: null
  // The apps button's menu: where the dock sits and whether it hides.
  property bool settingsMenu: false

  onWorkspaceIdChanged: if (dock) dock.readMode(workspaceId)
  onShownChanged: {
    if (shown) return
    closeMenu()
    window.revealed = false
  }
  Component.onCompleted: if (dock) dock.readMode(workspaceId)

  function openMenu(item, slot) {
    window.settingsMenu = false
    window.menuItem = item
    window.menuSlot = slot
  }

  function openSettingsMenu(slot) {
    window.menuItem = null
    window.settingsMenu = true
    window.menuSlot = slot
  }

  function settleShifts() {
    window.animateShifts = false
    Qt.callLater(function() { window.animateShifts = true })
  }

  function endDrag() {
    window.settleShifts()
    window.hoverStale = true
    window.dragIndex = -1
    window.dropIndex = -1
    window.dragOffset = 0
  }

  function closeMenu() {
    window.menuItem = null
    window.settingsMenu = false
    window.menuSlot = null
    if (window.autohide) hideTimer.restart()
  }

  // Places the menu inward of the dock, centered on a slot.
  function popupX(slot, popup) {
    if (!slot) return 0
    var center = slot.mapToItem(window.contentItem, slot.width / 2, 0).x
    if (window.position === "left") return body.x + body.width + window.gap
    if (window.position === "right") return body.x - window.gap - popup.width
    return Math.max(window.gap, Math.min(window.width - popup.width - window.gap, center - popup.width / 2))
  }

  function popupY(slot, popup) {
    if (!slot) return 0
    var center = slot.mapToItem(window.contentItem, 0, slot.height / 2).y
    if (window.position === "top") return body.y + body.height + window.gap
    if (window.position === "bottom") return body.y - window.gap - popup.height
    return Math.max(window.gap, Math.min(window.height - popup.height - window.gap, center - popup.height / 2))
  }

  visible: !!dock && dock.visibility !== "off"
  color: "transparent"
  WlrLayershell.namespace: "omarchy-dock"
  WlrLayershell.layer: WlrLayer.Top
  WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
  // Kept clear of the bar's reserved edge, without reserving one of its own:
  // floating windows go where they are put.
  exclusionMode: ExclusionMode.Normal
  exclusiveZone: 0

  anchors {
    top: window.position !== "bottom"
    bottom: window.position !== "top"
    left: window.position !== "right"
    right: window.position !== "left"
  }

  implicitWidth: window.vertical ? window.gap + window.slotDepth + window.popupRoom : 0
  implicitHeight: window.vertical ? 0 : window.gap + window.slotDepth + window.popupRoom

  mask: Region {
    item: window.contentShown ? body : null

    Region { item: window.shown && window.autohide ? edgeTrigger : null }
    Region { item: menu.visible ? menu : null }
    Region { item: settingsPanel.visible ? settingsPanel : null }
  }

  onAutohideChanged: window.revealed = false

  Timer {
    id: hideTimer
    // Long enough to cross a gap between the edge and the icons, no longer.
    interval: 150
    onTriggered: {
      if (!bodyHover.hovered && !edgeHover.hovered && !window.menuOpen && !window.dragging) window.revealed = false
    }
  }

  // The strip along the screen edge that brings an auto-hidden dock back.
  Item {
    id: edgeTrigger

    readonly property int depth: window.gap + Style.spacing.xxs

    x: window.position === "left" ? 0 : window.position === "right" ? window.width - depth : body.x
    y: window.position === "top" ? 0 : window.position === "bottom" ? window.height - depth : body.y
    width: window.vertical ? depth : body.width
    height: window.vertical ? body.height : depth

    HoverHandler {
      id: edgeHover
      onHoveredChanged: {
        if (hovered) window.revealed = true
        else hideTimer.restart()
      }
    }
  }

  HyprlandFocusGrab {
    active: window.menuOpen
    windows: [window]
    onCleared: window.closeMenu()
  }

  Item {
    id: body

    // The strip keeps its order in every language, like the bar: drags and
    // drops reckon slots along x from the first app. Only the menu mirrors.
    LayoutMirroring.enabled: false
    LayoutMirroring.childrenInherit: true

    width: slots.implicitWidth
    height: slots.implicitHeight
    // How far the dock is tucked past its edge. Auto-hide slides it, but only
    // while the dock is on screen: arriving on a floating workspace shows it
    // where it belongs at once.
    property real tuck: window.tucked ? window.slotDepth + window.gap : 0

    // Tucking away is quicker than coming back. A gentler curve than
    // Style.easeOut, which crosses the short slide in a frame or two.
    Behavior on tuck {
      id: tuckMotion
      enabled: window.shown
      NumberAnimation {
        duration: Style.duration(tuckMotion.targetValue > 0 ? 120 : 180)
        easing.type: Easing.OutCubic
      }
    }

    x: window.position === "left" ? window.gap - tuck
      : window.position === "right" ? window.width - width - window.gap + tuck
      : Math.round((window.width - width) / 2)
    y: window.position === "top" ? window.gap - tuck
      : window.position === "bottom" ? window.height - height - window.gap + tuck
      : Math.round((window.height - height) / 2)
    // Switching between tiled and floating workspaces shows and hides the dock
    // at once, with nothing to watch in between. Hidden by opacity rather than
    // visibility, so the icons keep their textures and are drawn on the first
    // frame back instead of being uploaded again.
    opacity: window.shown ? 1 : 0

    HoverHandler {
      id: bodyHover
      onHoveredChanged: if (!hovered && window.autohide) hideTimer.restart()
      // Only a real move clears it: the release itself reports the pointer too.
      onPointChanged: {
        if (!window.hoverStale || window.dragging) return
        var at = point.position
        if (Math.hypot(at.x - window.dropPoint.x, at.y - window.dropPoint.y) > Style.space(4)) window.hoverStale = false
      }
    }

    // macOS-style panel behind the icons, in the bar's color so it follows the
    // theme. Glassy lets the wallpaper show through by dock.glassOpacity. The
    // blur rule ignores only fully clear pixels, so Hyprland blurs behind the
    // panel at any opacity and not the clear rest of the surface. The slots'
    // own padding is the panel's margin around the icons.
    Rectangle {
      id: panel

      property color base: Commons.Color.bar.background
      readonly property color edge: Commons.Color.bar.text

      visible: window.background !== "none"
      z: -1
      anchors.fill: parent
      radius: Math.round(window.slotSize * 0.3)
      color: window.background === "glassy" ? Qt.rgba(base.r, base.g, base.b, window.glassOpacity) : Qt.rgba(base.r, base.g, base.b, 1)
      border.width: Math.max(1, Math.round(Style.fontScale))
      border.color: Qt.rgba(edge.r, edge.g, edge.b, window.background === "glassy" ? 0.18 : 0.1)
      antialiasing: true

      // A theme change cross-fades the panel, like the bar.
      Behavior on base { ColorAnimation { duration: Style.duration(250); easing.type: Easing.OutCubic } }
    }

    // macOS-style divider between the pinned apps and the ones only running.
    // It sits in the padding between two icons, so slots keep their size and
    // drag math stays the same. The apps button takes the first slot.
    Rectangle {
      readonly property int pinned: window.dock ? window.dock.pinnedCount : 0
      readonly property real boundary: (1 + pinned) * window.slotSize
      readonly property int thickness: Math.max(1, Math.round(Style.fontScale))
      readonly property real length: Math.round(window.iconSize * 0.8)

      visible: pinned > 0 && appRepeater.count > pinned && !window.dragging && window.insertIndex < 0
      z: 2
      color: Commons.Color.bar.text
      opacity: 0.55
      radius: thickness / 2
      x: slots.x + (window.vertical ? window.iconX + (window.iconSize - length) / 2 : boundary - thickness / 2)
      y: slots.y + (window.vertical ? boundary - thickness / 2 : window.iconY + (window.iconSize - length) / 2)
      width: window.vertical ? length : thickness
      height: window.vertical ? thickness : length
    }

    Grid {
      id: slots
      anchors.centerIn: parent
      columns: window.vertical ? 1 : appRepeater.count + 1

      AppsSlot {}

      Repeater {
        id: appRepeater
        model: window.dock ? window.dock.itemModel : null

        delegate: AppSlot {}
      }
    }
  }

  component Slot: Item {
    id: slot

    // Only the dragged icon is lifted while a drag is on; none of the others
    // pop as it passes over them.
    property bool hovered: mouse.containsMouse && !window.hoverStale && !window.dragging
    property bool pressed: mouse.pressed
    property alias mouse: mouse

    width: window.vertical ? window.slotDepth : window.slotSize
    height: window.vertical ? window.slotSize : window.slotDepth

    MouseArea {
      id: mouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
    }
  }

  component AppsSlot: Slot {
    id: appsSlot

    property real displayedShift: window.insertIndex >= 0 ? -window.slotSize / 2 : 0

    Behavior on displayedShift {
      enabled: window.animateShifts
      NumberAnimation { duration: Style.duration(150); easing.type: Easing.Bezier; easing.bezierCurve: Style.easeOut }
    }

    transform: Translate {
      x: window.vertical ? 0 : appsSlot.displayedShift
      y: window.vertical ? appsSlot.displayedShift : 0
    }

    mouse.onClicked: function(event) {
      if (event.button === Qt.RightButton) {
        window.openSettingsMenu(appsSlot)
        return
      }
      window.closeMenu()
      if (window.dock) window.dock.openApps()
    }

    // The Omarchy logo marks the apps and settings button at the start of the
    // dock. The SVG carries the official 5-band tonal shading with softly
    // rounded outer corners; a contrasting backing fills the cutouts so the
    // logo stays crisp over any wallpaper.
    Item {
      readonly property int logoSize: Math.round(window.iconSize * 0.88)

      x: window.iconX
      y: window.iconY
      width: window.iconSize
      height: window.iconSize
      scale: appsSlot.hovered ? 1.15 : 1
      transformOrigin: window.popOrigin

      Behavior on scale { NumberAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic } }

      Rectangle {
        id: logoBacking

        readonly property color themeBg: Commons.Color.background
        readonly property real bgLum: 0.299 * themeBg.r + 0.587 * themeBg.g + 0.114 * themeBg.b
        readonly property real logoLum: 0.299 * omarchyLogo.logoColor.r + 0.587 * omarchyLogo.logoColor.g + 0.114 * omarchyLogo.logoColor.b
        readonly property bool useLightBacking: bgLum >= 0.5 && window.iconColors !== "mono" && logoLum < 0.45
        property color baseColor: useLightBacking
          ? themeBg
          : (bgLum < 0.5 ? themeBg : Qt.rgba(0.1, 0.11, 0.13, 1))

        anchors.centerIn: parent
        width: parent.logoSize
        height: parent.logoSize
        radius: width * 0.1
        color: Qt.rgba(baseColor.r, baseColor.g, baseColor.b, 0.9)
        antialiasing: true

        Behavior on baseColor { ColorAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic } }
      }

      Image {
        id: omarchyLogo

        readonly property color logoColor: window.iconColors === "theme"
          ? window.activeThemeColor
          : Commons.Color.accent

        anchors.centerIn: parent
        width: parent.logoSize
        height: parent.logoSize
        // Rasterize on a multiple of the logo's 15x15 grid so every stroke stays crisp.
        sourceSize: Qt.size(120, 120)
        source: Qt.resolvedUrl("icons/omarchy.svg")
        fillMode: Image.PreserveAspectFit
        smooth: true
        mipmap: true
        layer.enabled: true
        layer.smooth: true
        layer.textureSize: Qt.size(width * 2, height * 2)
        layer.effect: ShaderEffect {
          property variant source
          property color tintColor: omarchyLogo.logoColor
          property real brightness: window.iconColors === "theme" ? window.themeBrightness : 0.5
          property real contrast: window.iconColors === "theme" ? window.themeContrast : 0.5
          property real monoMode: window.iconColors === "mono" ? 1 : 0
          fragmentShader: Qt.resolvedUrl("shaders/icon-tint.qsb")

          Behavior on tintColor { ColorAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic } }
        }
      }
    }
  }

  component AppSlot: Slot {
    id: appSlot

    required property int index
    required property string key
    readonly property var modelData: window.dock ? window.dock.itemFor(key) : null
    readonly property bool launching: !!window.dock && window.dock.isLaunching(key)
    readonly property bool lifted: window.dragIndex === index
    property point pressPoint
    property bool dragged: false
    readonly property int windowCount: modelData ? modelData.windows.length : 0
    readonly property bool focused: {
      var active = ToplevelManager.activeToplevel
      var windows = modelData ? modelData.windows : null
      if (!windows || windows.length === 0) return false
      for (var i = 0; i < windows.length; i++) {
        var tl = windows[i].toplevel
        if (tl && (tl.activated || (active && tl === active))) return true
      }
      return false
    }
    readonly property bool allMinimized: {
      var windows = modelData ? modelData.windows : null
      if (!windows || windows.length === 0) return false
      for (var i = 0; i < windows.length; i++) {
        if (!windows[i].minimized) return false
      }
      return true
    }
    readonly property string workspaceText: modelData
      ? DockModel.workspaceIndicatorText(modelData.windows)
      : ""
    property real pulse: 1

    // Slots between where the dragged app was and where it would land step
    // aside to make room; the dragged one follows the pointer.
    readonly property real shift: window.insertIndex >= 0 ? (index >= window.insertIndex ? 1 : -1) * window.slotSize / 2
      : !window.dragging ? 0
      : lifted ? window.dragOffset
      : (window.dragIndex < index && index <= window.dropIndex) ? -window.slotSize
      : (window.dropIndex <= index && index < window.dragIndex) ? window.slotSize
      : 0
    property real displayedShift: shift

    // Only while dragging: once the drop reorders the slots, they are already
    // where they were shown.
    Behavior on displayedShift {
      enabled: window.animateShifts && ((window.dragging && !appSlot.lifted) || window.insertIndex >= 0)
      NumberAnimation { duration: Style.duration(150); easing.type: Easing.Bezier; easing.bezierCurve: Style.easeOut }
    }

    z: lifted ? 1 : 0

    // The slot, and the pointer handling in it, stays where it is; only the
    // icon moves. Reading the pointer through a slot that moves with it would
    // feed each move back into the next.
    function bodyPoint(event) {
      return appSlot.mapToItem(body, event.x, event.y)
    }

    mouse.onPressed: function(event) {
      appSlot.dragged = false
      if (event.button === Qt.LeftButton) appSlot.pressPoint = appSlot.bodyPoint(event)
    }

    mouse.onPositionChanged: function(event) {
      if (!(appSlot.mouse.pressedButtons & Qt.LeftButton)) return
      var point = appSlot.bodyPoint(event)
      var delta = window.vertical ? point.y - appSlot.pressPoint.y : point.x - appSlot.pressPoint.x
      // A press that wanders is a drag in the making, not a click.
      if (Math.hypot(point.x - appSlot.pressPoint.x, point.y - appSlot.pressPoint.y) > Style.space(4)) appSlot.dragged = true
      if (!window.dragging) {
        if (Math.abs(delta) < Style.space(6)) return
        window.closeMenu()
        // The landing slot first: with the dragged slot set and no landing
        // slot yet, every slot before it would count as in between and step
        // aside for a moment.
        window.dropIndex = appSlot.index
        window.dragIndex = appSlot.index
      }
      if (!appSlot.lifted) return
      window.dragOffset = delta
      window.dropIndex = DockModel.dropIndex(appSlot.index, delta, window.slotSize, appRepeater.count)
    }

    mouse.onReleased: function(event) {
      if (!appSlot.lifted) return
      window.dropPoint = appSlot.mapToItem(body, event.x, event.y)
      var from = window.dragIndex
      var to = window.dropIndex
      appSlot.dragged = true
      window.endDrag()
      window.dock.moveItem(from, to)
    }

    mouse.onCanceled: if (appSlot.lifted) window.endDrag()

    mouse.onClicked: function(event) {
      // A drag ends in a release over the app, which is not a click on it.
      if (appSlot.dragged) {
        appSlot.dragged = false
        return
      }
      if (event.button === Qt.RightButton) {
        window.openMenu(appSlot.modelData, appSlot)
        return
      }
      window.closeMenu()
      if (event.button === Qt.MiddleButton) window.dock.launch(appSlot.modelData)
      else window.dock.activate(appSlot.modelData)
    }

    // Running apps are drawn in full, pinned ones that are not running faded,
    // and one that is starting pulses between the two.
    Image {
      x: window.iconX
      y: window.iconY
      width: window.iconSize
      height: window.iconSize
      sourceSize: Qt.size(window.iconSize * 2, window.iconSize * 2)
      source: window.dock && appSlot.modelData ? window.dock.iconFor(appSlot.modelData) : ""
      fillMode: Image.PreserveAspectFit
      asynchronous: true
      smooth: true
      mipmap: true
      // Theme and mono colors use a custom shader over the icon (perceptual
      // luminance with brightness/contrast shaping so highlights never blow out).
      // Its texture is twice the icon's size so hover pops stay sharp.
      layer.enabled: window.iconColors !== "original"
      layer.smooth: true
      layer.textureSize: Qt.size(width * 2, height * 2)
      layer.effect: ShaderEffect {
        property variant source
        property color tintColor: window.activeThemeColor
        property real brightness: window.themeBrightness
        property real contrast: window.themeContrast
        property real monoMode: window.iconColors === "mono" ? 1 : 0
        fragmentShader: Qt.resolvedUrl("shaders/icon-tint.qsb")

        Behavior on tintColor { ColorAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic } }
      }
      opacity: appSlot.launching ? appSlot.pulse : (appSlot.windowCount > 0 ? 1 : window.idleOpacity)
      transform: Translate {
        x: window.vertical ? 0 : appSlot.displayedShift
        y: window.vertical ? appSlot.displayedShift : 0
      }
      scale: appSlot.lifted || appSlot.hovered ? 1.15 : 1
      transformOrigin: window.popOrigin

      Behavior on scale { NumberAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic } }
    }

    // Running indicator along the outer edge of the slot: a subtle dot for
    // open apps (or workspace number below when indicators == "number"),
    // stretching into a short pill when the app is focused.
    Rectangle {
      id: runningIndicator

      readonly property bool showNumber: window.indicators === "number"
        && appSlot.windowCount > 0
        && !appSlot.focused
        && appSlot.workspaceText.length > 0
      readonly property bool active: window.indicators !== "off"
        && !showNumber
        && (appSlot.windowCount > 0 || appSlot.launching)
      readonly property int thickness: Math.max(3, Math.round(3 * Style.fontScale))
      readonly property int dotLength: Math.max(4, Math.round(4 * Style.fontScale))
      readonly property int focusedLength: Math.max(12, Math.round(14 * Style.fontScale))
      readonly property int edgeMargin: window.indicators === "number"
        ? Math.max(3, Math.round(3.5 * Style.fontScale))
        : Math.max(2, Math.round(2 * Style.fontScale))
      readonly property real targetLength: !active ? 0
        : (appSlot.focused && appSlot.windowCount > 0 ? focusedLength : dotLength)
      property real shownLength: targetLength

      readonly property color indicatorColor: window.iconColors === "theme"
        ? window.activeThemeColor
        : (window.iconColors === "original" && appSlot.focused ? Commons.Color.accent : Commons.Color.bar.text)

      visible: opacity > 0.01 && shownLength > 0.5
      width: window.vertical ? thickness : shownLength
      height: window.vertical ? shownLength : thickness
      radius: thickness / 2
      x: window.position === "left" ? edgeMargin
        : window.position === "right" ? appSlot.width - width - edgeMargin
        : (appSlot.width - width) / 2
      y: window.position === "top" ? edgeMargin
        : window.position === "bottom" ? appSlot.height - height - edgeMargin
        : (appSlot.height - height) / 2
      color: indicatorColor
      opacity: !active ? 0
        : appSlot.launching && appSlot.windowCount === 0 ? Math.max(0.25, (appSlot.pulse - window.idleOpacity) / (1 - window.idleOpacity))
        : appSlot.focused ? 1
        : appSlot.allMinimized ? 0.35
        : 0.65
      antialiasing: true
      transform: Translate {
        x: window.vertical ? 0 : appSlot.displayedShift
        y: window.vertical ? appSlot.displayedShift : 0
      }

      Behavior on shownLength { NumberAnimation { duration: Style.duration(160); easing.type: Easing.OutCubic } }
      Behavior on opacity {
        enabled: !appSlot.launching
        NumberAnimation { duration: Style.duration(140); easing.type: Easing.OutCubic }
      }
      Behavior on color { ColorAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic } }
    }

    // Workspace number(s) centered along the outer edge in "number" mode when
    // the app is open but not focused; morphs to the pill above when focused.
    Rectangle {
      id: workspaceNumber

      readonly property bool active: runningIndicator.showNumber
      readonly property int edgeMargin: Math.max(2, Math.round(2 * Style.fontScale))
      readonly property int badgeHeight: Math.max(14, Math.round(14 * Style.fontScale))
      readonly property int padX: Math.max(4, Math.round(4 * Style.fontScale))
      readonly property color surface: Commons.Color.bar.background
      readonly property color badgeColor: runningIndicator.indicatorColor
      property string shownText: ""

      function syncText() {
        if (appSlot.workspaceText.length > 0) shownText = appSlot.workspaceText
      }

      Component.onCompleted: syncText()
      Connections {
        target: appSlot
        function onWorkspaceTextChanged() { workspaceNumber.syncText() }
      }

      visible: opacity > 0.01 && shownText.length > 0
      z: 1
      width: Math.max(badgeHeight, Math.ceil(workspaceNumberLabel.implicitWidth) + padX * 2)
      height: badgeHeight
      radius: height / 2
      color: Qt.rgba(surface.r, surface.g, surface.b, 0.92)
      border.width: Math.max(1, Math.round(Style.fontScale))
      border.color: Qt.rgba(badgeColor.r, badgeColor.g, badgeColor.b, window.iconColors === "theme" ? 0.42 : 0.24)
      opacity: active ? 1 : 0
      antialiasing: true
      x: window.position === "left" ? edgeMargin
        : window.position === "right" ? appSlot.width - width - edgeMargin
        : Math.round((appSlot.width - width) / 2)
      y: window.position === "top" ? edgeMargin
        : window.position === "bottom" ? appSlot.height - height - edgeMargin
        : Math.round((appSlot.height - height) / 2)
      transform: Translate {
        x: window.vertical ? 0 : appSlot.displayedShift
        y: window.vertical ? appSlot.displayedShift : 0
      }

      Behavior on opacity { NumberAnimation { duration: Style.duration(140); easing.type: Easing.OutCubic } }
      Behavior on color { ColorAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic } }
      Behavior on border.color { ColorAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic } }

      Text {
        id: workspaceNumberLabel

        anchors.centerIn: parent
        textFormat: Text.PlainText
        text: workspaceNumber.shownText
        color: Qt.rgba(workspaceNumber.badgeColor.r, workspaceNumber.badgeColor.g, workspaceNumber.badgeColor.b, 0.9)
        font.family: Style.font.family
        font.pixelSize: Math.max(9, Math.round(9.5 * Style.fontScale))
        font.weight: Font.DemiBold

        Behavior on color { ColorAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic } }
      }
    }

    // With animations off it holds still rather than spinning through
    // zero-length steps.
    SequentialAnimation {
      running: appSlot.launching && !Style.reduceMotion
      loops: Animation.Infinite
      onRunningChanged: if (!running) appSlot.pulse = 1

      NumberAnimation { target: appSlot; property: "pulse"; from: 1; to: window.idleOpacity; duration: Style.duration(500); easing.type: Easing.InOutSine }
      NumberAnimation { target: appSlot; property: "pulse"; to: 1; duration: Style.duration(500); easing.type: Easing.InOutSine }
    }
  }

  BorderSurface {
    id: menu

    readonly property var item: window.menuItem
    readonly property bool hasEntry: !!item && !!window.dock && !!window.dock.entryFor(item)
    readonly property bool running: !!item && item.windows.length > 0

    visible: window.contentShown && !!item
    width: Math.max(Style.space(140), menuColumn.implicitWidth) + padding * 2
    height: menuColumn.implicitHeight + padding * 2
    x: window.popupX(window.menuSlot, menu)
    y: window.popupY(window.menuSlot, menu)
    radius: Style.cornerRadius
    color: Commons.Color.popups.background
    borderSpec: Border.surfaceSpec("popups", "border", Commons.Color.popups.border, Style.normalBorderWidth)
    padding: Style.spacing.sm

    Column {
      id: menuColumn
      x: menu.contentLeftInset
      y: menu.contentTopInset
      width: menu.width - menu.contentLeftInset - menu.contentRightInset

      MenuRow {
        visible: menu.hasEntry && menu.running
        text: Commons.I18n.t("dock.newWindow")
        onTriggered: window.dock.launch(menu.item)
      }

      MenuRow {
        visible: menu.hasEntry
        text: menu.item && menu.item.pinned ? Commons.I18n.t("dock.removeFromDock") : Commons.I18n.t("dock.keepInDock")
        onTriggered: window.dock.setPinned(menu.item.key, !menu.item.pinned)
      }

      MenuRow {
        visible: menu.running
        text: Commons.I18n.t("dock.quit")
        onTriggered: window.dock.quit(menu.item)
      }
    }
  }

  // The apps button's settings: a strip like a small dock over the dock, one
  // group per setting side by side (stacked beside a dock on the left or right).
  // Picking an option keeps it open so the change can be seen; moving the dock
  // closes it, since the strip would be left where the dock was.
  BorderSurface {
    id: settingsPanel

    property string hoveredColorToken: ""
    onVisibleChanged: if (!visible) hoveredColorToken = ""

    readonly property int contentWidth: Math.max(settingsGrid.implicitWidth, themeControls.visible ? themeControls.implicitWidth : 0)

    visible: window.contentShown && window.settingsMenu
    width: contentWidth + padding * 2
    height: settingsContent.implicitHeight + padding * 2
    x: window.popupX(body, settingsPanel)
    y: window.popupY(body, settingsPanel)
    radius: Style.cornerRadius
    color: Commons.Color.popups.background
    borderSpec: Border.surfaceSpec("popups", "border", Commons.Color.popups.border, Style.normalBorderWidth)
    padding: Style.spacing.lg

    Column {
      id: settingsContent

      x: settingsPanel.contentLeftInset
      y: settingsPanel.contentTopInset
      width: settingsPanel.contentWidth
      spacing: Style.spacing.lg

      // Theme icon controls appear above the default settings so the main
      // buttons stay in place when switching between Original, Theme, and B&W.
      Grid {
        id: themeControls

        visible: window.iconColors === "theme"
        x: window.vertical ? 0 : Math.round((settingsPanel.contentWidth - implicitWidth) / 2)
        columns: window.vertical ? 1 : 3
        columnSpacing: Style.spacing.huge
        rowSpacing: Style.spacing.lg

        Column {
          id: themeColorGroup

          readonly property string shownToken: settingsPanel.hoveredColorToken || window.themeColorToken
          readonly property string titleLabel: Commons.I18n.t("dock.themeColor", "Theme color")
            + (window.currentThemeName ? " (" + window.currentThemeName + ")" : "")

          spacing: Style.spacing.sm

          Text {
            visible: !window.vertical
            leftPadding: Style.spacing.xxs
            textFormat: Text.PlainText
            text: themeColorGroup.titleLabel + " · " + themeColorGroup.shownToken
            color: Commons.Color.muted
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
          }

          Item {
            visible: window.vertical
            width: settingsGrid.implicitWidth
            height: verticalColorTitle.implicitHeight

            Text {
              id: verticalColorTitle
              anchors.left: parent.left
              anchors.right: verticalColorToken.left
              anchors.rightMargin: Style.spacing.sm
              leftPadding: Style.spacing.xxs
              textFormat: Text.PlainText
              text: themeColorGroup.titleLabel
              color: Commons.Color.muted
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              elide: Text.ElideRight
            }

            Text {
              id: verticalColorToken
              anchors.right: parent.right
              textFormat: Text.PlainText
              text: themeColorGroup.shownToken
              color: Commons.Color.popups.text
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
            }
          }

          Grid {
            id: swatchGrid
            columns: window.vertical ? 5 : 10
            columnSpacing: Style.spacing.sm
            rowSpacing: Style.spacing.sm

            Repeater {
              model: window.themePalette

              delegate: Row {
                id: swatchRow

                required property int index
                required property var modelData
                readonly property bool selected: modelData.key === window.themeColorToken
                readonly property bool showDivider: index === 2

                spacing: Style.spacing.sm

                Rectangle {
                  visible: swatchRow.showDivider && !window.vertical
                  anchors.verticalCenter: parent.verticalCenter
                  width: 1
                  height: Style.space(14)
                  color: Commons.Color.popups.text
                  opacity: 0.2
                }

                Item {
                  id: swatchItem

                  readonly property int ringSize: Style.space(22)
                  readonly property int dotSize: Style.space(16)

                  width: ringSize
                  height: ringSize

                  Rectangle {
                    anchors.fill: parent
                    radius: width / 2
                    color: "transparent"
                    border.width: swatchRow.selected ? Math.max(1, Math.round(Style.fontScale * 1.5)) : 0
                    border.color: Commons.Color.popups.text
                    opacity: swatchRow.selected ? 0.9 : 0
                  }

                  Rectangle {
                    anchors.centerIn: parent
                    width: swatchItem.dotSize
                    height: swatchItem.dotSize
                    radius: width / 2
                    color: swatchRow.modelData.color
                    border.width: 1
                    border.color: Qt.rgba(Commons.Color.popups.text.r, Commons.Color.popups.text.g, Commons.Color.popups.text.b, 0.22)
                    scale: swatchMouse.containsMouse && !swatchRow.selected ? 1.15 : 1

                    Behavior on scale { NumberAnimation { duration: Style.duration(100); easing.type: Easing.OutCubic } }
                  }

                  MouseArea {
                    id: swatchMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onEntered: settingsPanel.hoveredColorToken = swatchRow.modelData.key
                    onExited: if (settingsPanel.hoveredColorToken === swatchRow.modelData.key) settingsPanel.hoveredColorToken = ""
                    onClicked: if (window.dock) window.dock.setThemeColor(swatchRow.modelData.key)
                  }
                }
              }
            }
          }
        }

        ThemeSlider {
          title: Commons.I18n.t("dock.themeBrightness", "Brightness")
          trackWidth: window.vertical ? settingsGrid.implicitWidth : Style.space(132)
          value: window.themeBrightness
          fillColor: window.activeThemeColor
          onPreviewed: function(pct) { if (window.dock) window.dock.previewThemeBrightness(pct) }
          onCommitted: function(pct) { if (window.dock) window.dock.setThemeBrightness(pct) }
          onCanceled: if (window.dock) window.dock.cancelThemeBrightnessPreview()
        }

        ThemeSlider {
          title: Commons.I18n.t("dock.themeContrast", "Contrast")
          trackWidth: window.vertical ? settingsGrid.implicitWidth : Style.space(132)
          value: window.themeContrast
          fillColor: window.activeThemeColor
          onPreviewed: function(pct) { if (window.dock) window.dock.previewThemeContrast(pct) }
          onCommitted: function(pct) { if (window.dock) window.dock.setThemeContrast(pct) }
          onCanceled: if (window.dock) window.dock.cancelThemeContrastPreview()
        }
      }

      Rectangle {
        visible: window.iconColors === "theme"
        width: settingsPanel.contentWidth
        height: 1
        color: Commons.Color.popups.text
        opacity: 0.12
      }

      Grid {
        id: settingsGrid

        x: window.vertical ? 0 : Math.round((settingsPanel.contentWidth - implicitWidth) / 2)
        columns: window.vertical ? 1 : 5
        columnSpacing: Style.spacing.huge
        rowSpacing: Style.spacing.lg

        SettingGroup {
          title: Commons.I18n.t("dock.position", "Position")
          options: [
            { value: "top", label: Commons.I18n.t("dock.positionTop", "Top") },
            { value: "bottom", label: Commons.I18n.t("dock.positionBottom", "Bottom") },
            { value: "left", label: Commons.I18n.t("dock.positionLeft", "Left") },
            { value: "right", label: Commons.I18n.t("dock.positionRight", "Right") }
          ]
          value: window.position
          onPicked: function(value) {
            Util.execDetached("omarchy-dock position " + value)
            window.closeMenu()
          }
        }

        SettingGroup {
          readonly property bool on: !!window.dock && window.dock.visibility !== "always"
          title: Commons.I18n.t("dock.autoHide", "Auto-hide")
          options: [
            { value: "on", label: Commons.I18n.t("dock.on", "On") },
            { value: "off", label: Commons.I18n.t("dock.off", "Off") }
          ]
          value: on ? "on" : "off"
          onPicked: function(value) { Util.execDetached("omarchy-dock visibility " + (value === "on" ? "first-app" : "always")) }
        }

        SettingGroup {
          title: Commons.I18n.t("dock.background", "Background")
          options: [
            { value: "none", label: Commons.I18n.t("dock.backgroundNoneShort", "None") },
            { value: "glassy", label: Commons.I18n.t("dock.backgroundGlassyShort", "Glassy") },
            { value: "opaque", label: Commons.I18n.t("dock.backgroundOpaqueShort", "Opaque") }
          ]
          value: window.background
          onPicked: function(value) { window.dock.setBackground(value) }
        }

        SettingGroup {
          title: Commons.I18n.t("dock.iconColors", "Icons")
          options: [
            { value: "original", label: Commons.I18n.t("dock.iconsOriginalShort", "Original") },
            { value: "theme", label: Commons.I18n.t("dock.iconsThemeShort", "Theme") },
            { value: "mono", label: Commons.I18n.t("dock.iconsMonoShort", "B&W") }
          ]
          value: window.iconColors
          onPicked: function(value) { window.dock.setIconColors(value) }
        }

        SettingGroup {
          title: Commons.I18n.t("dock.indicators", "Indicators")
          options: [
            { value: "off", label: Commons.I18n.t("dock.off", "Off") },
            { value: "dot", label: Commons.I18n.t("dock.indicatorsDotShort", "Dot") },
            { value: "number", label: Commons.I18n.t("dock.indicatorsNumberShort", "Number") }
          ]
          value: window.indicators
          onPicked: function(value) { window.dock.setIndicators(value) }
        }
      }
    }
  }

  component ThemeSlider: Column {
    id: sliderGroup

    property string title: ""
    property int trackWidth: Style.space(116)
    property real value: 0.5
    property color fillColor: Commons.Color.accent
    signal previewed(int percent)
    signal committed(int percent)
    signal canceled()

    spacing: Style.spacing.sm

    Item {
      width: sliderGroup.trackWidth
      height: sliderTitle.implicitHeight

      Text {
        id: sliderTitle
        leftPadding: Style.spacing.xxs
        textFormat: Text.PlainText
        text: sliderGroup.title
        color: Commons.Color.muted
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
      }

      Text {
        anchors.right: parent.right
        textFormat: Text.PlainText
        text: Math.round(sliderGroup.value * 100) + "%"
        color: Commons.Color.popups.text
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
      }
    }

    Item {
      id: sliderTrackArea

      readonly property int knobSize: Style.space(14)
      readonly property real ratio: Math.max(0, Math.min(1, sliderGroup.value))

      width: sliderGroup.trackWidth
      height: Style.space(22)

      function percentAt(xPos) {
        var usable = Math.max(1, width - knobSize)
        var clamped = Math.max(0, Math.min(usable, xPos - knobSize / 2))
        return Math.round((clamped / usable) * 100)
      }

      Rectangle {
        anchors.verticalCenter: parent.verticalCenter
        x: sliderTrackArea.knobSize / 2
        width: parent.width - sliderTrackArea.knobSize
        height: Style.space(4)
        radius: height / 2
        color: Qt.rgba(Commons.Color.popups.text.r, Commons.Color.popups.text.g, Commons.Color.popups.text.b, 0.18)

        // Subtle center mark at the neutral 50% default.
        Rectangle {
          anchors.centerIn: parent
          width: 1
          height: Style.space(8)
          color: Commons.Color.popups.text
          opacity: 0.3
        }

        Rectangle {
          width: Math.round(parent.width * sliderTrackArea.ratio)
          height: parent.height
          radius: parent.radius
          color: sliderGroup.fillColor
        }
      }

      Rectangle {
        anchors.verticalCenter: parent.verticalCenter
        x: Math.round((sliderTrackArea.width - sliderTrackArea.knobSize) * sliderTrackArea.ratio)
        width: sliderTrackArea.knobSize
        height: sliderTrackArea.knobSize
        radius: width / 2
        color: Commons.Color.popups.text
        border.width: Math.max(1, Math.round(Style.fontScale))
        border.color: Commons.Color.popups.background
        scale: sliderMouse.pressed ? 1.15 : (sliderMouse.containsMouse ? 1.08 : 1)

        Behavior on scale { NumberAnimation { duration: Style.duration(90); easing.type: Easing.OutCubic } }
      }

      MouseArea {
        id: sliderMouse
        anchors.fill: parent
        hoverEnabled: true
        preventStealing: true
        cursorShape: Qt.PointingHandCursor
        onPressed: function(event) { sliderGroup.previewed(sliderTrackArea.percentAt(event.x)) }
        onPositionChanged: function(event) { if (pressed) sliderGroup.previewed(sliderTrackArea.percentAt(event.x)) }
        onReleased: function(event) { sliderGroup.committed(sliderTrackArea.percentAt(event.x)) }
        onCanceled: sliderGroup.canceled()
      }
    }
  }

  component SettingGroup: Column {
    id: group

    property string title: ""
    property var options: []
    property string value: ""
    signal picked(string value)

    spacing: Style.spacing.sm

    Text {
      leftPadding: Style.spacing.xxs
      textFormat: Text.PlainText
      text: group.title
      color: Commons.Color.muted
      font.family: Style.font.family
      font.pixelSize: Style.font.caption
    }

    ButtonGroup {
      options: group.options
      value: group.value
      focusable: false
      foreground: Commons.Color.popups.text
      background: Commons.Color.popups.background
      onChanged: function(value) { group.picked(value) }
    }
  }

  component MenuRow: Rectangle {
    id: row

    property string text: ""
    property bool checked: false
    signal triggered()

    width: parent ? parent.width : 0
    height: visible ? Style.spacing.popupRowHeight : 0
    radius: Style.cornerRadius
    color: rowMouse.containsMouse ? Style.hoverFill : "transparent"

    Text {
      anchors.verticalCenter: parent.verticalCenter
      anchors.left: parent.left
      anchors.leftMargin: Style.spacing.controlPaddingX
      textFormat: Text.PlainText
      text: row.text
      color: Commons.Color.popups.text
      font.family: Style.font.family
      font.pixelSize: Style.font.body
    }

    Text {
      visible: row.checked
      anchors.verticalCenter: parent.verticalCenter
      anchors.right: parent.right
      anchors.rightMargin: Style.spacing.controlPaddingX
      textFormat: Text.PlainText
      text: "✓"
      color: Commons.Color.accent
      font.family: Style.font.family
      font.pixelSize: Style.font.body
    }

    MouseArea {
      id: rowMouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: {
        row.triggered()
        window.closeMenu()
      }
    }
  }
}
