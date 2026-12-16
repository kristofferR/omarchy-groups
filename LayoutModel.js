.pragma library

// Keep delegates alive across layout edits. Reserve exact matches first so
// changing one of several instances does not steal an unchanged instance.
// JSON stays a string role: ListModel otherwise turns nested settings arrays
// into nested models, changing the widget settings contract.
function syncEntries(model, entries) {
  var serialized = entries.map(function(entry) { return JSON.stringify(entry) })
  // Most shell updates do not change this list. Avoid parsing old settings,
  // matching delegates and notifying QML for those updates.
  if (model.count === serialized.length) {
    var unchanged = true
    for (var same = 0; same < serialized.length; same++) {
      if (model.get(same).entryJson !== serialized[same]) { unchanged = false; break }
    }
    if (unchanged) return false
  }
  var wanted = entries.map(function(entry, index) {
    return {id: entryIdOf(entry), json: serialized[index], match: -1}
  })
  var rows = []
  var used = []
  var nextKey = 0
  for (var i = 0; i < model.count; i++) {
    var row = model.get(i)
    rows.push({ key: row.instanceKey, json: row.entryJson, id: entryIdOf(JSON.parse(row.entryJson)) })
    nextKey = Math.max(nextKey, row.instanceKey + 1)
  }
  for (var exact = 0; exact < wanted.length; exact++) {
    for (var old = 0; old < rows.length; old++) {
      if (!used[old] && rows[old].json === wanted[exact].json) {
        wanted[exact].match = old
        used[old] = true
        break
      }
    }
  }
  for (var n = 0; n < wanted.length; n++) {
    var item = wanted[n]
    if (item.match < 0) {
      for (var candidate = 0; candidate < rows.length; candidate++) {
        if (!used[candidate] && rows[candidate].id === item.id) {
          item.match = candidate
          used[candidate] = true
          break
        }
      }
    }
    item.key = item.match < 0 ? nextKey++ : rows[item.match].key
  }
  for (var remove = rows.length - 1; remove >= 0; remove--) {
    if (!used[remove]) model.remove(remove)
  }
  for (var target = 0; target < wanted.length; target++) {
    var entry = wanted[target]
    var source = target
    while (source < model.count && model.get(source).instanceKey !== entry.key) source++
    if (source === model.count) {
      model.insert(target, { instanceKey: entry.key, entryJson: entry.json })
    } else {
      if (source !== target) model.move(source, target, 1)
      if (model.get(target).entryJson !== entry.json)
        model.setProperty(target, "entryJson", entry.json)
    }
  }
  return true
}


// Every shell.json edit the drawer makes, as pure functions over a config
// object. BarWidget.qml owns the bindings, timers and injection; this owns the
// data. Nothing here reads QML state, so node can run it.
//
// A config is `{ bar: { layout: { left, centerBegin, ... } }, plugins: [] }`.
// Functions that take one mutate it in place, matching mutateShellConfig, which
// hands out a deep clone and persists whatever comes back.

// The bar's sections in the order they run along it, then the tray's drawer.
var SECTIONS = ["left", "centerBegin", "center", "centerEnd", "right", "tray"]
var SECTION_LABELS = {left: "Left", centerBegin: "Center left", center: "Center",
  centerEnd: "Center right", right: "Right", tray: "Tray"}

function sectionLabel(section) {
  return SECTION_LABELS[section] || String(section || "")
}

function isPlainObject(value) {
  return value !== null && typeof value === "object" && !Array.isArray(value)
}

// Util.canonicalWidgetId in the host is the identity function, so an id is its
// own canonical form.
function entryIdOf(entry) {
  var id = isPlainObject(entry) ? entry.id : entry
  // Not String(id) straight away: String(undefined) is "undefined", which would
  // give every id-less entry the same phantom id.
  return id === undefined || id === null ? "" : String(id)
}

// The bar draws a string or an object with an id, and leaves out anything else
// (Util.normalizeLayoutEntry in the host).
function isWidgetEntry(entry) {
  return typeof entry === "string" || (isPlainObject(entry) && !!entry.id)
}

// The bar counts a section by the widgets it draws. Where the widget at its
// `index` sits among the section's raw entries: the length for one past the
// last widget, -1 further out. `list` may be a host-owned Qt list.
function rawIndex(list, index) {
  if (!list || list.length === undefined || !Number.isInteger(index) || index < 0) return -1
  var widgets = 0
  for (var i = 0; i < list.length; i++) {
    if (!isWidgetEntry(list[i])) continue
    if (widgets === index) return i
    widgets++
  }
  return index === widgets ? list.length : -1
}

