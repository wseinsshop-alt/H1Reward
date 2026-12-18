const { test, before, after } = require('node:test')
const assert = require('node:assert/strict')
const { chromium } = require('playwright')
const { schedule } = require('./schedule.cjs')
const { attempt, rewards } = require('./index.cjs')
const start = Date.parse('2026-12-13T06:00:00Z') / 1000
const plan = schedule(start, 10)
test('06:00 → 06:10 → 06:20', () => {
  assert.equal(plan(start-1).next, start)
  for (let i=0; i<3; i++) {
    const slot = start + i * 87000
    assert.equal(plan(slot).slot, slot)
    assert.equal(new Date(slot*1000).toISOString().slice(11,16), ['06:00','06:10','06:20'][i])
  }
})
test('midnight rollover keeps full cooldown', () => {
  const late = start + 17*3600 + 55*60
  assert.equal(new Date(schedule(late,10)(late).next*1000).toISOString(), '2026-12-15T00:05:00.000Z')
})
test('fixed time, invalid input and missed windows', () => {
  assert.equal(schedule(start,0)(start).next,start+86400)
  for (const n of [-1,0.5,NaN,1440]) assert.throws(() => schedule(start,n))
  assert.equal(plan(start+7200).next,start+87000)
  assert.equal(plan(start+87000*12+1).slot,start+87000*12)
})
test('restart respects closure and retry time', () => {
  assert.equal(plan(start+10,{closed:start}).next,start+87000)
  assert.equal(plan(start+10,{slot:start,retry:start+600}).next,start+600)
  assert.equal(plan(start+600,{slot:start,retry:start+600}).slot,start)
})
let browser
before(async () => {
  browser = await chromium.launch(process.env.TEST_CHANNEL ? {channel:process.env.TEST_CHANNEL} : {})
})
after(async () => browser?.close())
const spin = '<button aria-disabled="false" onclick="fetch(\'/api/bonus/claim\',{method:\'POST\'})">Крутить</button>'
for (const [label, html, body, clicks, closed] of [
  ['late card', '<button hidden onclick="fetch(\'/api/bonus/claim\',{method:\'POST\'})">Крутить</button><script>setTimeout(()=>document.querySelector("section button").hidden=false,250)</script>',{claimed:true},1,true],
  ['payment overrides spin',spin+'<a href="/balance">Оплата</a>',{},0,true],
  ['credited',spin,{claimed:true,amount:2},1,true],
  ['server cooldown',spin,{claimed:false},1,false],
  ['waiting','<button aria-disabled="true">Приходите завтра</button>',{},0,false],
  ['disabled',spin.replace('false','true'),{},0,false],
  ['payment required','<a href="/balance?from=bonus">Пополнить баланс</a>',{},0,true],
  ['payment required after click',spin,{need_payment:true,claimed:false},1,true],
  ['lost response',spin,null,1,true]
]) test(label, async () => {
  const context = await browser.newContext()
  const records = []
  let calls = 0, wrong = 0
  await context.route('**/*', route => {
    const url = route.request().url()
    if (url === rewards) return route.fulfill({ contentType:'text/html; charset=utf-8',
      body:'<button onclick="fetch(\'/wrong\')">Крутить</button><section aria-label="Ежедневный бонус">'+html+'</section>' })
    if (url.endsWith('/api/bonus/claim')) {
      calls++
      return body ? route.fulfill({json:body}) : route.fulfill({status:503,body:'unknown'})
    }
    if (url.endsWith('/wrong')) wrong++
    return route.abort()
  })
  const state = await attempt(context,start,r => records.push(r))
  assert.equal(calls,clicks)
  assert.equal(wrong,0)
  if (clicks) assert.equal(records[0].closed,start)
  assert.equal(state.closed === start,closed)
  assert.equal(context.pages().length,0)
  await context.close()
})

test('only the rewards page, including its trailing slash, is eligible', () => {
  const { isRewardsPage } = require('./index.cjs')
  assert.ok(isRewardsPage(rewards + '/?from=account#bonus'))
  assert.ok(!isRewardsPage('https://example.org/rewards'))
  assert.ok(!isRewardsPage(rewards + '/other'))
})

test('window expires while rendering without reserving or sending a click', async t => {
  const context = await browser.newContext()
  t.after(() => context.close())
  let requests = 0
  await context.route('**/*', route => {
    if (route.request().url() !== rewards) { requests++; return route.abort() }
    return route.fulfill({ contentType: 'text/html; charset=utf-8',
      body: '<section aria-label="Ежедневный бонус">'+spin+'</section>' })
  })
  const writes = []
  await attempt(context, start, state => writes.push(state), () => false)
  assert.deepEqual(writes, [{closed:start}])
  assert.equal(requests, 0)
})
