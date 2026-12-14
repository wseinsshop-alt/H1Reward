'use strict'
const { test } = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs')
const os = require('node:os')
const path = require('node:path')
const { loadState } = require('./index.cjs')
const { schedule } = require('./schedule.cjs')

const anchor = 1700000000
const plan = schedule(anchor, 5)
function fixture(t) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'h1-state-'))
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }))
  return path.join(dir, 'state.json')
}

test('first start and pending retry preserve the schedule', t => {
  const file = fixture(t)
  assert.deepEqual(loadState(plan, anchor, file), {})
  const retry = { slot: anchor, retry: anchor + 600 }
  fs.writeFileSync(file, JSON.stringify(retry))
  assert.deepEqual(loadState(plan, anchor, file), retry)
  assert.throws(() => loadState(plan, anchor, path.dirname(file)), { code: 'EISDIR' })
})

test('corrupt data is preserved, blocking only the current cycle across restarts', t => {
  for (const raw of ['{', 'null', '{}', '{"closed":"bad"}', '{"slot":1,"retry":0}']) {
    const file = fixture(t)
    fs.writeFileSync(file, raw)
    const state = loadState(plan, anchor + 30, file)
    assert.deepEqual(state, { closed: anchor })
    const restored = loadState(plan, anchor + 60, file)
    const next = anchor + 86400 + 300
    assert.deepEqual(plan(anchor + 60, restored), { next })
    assert.equal(plan(next, restored).slot, next)
    const copies = fs.readdirSync(path.dirname(file)).filter(name => name.startsWith('state.json.corrupt-'))
    assert.equal(copies.length, 1)
    assert.equal(fs.readFileSync(path.join(path.dirname(file), copies[0]), 'utf8'), raw)
  }
})

test('recovery between windows leaves the next cycle open', t => {
  const file = fixture(t)
  fs.writeFileSync(file, '')
  const state = loadState(plan, anchor - 1, file)
  assert.equal(plan(anchor, state).slot, anchor)
})

test('temporary Chromium closes after success, errors or a missed window', async () => {
  const { temporaryCheck } = require('./index.cjs')
  let closes = 0
  const launch = async () => ({ close: async () => { closes++ } })
  const active = () => ({ slot: 1 })
  const done = await temporaryCheck(launch, active, {}, 1, async (_, slot) => ({ closed: slot }))
  assert.deepEqual(done, { closed: 1 })
  assert.equal(await temporaryCheck(launch, () => ({}), done, 1, assert.fail), done)
  await assert.rejects(temporaryCheck(launch, active, {}, 1, async () => { throw Error('offline') }), /offline/)
  assert.equal(closes, 3)
})