// Drops entries the drawer cannot host: no id, or the drawer itself.
function normalizeEntries(raw, moduleName) {
  var out = []
  // A `var` property from the host arrives as a QVariant, so a JSON array in it
  // fails Array.isArray. Index by length instead.
  if (!raw || typeof raw !== "object" || raw.length === undefined) return out
  for (var i = 0; i < raw.length; i++) {
    var id = entryIdOf(raw[i])
    if (!id || id === moduleName) continue
    var entry = { id: id }
    if (isPlainObject(raw[i])) {
      for (var key in raw[i]) if (key !== "id") entry[key] = raw[i][key]
    }
    out.push(entry)
  }
  return out
}

// Where each hostable entry sits in the raw items array. normalizeEntries drops
// an entry with no id and the drawer itself, so a position taken from the strip
// counts past them and cannot index items directly.
function hostableIndexes(items, moduleName) {
  var out = []
  if (!Array.isArray(items)) return out
  for (var i = 0; i < items.length; i++) {
    var id = entryIdOf(items[i])
    if (!id || id === moduleName) continue
    out.push(i)
  }
  return out
}

// A group ID selects one drawer. Ambiguous or absent IDs never edit a sibling.
function findDrawerEntry(layout, moduleName, groupId) {
  var matches = []
  if (!isPlainObject(layout)) return null
  for (var s = 0; s < SECTIONS.length; s++) {
    var list = layout[SECTIONS[s]]
    if (!Array.isArray(list)) continue
    for (var i = 0; i < list.length; i++) {
      if (entryIdOf(list[i]) !== moduleName) continue
      if (String(list[i].groupId || "") !== String(groupId || "")) continue
      matches.push({ entry: list[i], section: SECTIONS[s], index: i })
    }
  }
  if (matches.length !== 1) return null
  var found = matches[0]
  if (typeof found.entry === "string") {
    found.entry = { id: found.entry }
    layout[found.section][found.index] = found.entry
  }
  return found
}

function takeFromLayout(layout, id) {
  if (!isPlainObject(layout)) return null
  for (var s = 0; s < SECTIONS.length; s++) {
    var list = layout[SECTIONS[s]]
    if (!Array.isArray(list)) continue
    for (var i = 0; i < list.length; i++) {
      if (entryIdOf(list[i]) !== id) continue
      var moved = list[i]
      list.splice(i, 1)
      return typeof moved === "string" ? { id: moved } : moved
    }
  }
  return null
}

function takeFromItems(drawerEntry, id) {
  if (!drawerEntry || !Array.isArray(drawerEntry.items)) return null
  for (var i = 0; i < drawerEntry.items.length; i++) {
    if (entryIdOf(drawerEntry.items[i]) !== id) continue
    var moved = drawerEntry.items[i]
    drawerEntry.items.splice(i, 1)
    return typeof moved === "string" ? { id: moved } : moved
  }
  return null
}

// A bar widget shell.json does not reference is disabled and never built.
function markEnabled(config, id) {
  if (!Array.isArray(config.plugins)) config.plugins = []
  for (var i = 0; i < config.plugins.length; i++) {
    if (config.plugins[i] && String(config.plugins[i].id) === id) return
  }
  config.plugins.push({ id: id })
}

// Only drops a bare marker; an entry carrying settings or other kinds stays.
function unmarkEnabled(config, id, moduleName) {
  if (!Array.isArray(config.plugins)) return
  // Repeated widgets may still be hosted by this or another drawer.
  var layout = config.bar ? config.bar.layout : null
  if (moduleName && layout && SECTIONS.some(function(section) {
    return (layout[section] || []).some(function(entry) {
      return entryIdOf(entry) === moduleName && Array.isArray(entry.items)
        && entry.items.some(function(child) { return entryIdOf(child) === id })
    })
  })) return
  config.plugins = config.plugins.filter(function(entry) {
    if (!entry || String(entry.id) !== id) return true
    return Object.keys(entry).length > 1
  })
}

