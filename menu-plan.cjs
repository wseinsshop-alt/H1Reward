'use strict'

const { execFileSync } = require('node:child_process')
const { schedule } = require('./schedule.cjs')

const name = 'H1Reward'
const service = 'h1reward'
const peer = '/opt/rust404-promo/current/slot.cjs'
const accent = '38;5;111'
const example = {
  H1_HOUR: '06', H1_MINUTE: '00', H1_TIME_ZONE: 'Europe/Moscow',
  H1_ANCHOR: '1798426800', H1_SHIFT: '10'
}

function settings(env) {
  if (!/^[1-9]\d{0,10}$/.test(env.H1_ANCHOR)) throw Error('Некорректная точка отсчёта')
  schedule(Number(env.H1_ANCHOR), Number(env.H1_SHIFT))
  return {
    time: env.H1_HOUR + ':' + env.H1_MINUTE, zone: env.H1_TIME_ZONE,
    summary: 'Период 24 ч + ' + env.H1_SHIFT + ' мин. · окно 2 ч',
    fields: [['Сдвиг в минутах', 'H1_SHIFT', 0, 1439]]
  }
}

// Match the installer's local-time rule. Parse the civil date in the selected
// zone, never in the server's own zone. GNU date rejects a skipped DST time.
function firstStart(time, zone, now) {
  function date(...args) {
    return execFileSync('/usr/bin/date', args, {
      encoding: 'utf8', env: { TZ: zone, LC_ALL: 'C' }, stdio: ['ignore', 'pipe', 'pipe']
    }).trim()
  }
  const today = date('-d', '@' + Math.floor(now / 1000), '+%F')
  try {
    let at = Number(date('-d', today + ' ' + time, '+%s'))
    if (at * 1000 <= now) at = Number(date('-d', today + ' ' + time + ' tomorrow', '+%s'))
    if (at * 1000 <= now || date('-d', '@' + at, '+%H:%M') !== time) throw Error()
    return at
  } catch {
    throw Error('Такого местного времени нет. Выберите другое время.')
  }
}

function change(env, time, zone, values, now) {
  const [H1_HOUR, H1_MINUTE] = time.split(':')
  const next = { ...env, H1_HOUR, H1_MINUTE, H1_TIME_ZONE: zone, ...values }
  if (Object.keys(env).some(key => next[key] !== env[key])) {
    next.H1_ANCHOR = String(firstStart(time, zone, now))
  }
  settings(next)
  return next
}

function forecast(env, read, now) {
  const plan = schedule(Number(env.H1_ANCHOR), Number(env.H1_SHIFT))
  const raw = read('state.json')
  // loadState() repairs corrupt files. The menu must leave all state untouched.
  const state = raw == null ? {} : JSON.parse(raw)
  const valid = n => Number.isSafeInteger(n) && n > 0 && n < 8640000000000
  if (raw != null && !(state && (
    (Object.keys(state).length === 1 && valid(state.closed)) ||
    (Object.keys(state).length === 2 && valid(state.slot) && valid(state.retry) && state.retry >= state.slot)
  ))) throw Error('Некорректное состояние цикла. Проверьте журнал.')
  const stamp = Math.floor(now / 1000)
  const current = plan(stamp, state)
  const times = []
  if (current.slot) {
    times.push({ when: new Date(current.slot * 1000), label: 'окно открыто' })
  }
  let at = current.next
  while (times.length < 5) {
    times.push({ when: new Date(at * 1000), label: at === state.retry && plan(at).slot === state.slot ? 'повтор' : 'по плану' })
    at = plan(at).next
  }
  const note = state.closed ? 'Цикл закрыт' : state.slot ? 'Запланирован повтор' : 'Записанных циклов нет'
  const last = state.closed || state.slot
  const busy = Boolean(plan(stamp).slot || plan(stamp).next <= stamp + 120)
  return { times, note, last: last ? new Date(last * 1000) : null, busy }
}

const notice = 'Изменение параметров запустит отсчёт сдвига заново.'
module.exports = { notice, name, service, peer, accent, example, settings, change, forecast }
