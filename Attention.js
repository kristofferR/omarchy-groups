.pragma library

// When a hosted widget asks for attention, so a closed group can mark its icon.
// Widgets share no "urgent" API, so this reads what they do on the bar: they
// light their icon, show a badge, or show themselves after hiding while idle.
// Nothing here reads QML state beyond what it is handed, so node can run it.

// Whether a widget draws a button in its active colour, or a badge: a filled
// shape outside its buttons in one of the bar's alert `colors`, as "#rrggbb"
// strings. Ui/WidgetButton paints in `activeColor` only while `active` and
// `useActiveColor` are both set, and BarIndicator turns the second off, so an
// indicator that is merely on does not count. A button's own children are its
// label and glyph, and a hidden item draws nothing, so the search stops at
// either. Accent fills are left out: widgets use them for ordinary highlights.
// Read inside a binding, every property read here is a dependency.
function lit(item, colors) {
  if (!item || item.visible === false || item.opacity === 0) return false
  if (item.useActiveColor !== undefined && typeof item.triggerPress === "function")
    return item.active === true && item.useActiveColor === true && item.concealed !== true
  if (item.radius !== undefined && item.border !== undefined && item.width > 0 && item.height > 0
      && (colors || []).indexOf(String(item.color)) >= 0) return true
  var children = item.children || []
  for (var i = 0; i < children.length; i++) {
    if (lit(children[i], colors)) return true
  }
  return false
}

function initial() {
  return {hid: false, asking: false, unseen: false}
}

// The next state for one widget, from what it shows `now`:
//   shown    the drawer gives it room: visible, with a size
//   lit      lit() above
//   settled  it has been loaded long enough for its state to count, so what it
//            does while it starts up (hidden until its data arrives, shown
//            until it finds its hardware missing) is never an alert
//   looking  its drawer is open, so whatever it shows has been seen
// A widget asks while it is shown and lit, or shown after it was seen hidden
// once settled. It stays unseen from the moment it starts asking until its
// drawer opens or it stops asking. Always-visible widgets and widgets that
// never show, such as one whose hardware is missing, never ask.
function update(state, now) {
  var hid = state.hid || (now.settled && !now.shown)
  var asking = now.settled && now.shown && (now.lit || hid)
  return {hid: hid, asking: asking, unseen: asking && !now.looking && (state.unseen || !state.asking)}
}