// -1 appends. `plugin` false for a custom module, which has no plugins[] entry
// to enable.
function absorb(config, moduleName, id, index, plugin, groupId) {
  if (!id || id === moduleName) return false
  // Find the drawer before taking anything out: mutateShellConfig persists the
  // mutation even on an early return, so removing first would lose the widget.
  var found = findDrawerEntry(config.bar.layout, moduleName, groupId)
  if (!found) return false
  var moved = takeFromLayout(config.bar.layout, id)
  if (!moved) return false
  if (!Array.isArray(found.entry.items)) found.entry.items = []
  var slots = hostableIndexes(found.entry.items, moduleName)
  var at = index >= 0 && index < slots.length ? slots[index] : found.entry.items.length
  found.entry.items.splice(at, 0, moved)
  if (plugin !== false) markEnabled(config, id)
  return true
}

// A destination index refers to the existing bar layout, before insertion.
function eject(config, moduleName, id, widgetOnly, groupId, destination) {
  var found = findDrawerEntry(config.bar.layout, moduleName, groupId)
  if (!found) return false
  var section = destination ? destination.section : found.section
  var index = destination ? destination.index : found.index + 1
  var list = config.bar.layout[section]
  if (!Array.isArray(list) || !Number.isInteger(index) || index < 0 || index > list.length) return false
  if (widgetOnly) reclaim(config, found.entry, id)
  var moved = takeFromItems(found.entry, id)
  if (!moved) return false
  list.splice(index, 0, moved)
  unmarkEnabled(config, id, moduleName)
  return true
}

// Both groups are resolved before anything is removed. Settings and enablement
// travel with the same entry; no intermediate bar placement is persisted.
function transfer(config, moduleName, id, fromGroup, toGroup, index) {
  if (fromGroup === toGroup) return false
  var from = findDrawerEntry(config.bar.layout, moduleName, fromGroup)
  var to = findDrawerEntry(config.bar.layout, moduleName, toGroup)
  if (!from || !to) return false
  var targetItems = Array.isArray(to.entry.items) ? to.entry.items : []
  if (targetItems.some(function(entry) { return entryIdOf(entry) === id })) return false
  var moved = takeFromItems(from.entry, id)
  if (!moved) return false
  to.entry.items = targetItems
  var slots = hostableIndexes(to.entry.items, moduleName)
  var at = index >= 0 && index < slots.length ? slots[index] : to.entry.items.length
  to.entry.items.splice(at, 0, moved)
  return true
}

// `to` is an insertion index measured before the removal, so a move to a later
// position shifts down by one.
function reorder(config, moduleName, from, to, groupId) {
  if (!Number.isInteger(from) || !Number.isInteger(to)
      || from < 0 || to < 0 || from === to || from === to - 1) return false
  var found = findDrawerEntry(config.bar.layout, moduleName, groupId)
  if (!found || !Array.isArray(found.entry.items)) return false
  var items = found.entry.items
  var slots = hostableIndexes(items, moduleName)
  if (from >= slots.length || to > slots.length) return false
  var rawFrom = slots[from]
  var rawTo = to < slots.length ? slots[to] : items.length
  var moved = items.splice(rawFrom, 1)[0]
  items.splice(rawTo > rawFrom ? rawTo - 1 : rawTo, 0, moved)
  return true
}

// Moves settings off a plugins[] marker onto the drawer entry and shrinks the
// marker back to a bare id.
function reclaim(config, drawerEntry, id, itemIndex) {
  if (!Array.isArray(config.plugins) || !drawerEntry || !Array.isArray(drawerEntry.items)) return false
  var marker = null
  for (var i = 0; i < config.plugins.length; i++) {
    if (config.plugins[i] && String(config.plugins[i].id) === id) { marker = config.plugins[i]; break }
  }
  // A bare marker has nothing to fold in; replacing anyway would wipe the
  // item's own settings.
  if (!marker || Object.keys(marker).length <= 1) return false
  var slot = itemIndex === undefined ? -1 : itemIndex
  if (itemIndex === undefined) {
    for (var j = 0; j < drawerEntry.items.length; j++) {
      if (entryIdOf(drawerEntry.items[j]) === id) { slot = j; break }
    }
  }
  if (!Number.isInteger(slot) || slot < 0 || entryIdOf(drawerEntry.items[slot]) !== id) return false
  // updateEntryInline writes settings whole: replace, do not merge.
  var keys = Object.keys(marker)
  var next = { id: id }
  for (var k = 0; k < keys.length; k++) {
    if (keys[k] === "id") continue
    next[keys[k]] = marker[keys[k]]
    delete marker[keys[k]]
  }
  drawerEntry.items[slot] = next
  return true
}

