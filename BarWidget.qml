import QtQuick
import QtQml.Models
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons
// `Color` alone can resolve to QtQuick's own Color type instead of the theme,
// so the theme is named through this alias, as the stock shell does.
import qs.Commons as Commons
import qs.Ui
import "LayoutModel.js" as Layout
import "GroupIcons.js" as GroupIcons
import "Attention.js" as Attention

// Hosts other bar widgets behind a chevron, in a strip that opens off the bar.
//
// The strip spans the bar's own screen edge and is as thick as the bar plus
// itself, because Ui/KeyboardPanel positions a widget's panel from the anchor's
// offset within its own window and that window's thickness. A smaller window
// puts every hosted widget's panel against the screen edge.
//
// Widgets in here must also be listed in shell.json's `plugins[]`, or
// PluginRegistry.isEnabled never builds them. absorb() and eject() maintain it.
BarWidget {
  id: root
  moduleName: "kristofferr.groups"

  // Groups is a widget host, so it needs the containing bar's registry and
  // drag coordinator. Recent shells inject a presentation-only facade into
  // ordinary widgets. Resolve the native bar from a first-party slot in the
  // same visual surface; hosted third-party widgets still get scoped APIs.
  function nativeBarIn(item) {
    if (!item) return null
    if (item.firstParty === true && item.activeItem && item.activeItem.bar
        && item.activeItem.bar.moduleSlots) return item.activeItem.bar
    var children = item.children || []
    for (var i = 0; i < children.length; i++) {
      var found = nativeBarIn(children[i])
      if (found) return found
    }
    return null
  }
  // The shell reinjects the scoped API whenever settings change. Retain the
  // resolved host separately so that reinjection cannot unload the drawer's
  // widget registry, destroy its children, and load them all again.
  property var resolvedHost: null
  readonly property var hostBar: bar && bar.moduleSlots ? bar : resolvedHost
  function connectHost() {
    if (!bar) { resolvedHost = null; return }
    if (bar.moduleSlots) { resolvedHost = bar; return }
    if (!barWindow) return
    var host = nativeBarIn(barWindow.contentItem)
    if (host) resolvedHost = host
  }
  onBarChanged: connectHost()
  Timer {
    interval: 200
    repeat: true
    running: root.bar && !root.hostBar && root.barWindow !== null
    onTriggered: root.connectHost()
  }

  // Read `settings` directly, not through the base class's setting(): the host
  // assigns it after construction, and a binding that reaches it through a helper
  // call never re-evaluates when that lands.
  readonly property bool showBorder: !settings || settings.showBorder !== false
  readonly property bool showAlerts: !settings || settings.showAlerts !== false
  readonly property bool isManager: settings && settings.role === "manager"
  readonly property string groupId: settings && settings.groupId ? String(settings.groupId) : ""
  readonly property string groupLabel: settings && settings.label ? String(settings.label) : "Group"
  readonly property string groupIcon: isManager ? "manager" : (settings && settings.icon ? String(settings.icon) : "group")

  readonly property var itemsSetting: settings ? settings.items : null
  readonly property var entries: Layout.normalizeEntries(itemsSetting, moduleName)
  readonly property string trigger: settings && settings.trigger ? String(settings.trigger) : "hover"
  readonly property int animationDuration: settings && settings.duration !== undefined
    ? Math.max(0, Number(settings.duration)) : 0

  readonly property var widgetRegistry: hostBar && hostBar.barWidgetRegistry ? hostBar.barWidgetRegistry.widgets : ({})
  readonly property var pluginRegistry: hostBar && hostBar.shell ? hostBar.shell.pluginRegistry : null

  readonly property var missingIds: {
    var registry = root.pluginRegistry
    var plugins = []
    for (var i = 0; i < root.entries.length; i++) {
      if (!root.customTypeOf(root.entries[i])) plugins.push(root.entries[i])
    }
    return Layout.missingIds(plugins, registry ? registry.installedPlugins : null,
      root.widgetRegistry, root.moduleName, registry ? registry.scanning : false)
  }

  readonly property var shellConfig: hostBar && hostBar.shell ? hostBar.shell.shellConfig : null
  onShellConfigChanged: Qt.callLater(ensureIdentities)

  function ensureIdentities() {
    if (Layout.needsGroupIds(root.shellConfig, root.moduleName))
      mutate(function(config) { Layout.ensureGroupIds(config, root.moduleName) })
  }

  // A transparent bar picks barForeground to contrast with the wallpaper, not
  // with this card, so the card stays on the theme and hosted widgets are
  // repainted to match it.
  readonly property color cardBackground: hostBar ? hostBar.background : Commons.Color.background
  readonly property color hostedForeground: hostBar ? hostBar.themeForeground : Commons.Color.foreground

  // The bar also returns a plugin's own `type` setting. Only these two
  // module types load outside the plugin registry.
  function customTypeOf(entry) {
    if (!hostBar || typeof hostBar.customModuleType !== "function") return ""
    var type = hostBar.customModuleType(entry)
    return type === "command" || type === "qml" ? type : ""
  }

  function customSourceOf(entry) {
    if (!hostBar || typeof hostBar.customModuleSource !== "function") return ""
    return String(hostBar.customModuleSource(entry) || "")
  }

  // A plugin that also ships a service reads plugins[] itself.
  function widgetOnly(id) {
    var installed = root.pluginRegistry ? root.pluginRegistry.installedPlugins : null
    var manifest = installed ? installed[id] : null
    var kinds = manifest ? manifest.kinds : null
    if (!kinds || kinds.length !== 1) return false
    return String(kinds[0]) === "bar-widget"
  }

  readonly property var strandedIds: {
    var config = root.shellConfig
    var plugins = null
    try { plugins = JSON.parse(JSON.stringify(config ? config.plugins : null)) } catch (e) { return [] }
    var hosted = []
    for (var i = 0; i < root.entries.length; i++) {
      if (root.widgetOnly(root.entries[i].id)) hosted.push(root.entries[i].id)
    }
    return Layout.strandedIds(plugins, hosted)
  }

  readonly property var ownSlot: {
    var slots = hostBar && hostBar.moduleSlots ? hostBar.moduleSlots : []
    for (var i = 0; i < slots.length; i++) {
      if (slots[i] && slots[i].activeItem === root) return slots[i]
    }
    return null
  }
  readonly property string region: ownSlot ? String(ownSlot.region || "") : ""
  readonly property bool reversed: region === "right"
  readonly property string barPosition: hostBar ? String(hostBar.position || "top") : "top"

  readonly property var barWindow: root.QsWindow.window
  readonly property real screenAlong: {
    var screen = barWindow ? barWindow.screen : null
    if (!screen) return 0
    return vertical ? screen.height : screen.width
  }
  // The bar's strip on a screen. A camera notch can make it thicker there
  // than barSize, the size the widgets are drawn at.
  function thicknessOn(screen) {
    return hostBar && screen && typeof hostBar.barSizeFor === "function"
      ? hostBar.barSizeFor(screen.name) : barSize
  }
  readonly property real barThickness: thicknessOn(barWindow ? barWindow.screen : null)


  property bool pointerInside: false
  property bool latched: false
  // A panel anchors to the widget that opened it, so hold the strip open or the
  // panel loses its anchor.
  property int openChildCount: 0

  readonly property bool pointerOnDrawer: pointerInside || cardHover.hovered
  readonly property bool hoverHeld: !isManager && trigger === "hover" && !hoverSuppressed && pointerOnDrawer
  // The pointer is over neither while crossing from chevron to strip.
  property bool hoverGrace: false

  // Without this the hover under a closing click reopens it immediately.
  property bool hoverSuppressed: false

  onPointerOnDrawerChanged: if (!pointerOnDrawer) hoverSuppressed = false

  // A release clears drag hover before normal hover is delivered, and the
  // layout may move the trigger in between. Share the crossing grace period
  // across both inputs so the drawer cannot start closing during that handoff.
  readonly property bool hoverOrDrag: hoverHeld || dropHovered || draggingChild || incomingGroup !== null
  onHoverOrDragChanged: {
    if (hoverOrDrag) {
      hoverGrace = true
      hoverGraceTimer.stop()
    } else {
      hoverGraceTimer.restart()
    }
  }

  Timer {
    id: hoverGraceTimer
    interval: 220
    onTriggered: root.hoverGrace = false
  }

  readonly property bool expanded: latched || openChildCount > 0 || dropHovered
    || draggingChild || incomingGroup !== null || hoverHeld || hoverGrace

  property real revealProgress: expanded && entries.length > 0 ? 1 : 0
  Behavior on revealProgress {
    NumberAnimation { duration: root.animationDuration; easing.type: Easing.OutCubic }
  }
  readonly property bool revealed: revealProgress > 0.99

  // A hosted widget that started asking for attention while the drawer was
  // shut, and has not been seen since. See Attention.js.
  readonly property bool attention: showAlerts && !isManager
    && cells.some(function(cell) { return cell && cell.unseen })
  // How long a hosted widget runs before what it shows can count as an alert.
  property int attentionSettle: 2000
  // The fills a badge takes: the bar's lit-icon colour, which themes set as
  // bar.active, and the theme's urgent colour.
  readonly property var alertColors: [String(hostBar ? hostBar.urgent : Commons.Color.bar.active),
    String(Commons.Color.bar.active), String(Commons.Color.urgent)]

  // One bar per monitor: an alert seen on one is seen on all of them.
  function acknowledgeAttention() {
    for (var i = 0; i < cells.length; i++) {
      if (cells[i]) cells[i].acknowledge()
    }
  }

  implicitWidth: chevron.implicitWidth
  implicitHeight: chevron.implicitHeight

  function closeIfNoChildrenOpen() {
    if (openChildCount === 0) close()
  }

  function noteChildOpen(wasOpen, isOpen) {
    if (wasOpen === isOpen) return
    openChildCount = Math.max(0, openChildCount + (isOpen ? 1 : -1))
  }

  // Bar.findPanelWidget only routes `omarchy-shell shell summon/hide/toggle` to a
  // widget that reports all three, so without `opened` those are silent no-ops.
  readonly property bool opened: expanded

  function openSettings() {
    close()
    if (hostBar && hostBar.shell) hostBar.shell.summon(moduleName, JSON.stringify(isManager ? {} : {groupId: root.groupId}))
  }
  function open() { if (isManager) openSettings(); else latched = true }
  function close() {
    latched = false
    hoverSuppressed = pointerOnDrawer
    hoverGrace = false
    hoverGraceTimer.stop()
    for (var i = 0; i < cells.length; i++) {
      var child = cells[i] ? cells[i].childItem : null
      if (child && child.opened && typeof child.close === "function") child.close()
    }
  }

  function groupPeers() {
    return hostBar && typeof hostBar.moduleWidgets === "function"
      ? hostBar.moduleWidgets(moduleName).filter(function(peer) { return peer && !peer.isManager }) : [root]
  }

  function broadcastGroup(method) {
    var peers = groupPeers()
    for (var i = 0; i < peers.length; i++) {
      if (peers[i] && peers[i].groupId === groupId && typeof peers[i][method] === "function")
        peers[i][method]()
    }
  }

  function closeOtherGroups() {
    var peers = groupPeers()
    for (var i = 0; i < peers.length; i++) {
      if (peers[i] && peers[i] !== root && peers[i].groupId !== groupId && peers[i].expanded && !peers[i].draggingChild)
        peers[i].close()
    }
  }
  function toggle() { if (latched) close(); else open() }

  IpcHandler {
    target: root.moduleName + (root.groupId ? "." + root.groupId : "")

    // One bar surface per monitor, so state changes go to every instance. Config
    // writes do not: shell.json is shared and one write is the whole change.
    function open(): void { root.broadcastGroup("open") }
    function close(): void { root.broadcastGroup("close") }
    function toggle(): void { root.broadcastGroup("toggle") }
    function absorb(id: string): void { root.absorb(id, -1) }
    function eject(id: string): void { root.eject(id) }
    function reorder(from: string, to: string): void { root.reorder(Number(from), Number(to)) }

    function status(): string {
      return JSON.stringify({
        childTooltipVisible: childTooltip.visible,
        childTooltipText: childTooltip.visible && root.hostBar ? root.hostBar.tooltipText : "",
        dragging: root.draggingChild,
        dragFeedback: root.draggingChild && root.hostBar ? {
          imageReady: String(root.hostBar.barDragImageUrl) !== "",
          x: root.hostBar.barDragScreenX, y: root.hostBar.barDragScreenY,
          offsetX: root.hostBar.barDragOffsetX, offsetY: root.hostBar.barDragOffsetY,
          extent: root.hostBar.barDragExtent,
          // Where the bar has opened room for the drop, or null off the bar.
          room: root.childDropBar
        } : null,
        groupId: root.groupId,
        label: root.groupLabel,
        trigger: root.trigger,
        hoverHeld: root.hoverHeld,
        latched: root.latched,
        expanded: root.expanded,
        attention: root.attention,
        pointerOnDrawer: root.pointerOnDrawer,
        hoverSuppressed: root.hoverSuppressed,
        openChildren: root.openChildCount,
        items: root.entries.length,
        overflowing: root.overflowing,
        x: root.chevronAlong,
        width: root.implicitWidth,
        cardStart: root.cardAlong,
        children: root.cells.map(function(cell) {
          return cell ? { id: cell.childId, loaded: !!cell.childItem,
            width: cell.width, opened: cell.childOpen,
            shown: cell.shown, lit: cell.lit, unseen: cell.unseen } : null
        })
      })
    }
  }


  readonly property real stripThickness: barSize + cardPadding * 2
  readonly property real cardPadding: Style.space(4)
  readonly property real cardMargin: Style.gapsOut

  readonly property real contentExtent: vertical ? itemsFlow.implicitHeight : itemsFlow.implicitWidth
  readonly property real cardExtent: Math.max(chevronExtent,
    Math.min(contentExtent + cardPadding * 2, Math.max(0, screenAlong - cardMargin * 2)))
  readonly property real chevronExtent: vertical ? chevron.implicitHeight : chevron.implicitWidth
  readonly property real stripExtent: cardExtent - cardPadding * 2

  readonly property real maxScroll: Math.max(0, contentExtent - stripExtent)
  readonly property bool overflowing: maxScroll > 0.5
  property real scrollOffset: 0
  onScrollOffsetChanged: Qt.callLater(refreshDragInsertion)

  function refreshDragInsertion() {
    // A stationary pointer still changes its insertion point as the row scrolls.
    // Let the Row/Column position binding settle before mapping its children.
    if (draggingChild) updateChildDrag(childDragScenePoint)
    else if (incomingGroup) incomingGroup.updateChildDrag(incomingGroup.childDragScenePoint)
    else armInsertion()
  }

  onMaxScrollChanged: scrollOffset = Math.max(0, Math.min(scrollOffset, maxScroll))
  onExpandedChanged: {
    if (!expanded) scrollOffset = 0
    else {
      closeOtherGroups()
      broadcastGroup("acknowledgeAttention")
    }
  }

  function scrollBy(amount) {
    if (!overflowing) return
    scrollOffset = Math.max(0, Math.min(scrollOffset + amount, maxScroll))
  }

  TransformWatcher {
    id: chevronWatcher
    a: root.barWindow ? root.barWindow.contentItem : null
    b: chevron
  }

  // The bar window spans its edge from the corner, so a position in its content
  // space is already a screen position along that axis, which is the space the
  // strip uses too. That is why one number addresses both windows.
  readonly property real chevronAlong: {
    chevronWatcher.transform          // reactive dependency
    if (!chevron || !barWindow) return 0
    var point = chevron.mapToItem(barWindow.contentItem, 0, 0)
    return vertical ? point.y : point.x
  }

  readonly property real cardAlong: {
    var wanted = reversed ? chevronAlong + chevronExtent - cardExtent : chevronAlong
    var limit = Math.max(cardMargin, screenAlong - cardExtent - cardMargin)
    return Math.round(Math.max(cardMargin, Math.min(wanted, limit)))
  }


  property var cells: []

  ListModel { id: drawerModel }
  onEntriesChanged: syncDrawerEntries()

  function syncDrawerEntries() {
    if (!Layout.syncEntries(drawerModel, entries)) return
    // Index signals fire during model moves. Collect the final order after
    // reconciliation, including unchanged delegates which emit no signal.
    var repeater = root.vertical ? columnRepeater : rowRepeater
    var next = []
    for (var i = 0; i < repeater.count; i++) next.push(repeater.itemAt(i))
    cells = next
  }

  function setCell(index, cell) {
    var next = cells.slice()
    while (next.length <= index) next.push(null)
    next[index] = cell
    cells = next
  }

  function clearCell(cell) {
    var next = cells.slice()
    for (var i = 0; i < next.length; i++) {
      if (next[i] === cell) next[i] = null
    }
    cells = next
  }

  // `along` is a screen position on the bar axis, valid in either window.
  function insertionIndexAt(along) {
    for (var i = 0; i < cells.length; i++) {
      var cell = cells[i]
      if (!cell || cell.width <= 0 || cell.height <= 0) continue
      var point = cell.mapToItem(null, 0, 0)
      var start = vertical ? point.y : point.x
      var middle = start + (vertical ? cell.height : cell.width) / 2
      if (along < middle) return i
    }
    return entries.length
  }

  // A widget dragged off the bar. The bar tracks the pointer and draws the
  // ghost; a group reads where the drag is and takes the drop. A group dragged
  // by its own icon is the bar's to reorder.

  readonly property bool dragActive: !isManager && hostBar && hostBar.barDragSource !== null
    && hostBar.barDragSource.moduleName !== moduleName && !anyGroupDragging
  // Without this both monitors' drawers would light up.
  readonly property bool dragInThisWindow: dragActive
    && hostBar.sameWindow(hostBar.barDragWindow, barWindow)
  readonly property point dragPoint: dragInThisWindow
    ? root.mapFromItem(null, hostBar.barDragSceneX, hostBar.barDragSceneY) : Qt.point(-1, -1)
  readonly property bool dropOnChevron: dragInThisWindow
    && dragPoint.x >= 0 && dragPoint.x <= width
    && dragPoint.y >= 0 && dragPoint.y <= height
  readonly property bool dropOnCard: dragInThisWindow && revealProgress > 0.01
    && withinCard(hostBar.barDragSceneX, hostBar.barDragSceneY)
  readonly property bool dropHovered: dropOnChevron || dropOnCard

  // Across the bar axis, anything past the bar's thickness is over the strip.
  function withinCard(sceneX, sceneY) {
    if (!barWindow) return false
    var along = vertical ? sceneY : sceneX
    var across = vertical ? sceneX : sceneY
    var pastBar = barPosition === "top" || barPosition === "left"
      ? across >= barThickness && across <= barThickness + stripThickness
      : across <= 0 && across >= -stripThickness
    return pastBar && along >= cardAlong && along <= cardAlong + cardExtent
  }

  property var armedChoice: null
  property int armedIndex: -1

  onDropHoveredChanged: {
    if (!hostBar) return
    if (dropHovered) {
      armedChoice = dragSourceId() ? choiceForSlot(hostBar.barDragSource) : null
      armInsertion()
      holdNativeDrag()
    } else if (hostBar.barDragSource) {
      armedChoice = null
      armedIndex = -1
      caretIndex = -1
    }
  }
  onDragPointChanged: armInsertion()
  onDropOnCardChanged: armInsertion()

  // Where a drop would go in the strip. Over the chevron it appends. Not once
  // the bar has let go: its drag state unwinds one property at a time, and the
  // drop is still to be read from here.
  function armInsertion() {
    if (!dropHovered || !hostBar || !hostBar.barDragSource) return
    armedIndex = dropOnCard
      ? insertionIndexAt(vertical ? hostBar.barDragSceneY : hostBar.barDragSceneX) : -1
    caretIndex = armedIndex
  }

  function dragSourceId() {
    var source = hostBar ? hostBar.barDragSource : null
    var id = source ? String(source.moduleName || "") : ""
    // Never swallow this drawer, or a second drawer that shares its id.
    if (!id || id === moduleName) return ""
    return id
  }

  // The bar knows nothing of drawers. Over a group it would open room beside
  // the chevron, and past the bar it arms removal, so letting go would move or
  // delete the widget as well as dropping it here. While this group takes the
  // drop, send the room back where the widget came from and disarm the bar.
  // A stray pull does not remove a group that still holds widgets either.
  function holdNativeDrag() {
    var source = hostBar ? hostBar.barDragSource : null
    if (!source) return
    if (!dropHovered && !(source === ownSlot && entries.length > 0)) return
    if (hostBar.barDragRemoveArmed) hostBar.barDragRemoveArmed = false
    if (!dropHovered) return
    if (hostBar.barDragTarget) hostBar.barDragTarget = null
    if (hostBar.barDragRoom && !hostBar.barDragRoom.home) hostBar.moveDragRoom(null)
  }

  function landNativeDrag() {
    if (hostBar && hostBar.barSettle && armedChoice) hostBar.finishBarSettle()
  }

  Connections {
    target: root.hostBar

    function onBarDragRoomChanged() { root.holdNativeDrag() }
    function onBarDragRemoveArmedChanged() { root.holdNativeDrag() }

    // Let go over this group, the ghost would first glide back to where the
    // widget was. Land it at once. Later, since the bar is still starting
    // that glide.
    function onBarSettleChanged() {
      if (root.hostBar.barSettle && root.armedChoice) Qt.callLater(root.landNativeDrag)
    }

    // Release and cancel look identical here, so an abandoned drag lands.
    function onBarDragSourceChanged() {
      if (!root.hostBar || root.hostBar.barDragSource) return
      var choice = root.armedChoice
      var index = root.armedIndex
      root.armedChoice = null
      root.armedIndex = -1
      root.caretIndex = -1
      if (choice) root.mutate(function(config) {
        Layout.placeWidget(config, root.moduleName, root.groupId, choice, false, index)
      })
    }
  }


  property int draggingIndex: -1
  property var childDragSlot: null
  property var childDragChoice: null
  property int caretIndex: -1
  property bool draggingOutside: false
  property point childDragPoint: Qt.point(-1, -1)
  property point childDragScenePoint: Qt.point(-1, -1)
  property var childDropGroup: null
  property var childDropBar: null

  readonly property bool anyGroupDragging: groupPeers().some(function(peer) { return peer && peer.draggingChild })
  readonly property var incomingGroup: {
    var peers = groupPeers()
    for (var i = 0; i < peers.length; i++) {
      var peer = peers[i]
      if (peer && peer !== root && peer.draggingChild && peer.childDropGroup === root) return peer
    }
    return null
  }
  onIncomingGroupChanged: if (!incomingGroup && !draggingChild) caretIndex = -1

  function groupAtPoint(point) {
    var peers = groupPeers()
    for (var i = 0; i < peers.length; i++) {
      var peer = peers[i]
      if (!peer || peer === root || peer.barWindow !== barWindow) continue
      var along = vertical ? point.y : point.x
      var across = vertical ? point.x : point.y
      var onButton = along >= peer.chevronAlong && along <= peer.chevronAlong + peer.chevronExtent
        && across >= 0 && across <= barThickness
      if (onButton || (peer.expanded && peer.withinCard(point.x, point.y))) return peer
    }
    return null
  }

  // Where a bar slot's entry sits among its section's raw entries. The bar
  // keys every widget it draws, which tells repeated ids apart.
  function slotLayoutIndex(slot) {
    if (!slot || !hostBar || !hostBar.layoutWidgets || !shellConfig || !shellConfig.bar) return -1
    var keys = hostBar.layoutWidgets.sections[slot.region] || []
    return Layout.rawIndex(shellConfig.bar.layout[slot.region], keys.indexOf(slot.widgetKey))
  }

  // Where the room the bar has open for the drag sits among its section's raw
  // entries, or null while the bar has none open.
  function barDestination() {
    var room = hostBar ? hostBar.barDragRoom : null
    if (!room || room.home || !shellConfig || !shellConfig.bar) return null
    var index = Layout.rawIndex(shellConfig.bar.layout[room.region] || [], room.index)
    return index < 0 ? null : {section: room.region, index: index}
  }

  // Capture the exact saved occurrence before a drag. The snapshot also
  // rejects a drop if a concurrent settings edit changed its source.
  function choiceForSlot(slot, itemIndex) {
    var index = slotLayoutIndex(itemIndex === undefined ? slot : ownSlot)
    if (index < 0) return null
    var saved = JSON.parse(JSON.stringify(shellConfig.bar.layout[slot.region][index]))
    var hosted = itemIndex !== undefined
    var rawIndex = hosted ? Layout.hostableIndexes(saved.items, moduleName)[itemIndex] : -1
    if (rawIndex === undefined) return null
    var entry = hosted ? saved.items[rawIndex] : saved
    return {id: Layout.entryIdOf(entry), location: {
      section: slot.region, index: index, itemIndex: rawIndex,
      groupId: hosted ? String(saved.groupId || "") : null, snapshot: JSON.stringify(entry)
    }}
  }

  readonly property bool draggingChild: draggingIndex >= 0

  function beginChildDrag(cell, pressPoint) {
    if (!cell || !barWindow || !hostBar || typeof hostBar.moveDragRoom !== "function") return
    // As Bar.beginBarDrag does: a widget still landing or poofing away is
    // written out first, so the drag starts from the layout as it will be.
    hostBar.finishBarSettle()
    hostBar.commitBarRemoval()
    childDragChoice = choiceForSlot(cell.nativeDragSlot, cell.index)
    if (!childDragChoice) return
    draggingIndex = cell.index
    childDragSlot = cell.nativeDragSlot
    caretIndex = -1
    draggingOutside = false
    // Share the stock bar's overlay ghost, and the room it opens where a drop
    // would land. Keep the real widget in its drawer so its pointer grab and
    // native actions stay intact. This is Bar.beginBarDrag for a widget that
    // has no slot on the bar: the bar window stays the coordinate space.
    hostBar.clearBarDrag()
    hostBar.clearTooltip()
    hostBar.barDragWindow = barWindow
    hostBar.barDragScreen = barWindow.screen
    hostBar.barDragOffsetX = pressPoint.x
    hostBar.barDragOffsetY = pressPoint.y
    hostBar.captureBarDragGhost(childDragSlot)
    hostBar.barDragExtent = Math.ceil(vertical ? childDragSlot.widgetHeight : childDragSlot.widgetWidth)
    hostBar.startDragRoom(childDragSlot)
    hostBar.barDragSource = childDragSlot
  }

  // The card's edge is flush against the bar, so testing the card's rectangle
  // turned a reorder that drifted a pixel up into an eject. Ejecting means
  // putting the widget back on the bar, so only a deliberate move onto the bar
  // counts. Overshooting the ends is still a reorder: insertionIndexAt clamps.
  readonly property real ejectMargin: Style.space(10)

  function draggedOntoBar(scenePoint) {
    var across = vertical ? scenePoint.x : scenePoint.y
    var start = vertical ? cardArea.x : cardArea.y
    var end = start + (vertical ? cardArea.width : cardArea.height)
    return barPosition === "top" || barPosition === "left"
      ? across < start - ejectMargin
      : across > end + ejectMargin
  }

  function updateChildDrag(scenePoint) {
    if (!draggingChild || !hostBar || hostBar.barDragSource !== childDragSlot) return
    childDragScenePoint = scenePoint
    var global = strip.contentItem.mapToGlobal(scenePoint.x, scenePoint.y)
    childDragPoint = barWindow.contentItem.mapFromGlobal(global.x, global.y)
    var previous = childDropGroup
    childDropGroup = groupAtPoint(childDragPoint)
    if (previous && previous !== childDropGroup) previous.caretIndex = -1
    draggingOutside = draggedOntoBar(scenePoint)
    if (childDropGroup) {
      childDropGroup.caretIndex = childDropGroup.withinCard(childDragPoint.x, childDragPoint.y)
        ? childDropGroup.insertionIndexAt(vertical ? childDragPoint.y : childDragPoint.x) : -1
    }
    var across = vertical ? scenePoint.x : scenePoint.y
    var start = vertical ? cardArea.x : cardArea.y
    caretIndex = !childDropGroup && !draggingOutside && across >= start - ejectMargin
      && across <= start + stripThickness
      ? insertionIndexAt(vertical ? scenePoint.y : scenePoint.x) : -1

    var screenPoint = hostBar.barDragScreenPoint(childDragPoint)
    hostBar.barDragSceneX = childDragPoint.x
    hostBar.barDragSceneY = childDragPoint.y
    hostBar.barDragScreenX = screenPoint.x
    hostBar.barDragScreenY = screenPoint.y
    // Over the bar, the bar opens room where the widget would land, and the
    // drop goes where that room is. The bar window is the coordinate space;
    // naming the hosted proxy as the source would search its drawer instead.
    var drop = !childDropGroup && draggingOutside ? hostBar.moduleDropAtScene(childDragPoint, null) : null
    hostBar.barDragTarget = drop
    hostBar.moveDragRoom(drop)
    childDropBar = drop ? barDestination() : null
  }

  function endChildDrag() {
    var caret = caretIndex
    var target = childDropGroup
    // The bar lets go of a drag when a layout written from elsewhere moves its
    // widgets about. The place it had open for this one no longer holds then.
    var destination = hostBar && JSON.stringify(hostBar.layoutWidgets.sections) === hostBar.barDragKeys
      ? childDropBar : null
    var targetIndex = target ? target.caretIndex : -1
    var choice = childDragChoice
    var targetId = target ? target.groupId : ""

    cancelChildDrag()
    if (!choice) return
    if (target) {
      // Opening the destination spared the source while it was dragging.
      // Finish that handoff before its dismissal surface can intercept input.
      target.closeOtherGroups()
      mutate(function(config) {
        Layout.placeWidget(config, root.moduleName, targetId, choice, root.widgetOnly(choice.id), targetIndex)
      })
    } else if (destination) {
      mutate(function(config) {
        Layout.placeWidget(config, root.moduleName, null, choice, root.widgetOnly(choice.id), -1, destination)
      })
    } else if (caret >= 0) {
      mutate(function(config) {
        var found = Layout.findDrawerEntry(config.bar.layout, root.moduleName, root.groupId)
        if (found && Array.isArray(found.entry.items)
            && JSON.stringify(found.entry.items[choice.location.itemIndex]) === choice.location.snapshot) {
          var from = Layout.hostableIndexes(found.entry.items, root.moduleName).indexOf(choice.location.itemIndex)
          Layout.reorder(config, root.moduleName, from, caret, root.groupId)
        }
      })
    }
  }

  function cancelChildDrag() {
    if (childDragSlot && hostBar && hostBar.barDragSource === childDragSlot) hostBar.clearBarDrag()
    childDragSlot = null
    childDragChoice = null
    if (childDropGroup) childDropGroup.caretIndex = -1
    childDropGroup = null
    childDropBar = null
    draggingIndex = -1
    caretIndex = -1
    draggingOutside = false
  }


  function mutate(change) {
    var host = hostBar && hostBar.shell ? hostBar.shell : null
    if (!host || typeof host.mutateShellConfig !== "function") return
    host.mutateShellConfig(function(config) {
      if (!Util.isPlainObject(config.bar) || !Util.isPlainObject(config.bar.layout)) return
      change(config)
    })
  }


  // -1 appends.
  function absorb(id, index) {
    var plugin = !root.customTypeOf(root.entryOnBar(id))
    mutate(function(config) { Layout.absorb(config, root.moduleName, id, index, plugin, root.groupId) })
  }

  function entryOnBar(id) {
    var layout = hostBar && hostBar.layoutConfig ? hostBar.layoutConfig : null
    if (!layout) return null
    var sections = Layout.SECTIONS
    for (var s = 0; s < sections.length; s++) {
      var list = layout[sections[s]]
      if (!list) continue
      for (var i = 0; i < list.length; i++) {
        if (Layout.entryIdOf(list[i]) === id) return list[i]
      }
    }
    return null
  }

  function eject(id) {
    mutate(function(config) { Layout.eject(config, root.moduleName, id, root.widgetOnly(id), root.groupId) })
  }

  function reorder(from, to) {
    mutate(function(config) { Layout.reorder(config, root.moduleName, from, to, root.groupId) })
  }

  // Both jobs in one write: config refreshes only after a write.
  function reconcile(gone, stranded) {
    mutate(function(config) { Layout.reconcile(config, root.moduleName, gone, stranded, root.groupId) })
  }

  readonly property bool configWriter: {
    var peers = groupPeers().filter(function(peer) { return peer && peer.groupId === root.groupId })
    return peers.length === 0 || peers[0] === root
  }

  // A reload rebuilds the registries in steps. Wait before pruning.
  readonly property int settleDelay: 1500
  property real missingSince: 0

  onMissingIdsChanged: {
    missingSince = missingIds.length === 0 ? 0 : (missingSince || Date.now())
    reconcileTimer.restart()
  }
  onStrandedIdsChanged: if (strandedIds.length > 0) reconcileTimer.restart()
  Component.onCompleted: {
    syncDrawerEntries()
    if (missingIds.length > 0 || strandedIds.length > 0) reconcileTimer.restart()
  }

  Timer {
    id: reconcileTimer
    interval: 250
    onTriggered: {
      if (!root.configWriter) return
      var waiting = root.missingSince > 0
      var ripe = waiting && Date.now() - root.missingSince >= root.settleDelay
      var gone = ripe ? root.missingIds : []
      if (gone.length > 0 || root.strandedIds.length > 0)
        root.reconcile(gone, root.strandedIds)
      if (waiting && !ripe) restart()
    }
  }


  HoverHandler {
    id: drawerHover
    onHoveredChanged: root.pointerInside = hovered
  }

  // Bar.moduleClickTargetAt maps clicks into every registered target's geometry,
  // across windows, and takes the last registered. Re-registering the chevron
  // after the strip's widgets keeps it first in that scan.
  function claimChevronClicks() {
    if (!hostBar || typeof hostBar.unregisterClickTarget !== "function") return
    hostBar.unregisterClickTarget(chevron)
    hostBar.registerClickTarget(chevron)
  }

  onCellsChanged: Qt.callLater(claimChevronClicks)
  onRevealedChanged: if (revealed) Qt.callLater(claimChevronClicks)

  readonly property bool canShowGroupTitle: pointerInside && expanded
    && openChildCount === 0 && !draggingChild
  property bool groupTitleReady: false
  onCanShowGroupTitleChanged: {
    groupTitleReady = false
    if (canShowGroupTitle) groupTitleTimer.restart()
    else groupTitleTimer.stop()
  }

  Timer {
    id: groupTitleTimer
    interval: 400
    onTriggered: root.groupTitleReady = true
  }

  // Anchor the hover title to the drawer, keeping its icons unobstructed.
  PopupWindow {
    id: groupTitle
    visible: root.canShowGroupTitle && root.groupTitleReady && strip.visible
    color: "transparent"
    implicitWidth: Math.ceil(groupTitleBubble.implicitWidth)
    implicitHeight: Math.ceil(groupTitleBubble.implicitHeight)
    mask: Region {}

    anchor {
      window: strip
      adjustment: PopupAdjustment.Slide
      edges: Edges.Top | Edges.Left
      gravity: Edges.Bottom | Edges.Right
      rect.width: 1
      rect.height: 1
      rect.x: Math.round(cardArea.x + (root.vertical
        ? (root.barPosition === "right" ? -groupTitle.width - 6 : cardArea.width + 6)
        : (cardArea.width - groupTitle.width) / 2))
      rect.y: Math.round(cardArea.y + (root.vertical
        ? (cardArea.height - groupTitle.height) / 2
        : (root.barPosition === "bottom" ? -groupTitle.height - 6 : cardArea.height + 6)))
    }

    BorderSurface {
      id: groupTitleBubble
      implicitWidth: groupTitleLabel.implicitWidth + 20
      implicitHeight: groupTitleLabel.implicitHeight + 14
      color: Commons.Color.tooltip.background
      borderSpec: Border.surfaceSpec("tooltip", "border", Commons.Color.tooltip.border, 1)
      radius: Style.cornerRadius

      Text {
        id: groupTitleLabel
        anchors.centerIn: parent
        textFormat: Text.PlainText
        text: root.groupLabel + " · " + root.entries.length + " plugins"
        color: Commons.Color.tooltip.text
        font.family: root.hostBar ? root.hostBar.fontFamily : Style.font.family
        font.pixelSize: Style.font.body
      }
    }
  }

  WidgetButton {
    id: chevron
    anchors.fill: parent
    bar: root.hostBar
    text: ""
    labelVisible: false
    hasVisualContent: true
    Image {
      anchors.centerIn: parent
      width: Style.space(14)
      height: Style.space(14)
      sourceSize.width: width * (root.barWindow && root.barWindow.screen ? root.barWindow.screen.devicePixelRatio : 1)
      sourceSize.height: height * (root.barWindow && root.barWindow.screen ? root.barWindow.screen.devicePixelRatio : 1)
      // Hover changes the SVG colour. Keep the current texture until the
      // replacement is ready instead of clearing the icon for a frame.
      retainWhileLoading: true
      source: GroupIcons.source(root.groupIcon, String(chevron.active ? chevron.activeColor : chevron.foreground))
    }
    fixedWidth: Style.space(28)
    Rectangle {
      anchors.fill: parent
      anchors.margins: Style.space(4)
      radius: Style.space(3)
      color: Qt.alpha(root.hostedForeground, root.expanded ? 0.12 : 0.04)
      border.width: root.showBorder ? 1 : 0
      border.color: Qt.alpha(root.hostedForeground, root.expanded ? 0.7 : 0.35)
      z: -1
    }
    // Static, on the frame's corner, in the colour a lit bar icon takes.
    Rectangle {
      objectName: "alertDot"
      readonly property real size: Style.space(6)
      visible: root.attention && !root.expanded
      width: size
      height: size
      radius: size / 2
      x: parent.width - Style.space(4) - size / 2
      y: Style.space(4) - size / 2
      color: root.hostBar ? root.hostBar.urgent : Commons.Color.urgent
    }
    active: root.dropHovered || root.expanded
    activeColor: Commons.Color.accent          // `active` defaults to bar.urgent, kept for urgency
    tooltipText: root.isManager ? "Groups settings" : root.entries.length === 0 ? "Add widgets to " + root.groupLabel : root.trigger === "hover" || root.expanded
      ? "" : root.groupLabel + " · " + root.entries.length + " plugins"
    // Tests `latched`, not `expanded`: hovering already makes it expanded, so
    // branching on that meant a click could only ever close it.
    onPressed: function(button) {
      if (root.isManager || root.entries.length === 0 || button === Qt.RightButton) { root.openSettings(); return }
      if (root.latched) {
        root.latched = false
        root.hoverSuppressed = true
        root.hoverGrace = false
        hoverGraceTimer.stop()
      } else {
        root.latched = true
      }
    }
  }


  PopupWindow {
    id: childTooltip
    readonly property var target: root.hostBar ? root.hostBar.tooltipTarget : null
    visible: root.revealed && !root.anyGroupDragging && root.hostBar && root.hostBar.tooltipShown === true
      && target && root.hostBar.targetBelongsToWindow(target, strip)
    color: "transparent"
    implicitWidth: Math.ceil(childTooltipBubble.implicitWidth)
    implicitHeight: Math.ceil(childTooltipBubble.implicitHeight)
    mask: Region {}
    anchor {
      id: childTooltipAnchor
      window: strip
      adjustment: PopupAdjustment.Slide
      edges: Edges.Top | Edges.Left
      gravity: Edges.Bottom | Edges.Right
      rect.width: 1
      rect.height: 1
      onAnchoring: {
        if (!childTooltip.target) return
        var x = childTooltip.target.width / 2 - childTooltip.width / 2
        var y = childTooltip.target.height + 6
        if (root.barPosition === "bottom") y = -childTooltip.height - 6
        else if (root.barPosition === "left") { x = childTooltip.target.width + 6; y = (childTooltip.target.height - childTooltip.height) / 2 }
        else if (root.barPosition === "right") { x = -childTooltip.width - 6; y = (childTooltip.target.height - childTooltip.height) / 2 }
        var point = strip.contentItem.mapFromItem(childTooltip.target, x, y)
        childTooltipAnchor.rect.x = Math.round(point.x)
        childTooltipAnchor.rect.y = Math.round(point.y)
      }
    }
    BorderSurface {
      id: childTooltipBubble
      implicitWidth: childTooltipLabel.implicitWidth + 20
      implicitHeight: childTooltipLabel.implicitHeight + 14
      color: Commons.Color.tooltip.background
      borderSpec: Border.surfaceSpec("tooltip", "border", Commons.Color.tooltip.border, 1)
      radius: Style.cornerRadius
      Text {
        id: childTooltipLabel
        anchors.centerIn: parent
        textFormat: Text.PlainText
        text: root.hostBar ? root.hostBar.tooltipText : ""
        color: Commons.Color.tooltip.text
        font.family: root.hostBar ? root.hostBar.fontFamily : Style.font.family
        font.pixelSize: Style.font.body
      }
    }
  }

  // A separate surface preserves the strip's thickness, which child panels use
  // for anchoring. The bar and card remain input holes so hover and native
  // widget clicks keep working. Child panels own dismissal while they are open.
  readonly property bool dismissActive: expanded && entries.length > 0 && openChildCount === 0
    && !anyGroupDragging && !(hostBar && hostBar.barDragSource)
  property bool dismissInitialized: false
  onDismissActiveChanged: if (dismissActive) dismissInitialized = true
  Variants {
    // Reuse the QML surfaces across hovers; only their native visibility changes.
    model: root.dismissInitialized ? Quickshell.screens : []
    delegate: Component {
      PanelWindow {
        required property var modelData
        readonly property bool ownScreen: root.barWindow && root.barWindow.screen
          && modelData.name === root.barWindow.screen.name
        // This screen's bar, which a notch can make thicker than the next one's.
        readonly property real screenBarThickness: root.thicknessOn(modelData)
        screen: modelData
        visible: root.dismissActive
        color: "transparent"
        exclusionMode: ExclusionMode.Ignore
        WlrLayershell.namespace: "omarchy-group-dismiss-" + root.groupId
        WlrLayershell.layer: WlrLayer.Top
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
        anchors { top: true; bottom: true; left: true; right: true }
        mask: Region {
          width: modelData.width
          height: modelData.height
          Region {
            intersection: Intersection.Subtract
            x: root.barPosition === "right" ? modelData.width - screenBarThickness : 0
            y: root.barPosition === "bottom" ? modelData.height - screenBarThickness : 0
            width: root.vertical ? screenBarThickness : modelData.width
            height: root.vertical ? modelData.height : screenBarThickness
          }
          Region {
            intersection: Intersection.Subtract
            x: ownScreen ? (root.vertical ? (root.barPosition === "right"
              ? modelData.width - screenBarThickness - root.stripThickness : screenBarThickness) : root.cardAlong) : 0
            y: ownScreen ? (root.vertical ? root.cardAlong : (root.barPosition === "bottom"
              ? modelData.height - screenBarThickness - root.stripThickness : screenBarThickness)) : 0
            width: ownScreen ? cardArea.width : 0
            height: ownScreen ? cardArea.height : 0
          }
        }
        MouseArea {
          anchors.fill: parent
          acceptedButtons: Qt.AllButtons
          onPressed: root.close()
        }
      }
    }
  }

  // Observe a bar press, then reject it so the native widget still receives it.
  MouseArea {
    parent: root.barWindow ? root.barWindow.contentItem : null
    anchors.fill: parent
    z: 10000
    enabled: root.expanded
    acceptedButtons: Qt.AllButtons
    onPressed: function(mouse) {
      var along = root.vertical ? mouse.y : mouse.x
      if (along < root.chevronAlong || along > root.chevronAlong + root.chevronExtent)
        root.close()
      mouse.accepted = false
    }
  }

  // Quickshell deletes a layer surface when it hides, and Qt counts the items
  // it held as hidden once they have no parent. Every hosted widget would then
  // read as hidden while the strip is shut, so none could hide or show itself,
  // as some do to ask for attention. Move the card onto a stand-in root before
  // the surface goes, and back once the next one exists, so it is never left
  // without a visible parent and never seems to hide and reappear.
  property Item offstage: Item {}
  readonly property bool stripShown: revealProgress > 0.001 && entries.length > 0
  onStripShownChanged: {
    if (!stripShown) cardArea.parent = offstage
    strip.visible = stripShown
    if (stripShown) cardArea.parent = strip.contentItem
  }

  PanelWindow {
    id: strip

    screen: root.barWindow ? root.barWindow.screen : null
    visible: false
    color: "transparent"
    surfaceFormat.opaque: false
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.namespace: "omarchy-group-" + root.groupId
    WlrLayershell.layer: WlrLayer.Top
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    anchors {
      top: root.barPosition === "top" || root.vertical
      bottom: root.barPosition === "bottom" || root.vertical
      left: root.barPosition === "left" || !root.vertical
      right: root.barPosition === "right" || !root.vertical
    }

    implicitWidth: root.vertical ? root.barThickness + root.stripThickness : 0
    implicitHeight: root.vertical ? 0 : root.barThickness + root.stripThickness

    // Only the card takes input, or the stretch over the bar would swallow its
    // clicks. Spelled out rather than `Region { item: cardArea }`: the item form
    // snapshots geometry, and the card moves after the window exists.
    // Except while dragging: motion stops at the input region's edge, hiding the
    // move onto the bar that means eject.
    mask: Region {
      x: root.draggingChild ? 0 : Math.round(cardArea.x)
      y: root.draggingChild ? 0 : Math.round(cardArea.y)
      width: root.draggingChild ? strip.width : Math.ceil(cardArea.width)
      height: root.draggingChild ? strip.height : Math.ceil(cardArea.height)
    }

    Item {
      id: cardArea
      parent: root.offstage

      readonly property real acrossOffset: root.barPosition === "top" || root.barPosition === "left"
        ? root.barThickness : 0

      x: root.vertical ? acrossOffset : root.cardAlong
      y: root.vertical ? root.cardAlong : acrossOffset
      width: root.vertical ? root.stripThickness : root.cardExtent
      height: root.vertical ? root.cardExtent : root.stripThickness

      readonly property real hiddenShift: root.barPosition === "top" || root.barPosition === "left"
        ? -root.stripThickness : root.stripThickness
      transform: Translate {
        x: root.vertical ? cardArea.hiddenShift * (1 - root.revealProgress) : 0
        y: root.vertical ? 0 : cardArea.hiddenShift * (1 - root.revealProgress)
      }
      opacity: root.revealProgress

      HoverHandler { id: cardHover }

      // WidgetButton forwards onWheel to the widget under the pointer and several use
      // it, so the edge-scroll below carries the cases the wheel cannot.
      WheelHandler {
        enabled: root.overflowing
        target: null
        onWheel: function(event) {
          root.scrollBy(-event.angleDelta.y / 3)
          event.accepted = true
        }
      }

      // -1 scrolls back toward the first widget, +1 on toward the last.
      readonly property int edgeDirection: {
        if (!root.overflowing || !cardHover.hovered) return 0
        var position = root.vertical ? cardHover.point.position.y : cardHover.point.position.x
        var extent = root.vertical ? height : width
        if (extent <= 0) return 0
        var margin = Math.max(Style.space(12), extent * 0.18)
        if (position < margin) return -1
        if (position > extent - margin) return 1
        return 0
      }

      FrameAnimation {
        id: edgeScroll
        running: strip.visible && (cardArea.edgeDirection < 0 ? root.scrollOffset > 0
          : cardArea.edgeDirection > 0 && root.scrollOffset < root.maxScroll)
        // Keep the same speed across refresh rates, and avoid a jump after a stall.
        onTriggered: root.scrollBy(cardArea.edgeDirection * Style.space(187.5) * Math.min(frameTime, 0.05))
      }

      BorderSurface {
        anchors.fill: parent
        color: root.cardBackground
        borderSpec: Border.localOrSurfaceSpec("popups", "border", Commons.Color.popups.border,
          Commons.Color.popups.border, Math.max(1, Style.space(2)))
        radius: Style.cornerRadius
      }

      Item {
        id: cardClip
        anchors.fill: parent
        anchors.margins: root.cardPadding
        clip: true

        Row {
          id: itemsRow
          visible: !root.vertical
          spacing: 0
          x: Math.max(0, (parent.width - implicitWidth) / 2) - root.scrollOffset
          anchors.verticalCenter: parent.verticalCenter

          Repeater {
            id: rowRepeater
            model: root.vertical ? null : drawerModel
            DrawerItem {
              anchors.verticalCenter: parent.verticalCenter
              required property string entryJson
              required property int index
              entry: JSON.parse(entryJson)
              position: index
            }
          }
        }

        Column {
          id: itemsColumn
          visible: root.vertical
          spacing: 0
          y: Math.max(0, (parent.height - implicitHeight) / 2) - root.scrollOffset
          anchors.horizontalCenter: parent.horizontalCenter

          Repeater {
            id: columnRepeater
            model: root.vertical ? drawerModel : null
            DrawerItem {
              anchors.horizontalCenter: parent.horizontalCenter
              required property string entryJson
              required property int index
              entry: JSON.parse(entryJson)
              position: index
            }
          }
        }

        Rectangle {
          readonly property var target: root.caretIndex >= 0 && root.caretIndex < root.cells.length
            ? root.cells[root.caretIndex] : null
          // Hidden widgets take no room, so append after the last one with some.
          readonly property var trailing: {
            for (var i = root.cells.length - 1; i >= 0; i--) {
              var cell = root.cells[i]
              if (cell && cell.width > 0 && cell.height > 0) return cell
            }
            return null
          }
          readonly property var anchorCell: target ? target : trailing
          readonly property bool atEnd: target === null

          visible: opacity > 0
          opacity: root.caretIndex >= 0 && anchorCell ? 0.9 : 0
          color: Commons.Color.accent
          radius: Math.min(width, height) / 2
          width: root.vertical ? (anchorCell ? anchorCell.width : 0) : Style.spacing.xs
          height: root.vertical ? Style.spacing.xs : (anchorCell ? anchorCell.height : 0)
          x: {
            root.itemsFlow.x
            if (!anchorCell) return 0
            var point = anchorCell.mapToItem(parent, 0, 0)
            if (root.vertical) return point.x
            return Math.round(point.x + (atEnd ? anchorCell.width : 0) - width / 2)
          }
          y: {
            root.itemsFlow.y
            if (!anchorCell) return 0
            var point = anchorCell.mapToItem(parent, 0, 0)
            if (!root.vertical) return point.y
            return Math.round(point.y + (atEnd ? anchorCell.height : 0) - height / 2)
          }

          Behavior on x { enabled: !edgeScroll.running; NumberAnimation { duration: 90; easing.type: Easing.OutCubic } }
          Behavior on y { enabled: !edgeScroll.running; NumberAnimation { duration: 90; easing.type: Easing.OutCubic } }
          Behavior on opacity { NumberAnimation { duration: 90 } }
        }

        Repeater {
          model: 2

          Rectangle {
            required property int index
            readonly property bool leading: index === 0
            readonly property bool moreThisWay: leading
              ? root.scrollOffset > 0.5
              : root.scrollOffset < root.maxScroll - 0.5
            readonly property real thickness: Style.space(14)
            readonly property color cardBackground: root.cardBackground

            visible: opacity > 0
            opacity: root.overflowing && moreThisWay ? 1 : 0
            z: 40

            width: root.vertical ? parent.width : thickness
            height: root.vertical ? thickness : parent.height
            x: root.vertical ? 0 : (leading ? 0 : parent.width - thickness)
            y: root.vertical ? (leading ? 0 : parent.height - thickness) : 0

            gradient: Gradient {
              orientation: root.vertical ? Gradient.Vertical : Gradient.Horizontal
              GradientStop { position: 0; color: leading ? cardBackground : "transparent" }
              GradientStop { position: 1; color: leading ? "transparent" : cardBackground }
            }

            Behavior on opacity { NumberAnimation { duration: 120 } }
          }
        }
      }
    }
  }

  readonly property var itemsFlow: vertical ? itemsColumn : itemsRow

  component DrawerItem: Item {
    id: cell

    // Captured: during teardown `root` is gone before these destruction handlers run.
    readonly property var owner: root
    readonly property var host: root.hostBar

    required property var entry
    required property int position
    readonly property int index: position

    // entryJson is decoded by the delegate into ordinary objects and arrays.
    readonly property string childId: String(entry.id || "")
    readonly property var childSettings: {
      var copy = ({})
      for (var key in entry) {
        if (key !== "id") copy[key] = entry[key]
      }
      return copy
    }
    readonly property string customType: root.customTypeOf(cell.entry)
    readonly property bool custom: customType !== ""

    // Reading `widgetRegistry` is what makes this re-evaluate when a plugin is
    // enabled, disabled, or reloaded from disk.
    readonly property var registration: cell.custom || !root.widgetRegistry ? null : root.widgetRegistry[cell.childId]
    readonly property var childComponent: cell.customType === "command" ? commandModule
      : (cell.registration ? cell.registration.component : null)
    readonly property string childSource: {
      if (cell.customType === "qml") return root.customSourceOf(cell.entry)
      // Omarchy 4.6 registers only metadata for enabled widgets off the bar.
      if (!cell.registration || cell.childComponent) return ""
      var registry = root.pluginRegistry
      var manifest = registry && registry.installedPlugins ? registry.installedPlugins[cell.childId] : null
      return manifest && registry.entryPointUrl ? registry.entryPointUrl(manifest, "barWidget") : ""
    }
    readonly property var childItem: cell.childComponent ? childLoader.item : qmlLoader.item
    readonly property var nativeDragSlot: proxySlot
    readonly property bool dragSource: root.draggingIndex === cell.index

    // Uninstalled: take up no room while the removal is written out.
    readonly property bool uninstalled: !cell.custom && root.missingIds.indexOf(cell.childId) !== -1

    // As on the bar, a widget that hides itself takes no room.
    implicitWidth: uninstalled ? 0
      : (childItem ? (!childItem.visible ? 0 : root.vertical ? root.barSize : childItem.implicitWidth) : Style.bar.iconSlot)
    implicitHeight: uninstalled ? 0
      : (childItem ? (childItem.visible ? childItem.implicitHeight : 0) : Style.bar.iconSlot)
    width: implicitWidth
    height: implicitHeight

    // Whether this widget asks its group for attention. See Attention.js.
    readonly property bool shown: !!childItem && width > 0 && height > 0
    readonly property bool lit: Attention.lit(childItem, root.alertColors)
    // A theme change repaints a badge and the alert colours one at a time, so
    // a badge reads unlit for a moment. Count what lit settles on.
    property bool steadyLit: false
    onLitChanged: litSettle.restart()
    Timer {
      id: litSettle
      interval: 0
      onTriggered: cell.steadyLit = cell.lit
    }
    property bool settled: false
    property var attentionState: Attention.initial()
    readonly property bool unseen: attentionState.unseen
    readonly property var attentionNow: ({shown: cell.shown, lit: cell.steadyLit, settled: cell.settled, looking: root.expanded})
    onAttentionNowChanged: attentionState = Attention.update(attentionState, attentionNow)

    function acknowledge() {
      attentionState = Attention.update(attentionState,
        {shown: cell.shown, lit: cell.steadyLit, settled: cell.settled, looking: true})
    }

    // What a widget does while it starts up is not an alert.
    onChildItemChanged: {
      settled = false
      attentionState = Attention.initial()
      if (childItem) settleTimer.restart()
      else settleTimer.stop()
    }
    Timer {
      id: settleTimer
      interval: root.attentionSettle
      onTriggered: cell.settled = true
    }

    Component.onCompleted: root.setCell(cell.index, cell)
    // A reused delegate never runs onCompleted again.
    onPositionChanged: root.setCell(cell.index, cell)

    // QML hands back an error object, not null, for a parent that is already gone,
    // so a plain truth test is not enough to know the call is safe.
    Component.onDestruction: {
      if (owner && typeof owner.clearCell === "function") owner.clearCell(cell)
      if (childOpen && owner && typeof owner.noteChildOpen === "function") owner.noteChildOpen(true, false)
      // A cell destroyed mid-drag never reports the drag ending.
      if (owner && typeof owner.cancelChildDrag === "function" && owner.draggingIndex === cell.index)
        owner.cancelChildDrag()
    }

    function inject() {
      var target = childItem
      if (!target) return
      if ("bar" in target) {
        var metadata = cell.registration && cell.registration.metadata
        var firstParty = metadata && metadata.firstParty === true
        target.bar = firstParty || !root.hostBar || typeof root.hostBar.pluginBarApiFor !== "function"
          ? cell.host : root.hostBar.pluginBarApiFor(cell.custom ? "bar-entry:" + cell.childId : cell.childId, cell.childId, !cell.custom)
      }
      if ("entry" in target) target.entry = cell.entry
      if ("moduleName" in target) target.moduleName = cell.childId
      if ("settings" in target) target.settings = cell.childSettings
    }

    // Ui/WidgetButton and the icons it loads take their colour from
    // bar.barForeground. Rebind that to the colour the card is painted
    // against, and only where it is still the bar's colour, so a widget that
    // chose its own is left alone. Qt.binding, not a value, so it still
    // follows the theme. A readonly property cannot be rebound and keeps the
    // bar's colour.
    function paintForTheCard(item) {
      if (!item || !root.hostBar) return
      // Only when the bar has moved off the theme colour. Rebinding replaces
      // the widget's own binding, so leave every widget alone when there is
      // nothing to correct.
      if (Qt.colorEqual(root.hostBar.barForeground, root.hostedForeground)) return
      if ("foreground" in item) {
        try {
          if (Qt.colorEqual(item.foreground, root.hostBar.barForeground))
            item.foreground = Qt.binding(function() { return root.hostedForeground })
        } catch (e) {
        }
      }
      var kids = item.children
      for (var i = 0; i < kids.length; i++) cell.paintForTheCard(kids[i])
    }

    onChildSettingsChanged: inject()
    onHostChanged: inject()

    property bool childOpen: childItem && childItem.opened === true
    onChildOpenChanged: {
      root.noteChildOpen(!childOpen, childOpen)
      // A popup handoff closes the old child before the new child's opened
      // binding has settled. Closing synchronously can close that new child
      // inside its own binding evaluation and strand its input surface.
      if (!childOpen) Qt.callLater(root.closeIfNoChildrenOpen)
    }

    Loader {
      id: qmlLoader
      anchors.fill: parent
      source: cell.childSource
      enabled: root.revealProgress > 0.01
      opacity: cell.dragSource ? (root.draggingOutside ? 0.12 : 0.3) : 1.0
      onLoaded: {
        cell.inject()
        Qt.callLater(cell.inject)
        Qt.callLater(function() { cell.paintForTheCard(cell.childItem) })
      }
    }

    Loader {
      id: childLoader
      anchors.fill: parent
      active: cell.customType !== "qml"
      sourceComponent: cell.childComponent
      // A widget may create its icon late, so repaint as the strip opens too.
      onEnabledChanged: if (enabled) Qt.callLater(function() { cell.paintForTheCard(cell.childItem) })

      // Every WidgetButton here registers in `bar.clickTargets`, which
      // Bar.moduleClickTargetAt scans across windows with no idea the strip is
      // shut. It skips targets with a disabled ancestor. Disabled, not hidden:
      // a widget keeps its own visibility, as on the bar, so it can hide and
      // show itself while the strip is shut and its group can see it do so.
      enabled: root.revealProgress > 0.01
      opacity: cell.dragSource ? (root.draggingOutside ? 0.12 : 0.3) : 1.0
      onLoaded: {
        cell.inject()
        Qt.callLater(cell.inject)
        Qt.callLater(function() { cell.paintForTheCard(cell.childItem) })
      }

      Behavior on opacity { NumberAnimation { duration: 90 } }
    }

    // Marks a child whose plugin is disabled.
    Text {
      anchors.centerIn: parent
      visible: !cell.custom && !cell.childItem && !cell.uninstalled
        && root.revealProgress > 0.01
      text: ""
      font.family: cell.host ? cell.host.fontFamily : Style.font.family
      font.pixelSize: Style.font.body
      color: cell.host ? cell.host.barForeground : Commons.Color.foreground
      opacity: 0.4
    }

    // Lets the host's id-to-widget lookups find a child that owns no layout entry.
    Item {
      id: proxySlot
      visible: false
      width: 0
      height: 0

      readonly property var entry: cell.entry
      readonly property string region: root.region
      readonly property string moduleName: cell.childId
      readonly property string pluginApiId: cell.custom ? "bar-entry:" + cell.childId : cell.childId
      readonly property var moduleSettings: cell.childSettings
      readonly property string customType: cell.customType
      readonly property bool qmlCustom: cell.customType === "qml"
      readonly property bool commandCustom: cell.customType === "command"
      readonly property bool registered: true
      readonly property var registryComponent: cell.childComponent
      readonly property var activeItem: cell.childItem
      readonly property bool hovered: false
      readonly property bool dragSource: cell.dragSource
      readonly property bool panelOpen: cell.childOpen
      readonly property real panelIndicatorExtent: 0
      // What the bar reads off a slot it drags: a key no bar section holds,
      // and the size of the ghost and of the room it opens.
      readonly property string widgetKey: "drawer:" + root.groupId + ":" + cell.index
      readonly property real widgetWidth: cell.width
      readonly property real widgetHeight: cell.height
      readonly property bool hostsTraySection: false

      property var registeredWith: null

      function attach() {
        var next = cell.host
        if (next === registeredWith) return
        detach()
        registeredWith = next
        // Panel shortcuts look up slots, while 4.6 keeps scoped APIs alive by host.
        if (registeredWith && registeredWith.registerModuleSlot) registeredWith.registerModuleSlot(proxySlot)
        if (registeredWith && registeredWith.registerWidgetHost) registeredWith.registerWidgetHost(proxySlot)
      }

      function detach() {
        if (registeredWith && registeredWith.unregisterWidgetHost) registeredWith.unregisterWidgetHost(proxySlot)
        if (registeredWith && registeredWith.unregisterModuleSlot) registeredWith.unregisterModuleSlot(proxySlot)
        registeredWith = null
      }

      Component.onCompleted: attach()
      Component.onDestruction: detach()

      Connections {
        target: cell
        function onHostChanged() { proxySlot.attach() }
      }
    }

    // The host draws its dot per bar slot, so these draw their own.
    Rectangle {
      readonly property int inset: Style.space(2)
      readonly property bool alongBar: !root.vertical

      visible: opacity > 0
      opacity: cell.childOpen && !cell.dragSource ? 0.9 : 0
      color: Commons.Color.accent
      radius: Math.min(width, height) / 2
      width: alongBar ? Math.max(Style.space(10), Math.round(cell.width * 0.55)) : Style.space(2)
      height: alongBar ? Style.space(2) : Math.max(Style.space(10), Math.round(cell.height * 0.55))
      x: alongBar
        ? Math.round((parent.width - width) / 2)
        : (root.barPosition === "left" ? inset : parent.width - width - inset)
      y: alongBar
        ? (root.barPosition === "bottom" ? parent.height - height - inset : inset)
        : Math.round((parent.height - height) / 2)
      z: 50

      Behavior on opacity {
        NumberAnimation { duration: 120; easing.type: Easing.OutCubic }
      }
    }

    // The bar's own exec module is private to Bar.qml, so a drawer that hosts
    // one has to carry its own. Same settings, same waybar-style JSON output.
    Component {
      id: commandModule

      WidgetButton {
        id: command

        property var entry: null
        readonly property var moduleSettings: Util.isPlainObject(entry) ? entry : ({})
        property string outputText: ""
        property string outputTooltip: ""
        property bool outputActive: false

        function setting(name, fallback) {
          var value = moduleSettings[name]
          return value === undefined || value === null ? fallback : value
        }

        function update(raw) {
          var data = Util.parseModuleJson(raw)
          var klass = data.class || data.alt || ""
          outputText = data.text || String(raw || "").trim()
          outputTooltip = data.tooltip || String(setting("tooltip", ""))
          outputActive = klass === "active" || (Array.isArray(klass) && klass.indexOf("active") !== -1)
        }

        text: outputText || String(setting("text", ""))
        tooltipText: outputTooltip || String(setting("tooltip", ""))
        active: outputActive
        keepSpace: setting("keepSpace", false) === true
        horizontalMargin: Number(setting("horizontalMargin", 7.5))
        verticalPadding: Number(setting("verticalPadding", 6))
        fontSize: Number(setting("fontSize", 12))

        onPressed: function(button) {
          var script = button === Qt.RightButton ? String(setting("onRightClick", ""))
            : button === Qt.MiddleButton ? String(setting("onMiddleClick", ""))
            : String(setting("onClick", ""))
          if (script) Util.execDetached(script)
        }

        Process {
          id: commandProcess
          command: ["bash", "-lc", String(command.setting("exec", ""))]
          stdout: StdioCollector {
            waitForEnd: true
            onStreamFinished: command.update(text)
          }
        }

        Timer {
          interval: Math.max(1, Number(command.setting("interval", 5))) * 1000
          running: String(command.setting("exec", "")) !== ""
          repeat: true
          triggeredOnStart: true
          onTriggered: if (!commandProcess.running) commandProcess.running = true
        }
      }
    }

    // A handler, not a MouseArea: a MouseArea over the cell takes the press before
    // the widget does. DragHandler only claims the gesture past the threshold.
    DragHandler {
      id: cellDrag

      target: null
      acceptedButtons: Qt.LeftButton
      dragThreshold: Style.space(4)
      grabPermissions: PointerHandler.CanTakeOverFromAnything

      onActiveChanged: {
        if (active) {
          root.beginChildDrag(cell, centroid.pressPosition)
          root.updateChildDrag(centroid.scenePosition)
        } else root.endChildDrag()
      }
      onCanceled: root.cancelChildDrag()

      onCentroidChanged: if (active) root.updateChildDrag(centroid.scenePosition)
    }
  }
}
