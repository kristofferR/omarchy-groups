const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const vm = require('node:vm')

const Attention = vm.createContext({})
vm.runInContext(fs.readFileSync(path.join(__dirname, '..', 'Attention.js'), 'utf8')
  .replace(/^\.pragma library\s*/m, ''), Attention)

// What Ui/WidgetButton exposes, and a widget wrapping it as plugins do.
const button = (props = {}) => ({
  visible: true, active: false, useActiveColor: true, concealed: false, children: [],
  triggerPress() {}, ...props,
})
const widget = (...children) => ({visible: true, children})

// lit
{
  assert.equal(Attention.lit(null), false)
  assert.equal(Attention.lit(widget(button())), false)
  assert.equal(Attention.lit(widget(button({active: true}))), true)
  // reboot-pending: active while its panel is open, coloured only when pending.
  assert.equal(Attention.lit(widget(button({active: true, useActiveColor: false}))), false)
  // A Loader has `active` too, but is no button.
  assert.equal(Attention.lit(widget({visible: true, active: true, children: []})), false)
  assert.equal(Attention.lit(widget(button({active: true, visible: false}))), false)
  assert.equal(Attention.lit(widget(button({active: true, concealed: true}))), false)
  assert.equal(Attention.lit({...widget(button({active: true})), visible: false}), false)
  // A command module is the button itself.
  assert.equal(Attention.lit(button({active: true})), true)
  assert.equal(Attention.lit(widget(widget(widget(widget(widget(button({active: true}))))))), true)
  assert.equal(Attention.lit(widget({...widget(button({active: true})), visible: false})), false)
  // A button's own content is not searched.
  assert.equal(Attention.lit(widget(button({children: [button({active: true})]}))), false)
}
console.log('lit buttons found the way the bar paints them')

// Badges: what a Rectangle exposes, beside the widget's button as OmaControl's is.
{
  const alert = ['#ff5555', '#a55555']
  const shape = (props = {}) => ({
    visible: true, opacity: 1, width: 8, height: 8, radius: 4, border: {}, color: '#ff5555',
    children: [], ...props,
  })
  assert.equal(Attention.lit(widget(button(), shape()), alert), true)
  assert.equal(Attention.lit(widget(button(), shape({color: '#a55555'})), alert), true)
  assert.equal(Attention.lit(widget(button(), shape()), undefined), false)
  // Accent and translucent alert fills are highlights, not badges.
  assert.equal(Attention.lit(widget(button(), shape({color: '#7aa2f7'})), alert), false)
  assert.equal(Attention.lit(widget(button(), shape({color: '#1fff5555'})), alert), false)
  // A badge that draws nothing.
  assert.equal(Attention.lit(widget(button(), shape({visible: false})), alert), false)
  assert.equal(Attention.lit(widget(button(), shape({opacity: 0})), alert), false)
  assert.equal(Attention.lit(widget(button(), shape({width: 0})), alert), false)
  // Text in the alert colour has no fill.
  assert.equal(Attention.lit(widget({visible: true, color: '#ff5555', children: []}), alert), false)
  // Inside a button it is the button's look, which lit buttons already cover.
  assert.equal(Attention.lit(widget(button({children: [shape()]})), alert), false)
}
console.log('badges found in the bar\'s alert colours only')

// Drive one widget through a sequence of observations.
function run(steps) {
  let state = Attention.initial()
  return steps.map(now => {
    state = Attention.update(state, {shown: false, lit: false, settled: true, looking: false, ...now})
    return state.unseen
  })
}

// Always visible, never asks.
assert.deepEqual(run([{settled: false, shown: true}, {shown: true}, {shown: true}]), [false, false, false])
// Hidden because its hardware is missing: it never shows, so never asks.
assert.deepEqual(run([{settled: false}, {}, {}]), [false, false, false])
// Start-up flicker: hidden until its data arrives, before it settled.
assert.deepEqual(run([{settled: false}, {settled: false, shown: true}, {shown: true}]), [false, false, false])
// Lit before it settled counts once it has: reboot pending at start-up.
assert.deepEqual(run([{settled: false, shown: true, lit: true}, {shown: true, lit: true}]), [false, true])
// Hidden while idle, then appears: an update is ready.
assert.deepEqual(run([{settled: false}, {}, {shown: true}, {shown: true}]), [false, false, true, true])
// Opening the drawer acknowledges it, and closing it again does not bring it back.
assert.deepEqual(run([{}, {shown: true}, {shown: true, looking: true}, {shown: true}]), [false, true, false, false])
// Hiding again withdraws it; appearing again asks again.
assert.deepEqual(run([{}, {shown: true}, {}, {shown: true}]), [false, true, false, true])
// Appearing or lighting up while the drawer is open is seen at once.
assert.deepEqual(run([{}, {shown: true, looking: true}, {shown: true}]), [false, false, false])
assert.deepEqual(run([{shown: true}, {shown: true, lit: true, looking: true}, {shown: true, lit: true}]), [false, false, false])
// An always-visible widget that lights up, goes dark and lights up again.
assert.deepEqual(run([{shown: true}, {shown: true, lit: true}, {shown: true, looking: true, lit: true},
  {shown: true}, {shown: true, lit: true}]), [false, true, false, false, true])
console.log('appearing and lighting up ask once, until seen')