// Both jobs in one write: config refreshes only after a write.
function reconcile(config, moduleName, gone, stranded, groupId) {
  var found = findDrawerEntry(config.bar.layout, moduleName, groupId)
  if (!found) return false
  for (var i = 0; i < gone.length; i++) {
    takeFromItems(found.entry, gone[i])
    unmarkEnabled(config, gone[i], moduleName)
  }
  for (var j = 0; j < stranded.length; j++) reclaim(config, found.entry, stranded[j])
  return true
}

// A disabled plugin still has a manifest; a built-in still has a component.
// Uninstalled means neither.
function missingIds(entries, installed, widgets, moduleName, scanning) {
  // installedPlugins without the drawer in it has not been scanned yet.
  if (!installed || !installed[moduleName] || scanning) return []
  var out = []
  for (var i = 0; i < entries.length; i++) {
    var id = entries[i].id
    if (installed[id] || (widgets && widgets[id])) continue
    out.push(id)
  }
  return out
}

// updateEntryInline searches bar.layout and plugins[], not items, so a hosted
// widget's saved settings land on absorb()'s marker and nothing reads them.
// `hostedIds` is the subset safe to fold in: see BarWidget.widgetOnly.
function strandedIds(plugins, hostedIds) {
  if (!Array.isArray(plugins)) return []
  var hosted = ({})
  for (var i = 0; i < hostedIds.length; i++) hosted[hostedIds[i]] = true
  var out = []
  for (var j = 0; j < plugins.length; j++) {
    var entry = plugins[j]
    if (!entry || !hosted[String(entry.id)]) continue
    if (Object.keys(entry).length > 1) out.push(String(entry.id))
  }
  return out
}

// Settings edits resolve against the latest config, retaining hosted widgets
// and fields a different plugin or concurrent bar drag may have changed.
function addGroup(config, moduleName, section) {
  if (SECTIONS.indexOf(section) < 0 || !config.bar || !config.bar.layout) return ""
  var layout = config.bar.layout
  var used = []
  SECTIONS.forEach(function(key) {
    ;(layout[key] || []).forEach(function(entry) {
      if (entryIdOf(entry) === moduleName) used.push(String(entry.groupId || ""))
    })
  })
  var n = 1
  while (used.indexOf("group-" + n) !== -1) n++
  var id = "group-" + n
  if (!Array.isArray(layout[section])) layout[section] = []
  layout[section].push({id: moduleName, groupId: id, label: "New group", icon: "group", trigger: "hover", duration: 0, items: []})
  return id
}

function updateGroup(config, moduleName, groupId, changes) {
  if (!changes || typeof changes.label !== "string" || !changes.label.trim()
      || typeof changes.icon !== "string" || !changes.icon.trim()
      || ["hover", "click"].indexOf(changes.trigger) < 0
      || SECTIONS.indexOf(changes.section) < 0) return false
  var found = findDrawerEntry(config.bar.layout, moduleName, groupId)
  if (!found || found.entry.role === "manager") return false
  found.entry.label = changes.label.trim()
  found.entry.icon = changes.icon
  found.entry.trigger = changes.trigger
  if (Number.isFinite(changes.duration)) found.entry.duration = Math.max(0, Math.min(1000, Math.round(changes.duration)))
  if (typeof changes.showBorder === "boolean") found.entry.showBorder = changes.showBorder
  if (typeof changes.showAlerts === "boolean") found.entry.showAlerts = changes.showAlerts
  if (found.section !== changes.section) {
    if (!Array.isArray(config.bar.layout[changes.section])) config.bar.layout[changes.section] = []
    config.bar.layout[found.section].splice(found.index, 1)
    config.bar.layout[changes.section].push(found.entry)
  }
  return true
}

function removeGroup(config, moduleName, groupId, widgetOnlyIds) {
  var found = findDrawerEntry(config.bar.layout, moduleName, groupId)
  if (!found || found.entry.role === "manager") return false
  var items = Array.isArray(found.entry.items) ? found.entry.items : []
  items.forEach(function(entry) {
    var id = entryIdOf(entry)
    if ((widgetOnlyIds || []).indexOf(id) !== -1) reclaim(config, found.entry, id)
  })
  // reclaim can replace item objects, so read the resulting array again.
  var restored = found.entry.items || []
  config.bar.layout[found.section].splice.apply(config.bar.layout[found.section], [found.index, 1].concat(restored))
  restored.forEach(function(entry) { unmarkEnabled(config, entryIdOf(entry), moduleName) })
  // Leave a visible way back after removing the final group.
  if (groupRows(config, moduleName).length === 0) setSettingsShortcut(config, moduleName, true, found.section)
  // Older releases left a bare marker here, which blocks the shell from placing Groups on the bar.
  unmarkEnabled(config, moduleName)
  return true
}

