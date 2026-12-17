import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import "DockModel.js" as DockModel

// Tiling Dock: the Omarchy app dock on every workspace, tiled or floating.
// Pinned apps come first in pin order, running apps follow after a separator,
// and a grid of every app is one click away.
Item {
  id: root

  property var shell: null
  property var manifest: null

  readonly property var appLibrary: shell ? shell.appLibrary : null
  // A cloned plugin gets a scoped shell without shellConfig/defaultsConfig, so
  // the dock settings are read straight from shell.json.
  property var userShellConfig: ({})
  property var defaultShellConfig: ({})
  readonly property var dockConfig: shell && shell.shellConfig && shell.shellConfig.dock ? shell.shellConfig.dock
    : (userShellConfig && userShellConfig.dock ? userShellConfig.dock : ({}))
  readonly property var defaultDockConfig: shell && shell.defaultsConfig && shell.defaultsConfig.dock ? shell.defaultsConfig.dock
    : (defaultShellConfig && defaultShellConfig.dock ? defaultShellConfig.dock : ({}))

  function parseJson(text) {
    try { var value = JSON.parse(text); return value && typeof value === "object" ? value : ({}) } catch (e) { return ({}) }
  }

  FileView {
    path: Quickshell.env("HOME") + "/.config/omarchy/shell.json"
    watchChanges: true
    onFileChanged: reload()
    onLoaded: {
      root.userShellConfig = root.parseJson(text())
      root.configReady = true
    }
    onLoadFailed: root.configReady = true
  }

  FileView {
    path: (Quickshell.env("OMARCHY_PATH") || "/usr/share/omarchy") + "/config/omarchy/shell.json"
    onLoaded: root.defaultShellConfig = root.parseJson(text())
  }
  readonly property string position: DockModel.normalizePosition(dockConfig.position)
  readonly property bool vertical: DockModel.isVertical(position)
  // When the dock is out, as Omarchy 4.6 saves it: always, until the workspace
  // has a window (first-app), only while the pointer is at its edge (hidden),
  // or never (off). A config from before 4.6 said autohide instead.
  readonly property string visibility: {
    var value = String(dockConfig.visibility || "").trim().toLowerCase()
    if (["always", "first-app", "hidden", "off"].indexOf(value) >= 0) return value
    return dockConfig.autohide === true ? "first-app" : "always"
  }

  // The panel behind the icons: none, glassy or opaque. Glassy needs a Hyprland
  // blur rule, which dock-background keeps in step with the setting, so one set
  // by editing shell.json gets its blur too.
  readonly property string background: dockConfig.background === "glassy" || dockConfig.background === "opaque"
    ? dockConfig.background : "none"
  // How much of the glassy panel's color shows, 0 to 100: lower is more
  // see-through. Anything else falls back to 40.
  readonly property real glassOpacity: {
    var value = Number(dockConfig.glassOpacity)
    if (dockConfig.glassOpacity === undefined || dockConfig.glassOpacity === null || isNaN(value)) return 0.4
    return Math.max(0, Math.min(100, value)) / 100
  }
  // How the app icons are colored: original, theme (tinted with a color from
  // the active theme's palette) or mono (black and white).
  readonly property string iconColors: dockConfig.iconColors === "theme" || dockConfig.iconColors === "mono"
    ? dockConfig.iconColors : "original"
  // Running app indicators along the dock edge: off, dot (default) or number
  // (workspace numbers in place of the dot, morphing to a pill when focused).
  property string pendingIndicators: ""
  readonly property string indicators: {
    var candidate = root.pendingIndicators || dockConfig.indicators
    return candidate === "off" || candidate === "number" ? candidate : "dot"
  }

  readonly property string stateDir: Quickshell.env("XDG_STATE_HOME") || (Quickshell.env("HOME") + "/.local/state")
  readonly property var paletteTokenOrder: ["accent", "foreground", "red", "orange", "yellow", "green", "cyan", "blue", "magenta"]
  property string currentThemeName: ""
  property var parsedThemeColors: ({})

  function parseColorsToml(text) {
    var colors = {}
    var lines = String(text || "").split(/\r?\n/)
    for (var i = 0; i < lines.length; i++) {
      var line = lines[i].trim()
      if (!line || line.charAt(0) === "#") continue
      var match = /^([a-zA-Z0-9_]+)\s*=\s*"(#[0-9a-fA-F]{6,8})"/.exec(line)
      if (match) colors[match[1]] = match[2]
    }
    return colors
  }

  FileView {
    id: themeNameFile
    path: root.stateDir + "/omarchy/current/theme.name"
    watchChanges: true
    onFileChanged: reload()
    onLoaded: root.currentThemeName = text().trim()
    onLoadFailed: root.currentThemeName = ""
  }

  FileView {
    id: themeColorsFile
    path: root.stateDir + "/omarchy/current/theme/colors.toml"
    watchChanges: true
    onFileChanged: reload()
    onLoaded: root.parsedThemeColors = root.parseColorsToml(text())
    onLoadFailed: root.parsedThemeColors = ({})
  }

  FileView {
    id: themeGenFile
    path: root.stateDir + "/omarchy/current/theme.generation"
    watchChanges: true
    onFileChanged: {
      reload()
      themeNameFile.reload()
      themeColorsFile.reload()
    }
  }

  // Also reload when shell theme colors change, in case the theme directory
  // was swapped atomically.
  Connections {
    target: Commons.Color
    function onAccentChanged() { themeNameFile.reload(); themeColorsFile.reload() }
    function onForegroundChanged() { themeNameFile.reload(); themeColorsFile.reload() }
    function onBackgroundChanged() { themeNameFile.reload(); themeColorsFile.reload() }
  }

  // Optimistic local state so clicking a swatch or dragging sliders
  // updates the dock immediately before shell.json reloads from disk.
  property string pendingThemeColor: ""
  property real pendingThemeBrightness: -1
  property real pendingThemeContrast: -1
  onCurrentThemeNameChanged: {
    pendingThemeColor = ""
    pendingThemeBrightness = -1
    pendingThemeContrast = -1
  }

  readonly property var currentThemeEntry: {
    var icons = dockConfig.themeIcons
    if (icons && typeof icons === "object" && root.currentThemeName && icons[root.currentThemeName] && typeof icons[root.currentThemeName] === "object") {
      return icons[root.currentThemeName]
    }
    return null
  }

  readonly property var themePalette: {
    var parsed = root.parsedThemeColors || ({})
    var out = [
      { key: "accent", color: String(Commons.Color.accent), group: "semantic" },
      { key: "foreground", color: String(Commons.Color.foreground), group: "semantic" }
    ]
    var chromatic = ["red", "orange", "yellow", "green", "cyan", "blue", "magenta"]
    for (var i = 0; i < chromatic.length; i++) {
      var key = chromatic[i]
      if (parsed[key]) out.push({ key: key, color: parsed[key], group: "palette" })
    }
    return out
  }

  readonly property string themeColorToken: {
    if (root.pendingThemeColor) return root.pendingThemeColor
    var entry = root.currentThemeEntry
    var legacyPerTheme = dockConfig.themeColors
    var candidate = ""
    if (entry && entry.color) {
      candidate = String(entry.color).trim().toLowerCase()
    } else if (legacyPerTheme && typeof legacyPerTheme === "object" && root.currentThemeName && legacyPerTheme[root.currentThemeName]) {
      candidate = String(legacyPerTheme[root.currentThemeName]).trim().toLowerCase()
    } else if (dockConfig.themeColor) {
      candidate = String(dockConfig.themeColor).trim().toLowerCase()
    }
    return root.paletteTokenOrder.indexOf(candidate) >= 0 ? candidate : "accent"
  }

  readonly property color activeThemeColor: {
    var token = root.themeColorToken
    if (token === "accent") return Commons.Color.accent
    if (token === "foreground") return Commons.Color.foreground
    var parsed = root.parsedThemeColors || ({})
    if (parsed[token]) return parsed[token]
    return Commons.Color.accent
  }

  // Icon brightness in theme mode, 0 to 100 (saved per theme, default 50).
  readonly property real themeBrightness: {
    if (root.pendingThemeBrightness >= 0) return root.pendingThemeBrightness
    var entry = root.currentThemeEntry
    var raw = entry && entry.brightness !== undefined && entry.brightness !== null
      ? entry.brightness : dockConfig.themeBrightness
    var value = Number(raw)
    if (raw === undefined || raw === null || isNaN(value)) return 0.5
    return Math.max(0, Math.min(100, value)) / 100
  }
  // Icon contrast in theme mode, 0 to 100 (saved per theme, default 50).
  readonly property real themeContrast: {
    if (root.pendingThemeContrast >= 0) return root.pendingThemeContrast
    var entry = root.currentThemeEntry
    var raw = entry && entry.contrast !== undefined && entry.contrast !== null
      ? entry.contrast : dockConfig.themeContrast
    var value = Number(raw)
    if (raw === undefined || raw === null || isNaN(value)) return 0.5
    return Math.max(0, Math.min(100, value)) / 100
  }
  readonly property string iconsScript: decodeURIComponent(Qt.resolvedUrl("dock-icons").toString().replace(/^file:\/\//, ""))

  function setIconColors(value) {
    Util.execDetached("bash " + Util.shellQuote(root.iconsScript) + " " + Util.shellQuote(value))
  }

  function setThemeColor(token) {
    if (root.paletteTokenOrder.indexOf(token) < 0) return
    root.pendingThemeColor = token
    Util.execDetached("bash " + Util.shellQuote(root.iconsScript) + " color " + Util.shellQuote(token))
  }

  function previewThemeBrightness(percent) {
    root.pendingThemeBrightness = Math.max(0, Math.min(100, Math.round(percent))) / 100
  }

  function cancelThemeBrightnessPreview() {
    root.pendingThemeBrightness = -1
  }

  function setThemeBrightness(percent) {
    var clamped = Math.max(0, Math.min(100, Math.round(percent)))
    root.pendingThemeBrightness = clamped / 100
    Util.execDetached("bash " + Util.shellQuote(root.iconsScript) + " brightness " + String(clamped))
  }

  function previewThemeContrast(percent) {
    root.pendingThemeContrast = Math.max(0, Math.min(100, Math.round(percent))) / 100
  }

  function cancelThemeContrastPreview() {
    root.pendingThemeContrast = -1
  }

  function setThemeContrast(percent) {
    var clamped = Math.max(0, Math.min(100, Math.round(percent)))
    root.pendingThemeContrast = clamped / 100
    Util.execDetached("bash " + Util.shellQuote(root.iconsScript) + " contrast " + String(clamped))
  }

  readonly property string indicatorsScript: decodeURIComponent(Qt.resolvedUrl("dock-indicators").toString().replace(/^file:\/\//, ""))

  function setIndicators(value) {
    if (["off", "dot", "number"].indexOf(value) < 0) return
    root.pendingIndicators = value
    Util.execDetached("bash " + Util.shellQuote(root.indicatorsScript) + " " + Util.shellQuote(value))
  }

  readonly property string backgroundScript:decodeURIComponent(Qt.resolvedUrl("dock-background").toString().replace(/^file:\/\//, ""))
  // Until shell.json is read the setting reads as none, and syncing then would
  // drop a glassy dock's blur for a moment.
  property bool configReady: !!(shell && shell.shellConfig)
  property string syncedBackground: ""

  function setBackground(value) {
    Util.execDetached("bash " + Util.shellQuote(root.backgroundScript) + " " + Util.shellQuote(value))
  }

  function syncBackground() {
    if (!root.configReady || root.background === root.syncedBackground) return
    root.syncedBackground = root.background
    Util.execDetached("bash " + Util.shellQuote(root.backgroundScript) + " sync")
  }

  onBackgroundChanged: syncBackground()
  onConfigReadyChanged: syncBackground()

  // The dock's order for the session, as desktop ids, set when the user moves
  // an app: a drag moves it, and keeping it in the dock puts it at the end. An
  // app the order does not know yet goes at the end. Pins are saved in this
  // order.
  property var order: []

  // A reorder shows at once rather than when the saved config comes back.
  property var pendingPins: null
  onDockConfigChanged: {
    pendingPins = null
    pendingThemeColor = ""
    pendingThemeBrightness = -1
    pendingThemeContrast = -1
    pendingIndicators = ""
  }

  // Entries that can claim a terminal app's window: those run in a terminal,
  // and those that hand the terminal an app id of their own.
  readonly property var terminalEntries: {
    var values = DesktopEntries.applications.values
    var out = []
    for (var i = 0; i < values.length; i++) {
      var entry = values[i]
      if (entry.runInTerminal || String(entry.execString || "").indexOf("--app-id=") >= 0)
        out.push({ id: entry.id, execString: entry.execString, command: entry.command, runInTerminal: entry.runInTerminal })
    }
    return out
  }

  // Visible entries indexed by StartupWMClass (lowercased). Some apps ship a
  // hidden (NoDisplay=true) URI-handler desktop file named after their WMClass
  // alongside the real launcher entry; heuristicLookup hits the hidden file
  // first, so we prefer the visible entry that claims the same StartupWMClass.
  readonly property var entriesByStartupClass: {
    var values = DesktopEntries.applications.values
    var map = {}
    for (var i = 0; i < values.length; i++) {
      var entry = values[i]
      if (!entry || entry.noDisplay) continue
      var cls = String(entry.startupClass || "").trim().toLowerCase()
      if (cls && !map[cls]) map[cls] = entry
    }
    return map
  }

  function entryForAppId(appId) {
    var entry = DesktopEntries.heuristicLookup(appId)
    if (entry && !entry.noDisplay) return entry
    var cls = String(appId || "").trim().toLowerCase()
    if (cls && root.entriesByStartupClass[cls]) return root.entriesByStartupClass[cls]
    var id = DockModel.claimingEntryId(appId, root.terminalEntries)
    if (id) return DesktopEntries.byId(id)
    return entry
  }

  // A pinned app that is not installed has nothing to launch, so it is left
  // out until it is. Windows are matched to the desktop entry that claims them.
  readonly property var items: {
    var appsRevision = DesktopEntries.applications.values.length
    var pinned = (root.pendingPins || DockModel.pinnedIds(dockConfig, defaultDockConfig)).filter(function(id) {
      return !!DesktopEntries.byId(id)
    })

    var windows = []
    var toplevels = Hyprland.toplevels.values
    for (var i = 0; i < toplevels.length; i++) {
      var toplevel = toplevels[i].wayland
      if (!toplevel || !toplevel.appId || toplevel.parent) continue
      var entry = root.entryForAppId(toplevel.appId)
      var workspace = toplevels[i].workspace
      windows.push({
        key: entry ? entry.id : toplevel.appId,
        hasEntry: !!entry && !entry.noDisplay,
        workspaceId: workspace ? workspace.id : -1,
        minimized: !!workspace && DockModel.isMinimizedWorkspace(workspace.name),
        address: toplevels[i].address,
        toplevel: toplevel
      })
    }

    // macOS-style: pinned apps always first, in pin order; apps that are only
    // running follow after a separator, in the order the session gave them.
    var ordered = DockModel.orderItems(DockModel.buildItems(pinned, windows), root.order)
    var running = ordered.filter(function(item) { return !item.pinned })
    var pinnedItems = pinned.map(function(id) {
      for (var k = 0; k < ordered.length; k++) if (ordered[k].key === id) return ordered[k]
      return null
    }).filter(function(item) { return !!item })
    return pinnedItems.concat(running)
  }

  // How many slots the pinned apps take; the separator goes after them.
  readonly property int pinnedCount: {
    var count = 0
    for (var i = 0; i < root.items.length; i++) if (root.items[i].pinned) count++
    return count
  }

  readonly property var itemsByKey: {
    var byKey = {}
    for (var i = 0; i < root.items.length; i++) byKey[root.items[i].key] = root.items[i]
    return byKey
  }

  function itemFor(key) {
    return root.itemsByKey[key] || null
  }

  // The dock's slots follow this model rather than the items list itself, so
  // a slot survives a window opening or closing instead of being rebuilt
  // under the pointer, and a reorder moves slots rather than replacing them.
  property alias itemModel: itemModel

  ListModel { id: itemModel }

  onItemsChanged: syncItemModel()

  function shownKeys() {
    return root.items.map(function(item) { return item.key })
  }

  function syncItemModel() {
    var keys = root.items.map(function(item) { return item.key })
    for (var i = 0; i < keys.length; i++) {
      if (i < itemModel.count && itemModel.get(i).key === keys[i]) continue
      var found = -1
      for (var j = i + 1; j < itemModel.count; j++) {
        if (itemModel.get(j).key === keys[i]) { found = j; break }
      }
      if (found >= 0) itemModel.move(found, i, 1)
      else itemModel.insert(i, { key: keys[i] })
    }
    if (itemModel.count > keys.length) itemModel.remove(keys.length, itemModel.count - keys.length)
    root.settleLaunches()
  }

  // An app launched from the dock pulses its dot until a new window of it
  // shows up, or for ten seconds if none does.
  property var launches: ({})
  readonly property int launchTimeout: 10000

  function isLaunching(key) {
    return root.launches[key] !== undefined
  }

  function settleLaunches() {
    var next = {}
    var changed = false
    var now = Date.now()
    for (var key in root.launches) {
      var launch = root.launches[key]
      var item = root.itemsByKey[key]
      var windows = item ? item.windows.length : 0
      if (windows > launch.windows || now - launch.at > root.launchTimeout) changed = true
      else next[key] = launch
    }
    if (changed) root.launches = next
  }

  Timer {
    interval: 1000
    repeat: true
    running: Object.keys(root.launches).length > 0
    onTriggered: root.settleLaunches()
  }

  function entryFor(item) {
    return item ? DesktopEntries.byId(item.key) : null
  }

  function iconFor(item) {
    var entry = entryFor(item)
    var icon = entry && entry.icon ? entry.icon : (item ? item.key : "")
    return root.appLibrary ? root.appLibrary.iconSource(icon) : Quickshell.iconPath(icon, true)
  }

  function launch(item) {
    var entry = entryFor(item)
    if (!entry) return
    var next = Object.assign({}, root.launches)
    next[item.key] = { at: Date.now(), windows: item.windows.length }
    root.launches = next
    root.launchEntry(entry)
  }

  function launchEntry(entry) {
    if (entry && root.appLibrary) root.appLibrary.launch(entry.id, entry.name)
  }

  function activate(item) {
    if (!item) return
    if (item.windows.length === 0) {
      root.launch(item)
      return
    }
    var monitor = Hyprland.focusedMonitor
    var workspaceId = monitor && monitor.activeWorkspace ? monitor.activeWorkspace.id : -1
    var index = DockModel.pickWindow(item.windows.map(function(window) {
      return { workspaceId: window.workspaceId, minimized: window.minimized, activated: window.toplevel.activated }
    }), workspaceId)
    root.bringForward(item.windows[index])
  }

  // A window the dock brings forward lands on top of the others, focused; a
  // minimized one first comes back to the workspace in front of the user.
  function bringForward(window) {
    var address = String(window.address || "")
    if (!address) {
      window.toplevel.activate()
      return
    }
    if (address.indexOf("0x") !== 0) address = "0x" + address
    var target = "window = \"address:" + address + "\""
    var steps = []
    var after = []
    if (window.minimized) {
      var monitor = Hyprland.focusedMonitor
      var workspace = monitor && monitor.activeWorkspace ? monitor.activeWorkspace.id : -1
      if (!(workspace >= 1)) return
      // A restored window is simply there again, without animating in.
      steps.push("hl.dsp.window.set_prop({ prop = \"no_anim\", value = \"1\", " + target + " })")
      steps.push("hl.dsp.window.move({ workspace = \"" + workspace + "\", " + target + " })")
      after.push("hl.dsp.window.set_prop({ prop = \"no_anim\", value = \"unset\", " + target + " })")
    }
    steps.push("hl.dsp.focus({ " + target + " })")
    steps.push("hl.dsp.window.alter_zorder({ mode = \"top\", " + target + " })")
    var dispatch = function(step) { return "hyprctl dispatch " + Util.shellQuote(step) }
    var command = steps.map(dispatch).join(" && ")
    if (after.length > 0) command += "; sleep 0.4; " + after.map(dispatch).join("; ")
    Util.execDetached(command)
  }

  function quit(item) {
    if (!item) return
    var windows = item.windows.slice()
    for (var i = 0; i < windows.length; i++) windows[i].toplevel.close()
  }

  function openApps() {
    appGrid.open()
  }

  readonly property var pinnedKeys: root.pendingPins || DockModel.pinnedIds(root.dockConfig, root.defaultDockConfig)

  function isPinned(key) {
    return root.pinnedKeys.indexOf(key) >= 0
  }

  // Moves an app to a slot in the dock's order, pinning it there; the pins are
  // saved in the new order. The index counts the slots once the app has left
  // its own.
  function placeAt(key, index) {
    if (!key) return
    root.order = DockModel.orderWithKeyAt(root.shownKeys(), key, index)
    var pinned = {}
    root.pinnedKeys.forEach(function(other) { pinned[other] = true })
    pinned[key] = true
    root.savePins(DockModel.pinsInOrder(root.order, pinned, root.pinnedKeys))
  }

  // A reorder shows at once; the saved config catches up after.
  function savePins(pins) {
    root.pendingPins = pins
    Util.execDetached("omarchy-dock pinned " + pins.map(function(id) { return Util.shellQuote(id) }).join(" "))
  }

  function moveItem(fromIndex, toIndex) {
    if (fromIndex !== toIndex) root.placeAt(root.shownKeys()[fromIndex], toIndex)
  }

  // An app dropped before the slot at index, counted as the slots stand.
  function pinAt(key, index) {
    var from = root.shownKeys().indexOf(key)
    root.placeAt(key, from >= 0 && from < index ? index - 1 : index)
  }

  // Keeping an app in the dock puts it at the end; taking one out leaves it in
  // its slot while it still runs.
  function setPinned(key, pinned) {
    if (!key) return
    if (pinned) {
      root.placeAt(key, root.shownKeys().length)
    } else {
      root.pendingPins = root.pinnedKeys.filter(function(other) { return other !== key })
      Util.execDetached("omarchy-dock unpin " + Util.shellQuote(key))
    }
  }

  // Each workspace's layout is read once and cached. It only changes through
  // the layout commands, which ask the dock to refresh, or a config reload.
  property var modes: ({})
  property var pendingModes: []
  property int modeGeneration: 0
  property int modeProcWorkspace: -1
  property int modeProcGeneration: 0

  function isFloating(workspaceId) {
    return root.modes[workspaceId] === "floating"
  }

  function readMode(workspaceId) {
    if (!(workspaceId >= 1) || root.modes[workspaceId] !== undefined) return
    if (root.pendingModes.indexOf(workspaceId) === -1) root.pendingModes.push(workspaceId)
    root.readNextMode()
  }

  function readNextMode() {
    if (modeProc.running || root.pendingModes.length === 0) return
    root.modeProcWorkspace = root.pendingModes.shift()
    root.modeProcGeneration = root.modeGeneration
    modeProc.command = ["omarchy-hyprland-workspace-layout-current", String(root.modeProcWorkspace)]
    modeProc.running = true
  }

  function refresh() {
    root.modes = ({})
    root.pendingModes = []
    root.modeGeneration++
    var monitors = Hyprland.monitors.values
    for (var i = 0; i < monitors.length; i++) {
      if (monitors[i].activeWorkspace) root.readMode(monitors[i].activeWorkspace.id)
    }
    // Read the rest ahead of time, so the dock shows or hides the moment the
    // user switches to one.
    var workspaces = Hyprland.workspaces.values
    for (var j = 0; j < workspaces.length; j++) root.readMode(workspaces[j].id)
  }

  Component.onCompleted: {
    refresh()
    syncItemModel()
    syncBackground()
  }

  Process {
    id: modeProc
    stdout: StdioCollector {
      onStreamFinished: {
        var mode = text.trim()
        // A read that started before a refresh may predate the change.
        if (!mode || root.modeProcGeneration !== root.modeGeneration) return
        var next = Object.assign({}, root.modes)
        next[root.modeProcWorkspace] = mode
        root.modes = next
      }
    }
    // Deferred: the process still reports running while it signals exit.
    onExited: Qt.callLater(root.readNextMode)
  }

  Connections {
    target: Hyprland
    function onRawEvent(event) {
      var name = event ? String(event.name) : ""
      if (name === "configreloaded") root.refresh()
      // Hyprland's window and workspace lists do not follow fullscreen on
      // their own.
      else if (name === "fullscreen") {
        Hyprland.refreshWorkspaces()
        Hyprland.refreshToplevels()
      }
    }
  }

  ShellIpc {
    target: "omarchy.dock"

    // The layout commands call this after changing a workspace's mode.
    function refresh(): void { root.refresh() }
    function apps(): void { appGrid.toggle() }
  }

  // An app dragged out of the app grid: the grid holds the pointer and
  // reports where it is, and the dock on that screen shows where it would land.
  function dockOn(screen) {
    var windows = docks.instances
    for (var i = 0; i < windows.length; i++) {
      if (windows[i].screen === screen) return windows[i]
    }
    return null
  }

  function moveExternalDrag(screen, x, y) {
    var windows = docks.instances
    for (var i = 0; i < windows.length; i++) {
      if (windows[i].screen === screen) windows[i].moveExternalDrag(x, y)
      else windows[i].endExternalDrag()
    }
  }

  function dropExternalDrag(screen, x, y, key) {
    var target = root.dockOn(screen)
    if (target) target.dropExternalDrag(x, y, key)
    root.endExternalDrag()
  }

  function endExternalDrag() {
    var windows = docks.instances
    for (var i = 0; i < windows.length; i++) windows[i].endExternalDrag()
  }

  Variants {
    id: docks
    model: Quickshell.screens

    delegate: Component {
      DockWindow {
        required property var modelData

        screen: modelData
        dock: root
      }
    }
  }

  AppGrid {
    id: appGrid
    appLibrary: root.appLibrary
    dock: root
  }
}
