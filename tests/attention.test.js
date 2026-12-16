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