function groupRows(config, moduleName) {
  var layout = config && config.bar ? config.bar.layout : null
  var rows = []
  if (!layout) return rows
  SECTIONS.forEach(function(section) {
    ;(layout[section] || []).forEach(function(entry) {
      if (entryIdOf(entry) !== moduleName || entry.role === "manager") return
      rows.push({id: String(entry.groupId || ""), name: entry.label || "Group",
        icon: entry.icon || "group", section: section, trigger: entry.trigger || "hover",
        duration: Number(entry.duration) || 0, showBorder: entry.showBorder !== false,
        showAlerts: entry.showAlerts !== false,
        count: normalizeEntries(entry.items, moduleName).length})
    })
  })
  return rows
}

function needsGroupIds(config, moduleName) {
  var layout = config && config.bar ? config.bar.layout : null
  if (!layout) return false
  var seen = []
  // Host-owned Qt lists can expose indexes and length without Array methods.
  for (var section = 0; section < SECTIONS.length; section++) {
    var entries = layout[SECTIONS[section]] || []
    for (var i = 0; i < entries.length; i++) {
      var entry = entries[i]
      if (entryIdOf(entry) !== moduleName) continue
      var id = String(entry.groupId || "")
      if (!id || seen.indexOf(id) !== -1) return true
      seen.push(id)
    }
  }
  return false
}

function ensureGroupIds(config, moduleName) {
  if (!needsGroupIds(config, moduleName)) return false
  var layout = config.bar.layout
  var reserved = []
  SECTIONS.forEach(function(section) {
    ;(layout[section] || []).forEach(function(entry) {
      if (entryIdOf(entry) === moduleName && entry.groupId) reserved.push(String(entry.groupId))
    })
  })
  var seen = []
  SECTIONS.forEach(function(section) {
    ;(layout[section] || []).forEach(function(entry, index) {
      if (entryIdOf(entry) !== moduleName) return
      if (typeof entry === "string") entry = layout[section][index] = {id: moduleName}
      var id = String(entry.groupId || "")
      if (!id || seen.indexOf(id) !== -1) {
        var n = 1
        while (reserved.indexOf("group-" + n) !== -1) n++
        id = "group-" + n
        entry.groupId = id
        reserved.push(id)
      }
      seen.push(id)
    })
  })
  return true
}

function hasSettingsShortcut(config, moduleName) {
  var layout = config && config.bar ? config.bar.layout : null
  return !!layout && SECTIONS.some(function(section) {
    return (layout[section] || []).some(function(entry) {
      return entryIdOf(entry) === moduleName && entry.role === "manager"
    })
  })
}

function setSettingsShortcut(config, moduleName, enabled, section) {
  if (!config.bar || !config.bar.layout) return false
  if (enabled === hasSettingsShortcut(config, moduleName)) return false
  if (!enabled && groupRows(config, moduleName).length === 0) return false
  if (enabled) {
    var id = addGroup(config, moduleName, section || "right")
    if (!id) return false
    var entry = findDrawerEntry(config.bar.layout, moduleName, id).entry
    entry.role = "manager"
    entry.label = "Groups settings"
  } else {
    SECTIONS.forEach(function(key) {
      if (Array.isArray(config.bar.layout[key])) config.bar.layout[key] = config.bar.layout[key].filter(function(entry) {
        return entryIdOf(entry) !== moduleName || entry.role !== "manager"
      })
    })
  }
  return true
}

// Locations identify actual entries, including repeatable widgets. Keep their
// snapshot so a concurrent layout edit cannot move a different entry instead.
function widgetChoices(config, moduleName, catalog, targetGroupId) {
  var rows = [], placed = [], names = ({})
  ;(catalog || []).forEach(function(plugin) { names[plugin.id] = plugin.name || plugin.id })
  var layout = config && config.bar ? config.bar.layout : null
  if (!layout) return rows
  function add(entry, section, index, group, itemIndex) {
    var id = entryIdOf(entry)
    if (!id || id === moduleName) return
    placed.push(id)
    if (group && String(group.groupId || "") === targetGroupId) return
    rows.push({id: id, name: entry.label || names[id] || id,
      origin: group ? (group.label || "Group") : section === "tray" ? "Tray drawer" : sectionLabel(section) + " bar",
      location: {section: section, index: index, groupId: group ? String(group.groupId || "") : null, itemIndex: itemIndex, snapshot: JSON.stringify(entry)}})
  }
  SECTIONS.forEach(function(section) {
    ;(layout[section] || []).forEach(function(entry, index) {
      if (entryIdOf(entry) === moduleName) {
        ;(entry.items || []).forEach(function(child, itemIndex) { add(child, section, index, entry, itemIndex) })
      } else add(entry, section, index, null, -1)
    })
  })
  ;(catalog || []).forEach(function(plugin) {
    if (plugin.id === moduleName || !plugin.kinds || plugin.kinds.indexOf("bar-widget") === -1
        || placed.indexOf(plugin.id) !== -1) return
    rows.push({id: plugin.id, name: plugin.name || plugin.id, origin: "Installed", location: null})
  })
  return rows.sort(function(a, b) { return a.name.localeCompare(b.name) })
}

// A null destination returns the widget beside its current group on the bar.
function placeWidget(config, moduleName, destinationId, choice, widgetOnly, insertionIndex, barDestination) {
  if (!choice || !choice.id || choice.id === moduleName) return false
  var layout = config && config.bar ? config.bar.layout : null
  if (!layout) return false
  var destination = destinationId === null ? null : findDrawerEntry(layout, moduleName, destinationId)
  if (destinationId !== null && (!destination || destination.entry.role === "manager")) return false
  if (insertionIndex !== undefined && (!Number.isInteger(insertionIndex) || insertionIndex < -1)) return false
  // A section the bar draws empty may be missing from the config.
  if (barDestination && (destinationId !== null || SECTIONS.indexOf(barDestination.section) < 0
      || !Number.isInteger(barDestination.index) || barDestination.index < 0
      || barDestination.index > (layout[barDestination.section] || []).length)) return false
  var source = null, sourceGroup = null, at = -1
  if (choice.location) {
    var loc = choice.location
    source = layout[loc.section]
    if (!Array.isArray(source) || !Number.isInteger(loc.index)) return false
    at = loc.index
    if (loc.itemIndex >= 0) {
      sourceGroup = source[at]
      if (entryIdOf(sourceGroup) !== moduleName || String(sourceGroup.groupId || "") !== loc.groupId
          || sourceGroup === (destination && destination.entry)) return false
      source = sourceGroup.items
      at = loc.itemIndex
    }
    if (!Array.isArray(source) || !Number.isInteger(at) || at < 0 || at >= source.length
        || JSON.stringify(source[at]) !== loc.snapshot || entryIdOf(source[at]) !== choice.id) return false
  } else {
    if (destinationId === null) return false
    var alreadyPlaced = widgetChoices(config, moduleName, [], null).some(function(row) { return row.id === choice.id })
    if (alreadyPlaced) return false
  }
  if (destinationId === null && !sourceGroup) return false
  if (sourceGroup && widgetOnly) reclaim(config, sourceGroup, choice.id, at)
  var entry = source ? source.splice(at, 1)[0] : {id: choice.id}
  if (destination) {
    if (!Array.isArray(destination.entry.items)) destination.entry.items = []
    var slots = hostableIndexes(destination.entry.items, moduleName)
    var insertAt = insertionIndex >= 0 && insertionIndex < slots.length
      ? slots[insertionIndex] : destination.entry.items.length
    destination.entry.items.splice(insertAt, 0, entry)
    if (!entry.exec && !entry.source) {
      markEnabled(config, choice.id)
      if (Array.isArray(config.disabledPlugins)) config.disabledPlugins = config.disabledPlugins.filter(function(id) { return id !== choice.id })
    }
  } else {
    var section = barDestination ? barDestination.section : choice.location.section
    var index = barDestination ? barDestination.index : choice.location.index + 1
    if (!Array.isArray(layout[section])) layout[section] = []
    layout[section].splice(index, 0, entry)
    unmarkEnabled(config, choice.id, moduleName)
  }
  return true
}
