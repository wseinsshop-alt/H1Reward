'use strict'
const fs = require('node:fs')
const { execFileSync } = require('node:child_process')
const { setTimeout: sleep } = require('node:timers/promises')
const { schedule } = require('./schedule.cjs')
const rewards = 'https://my.h1cloud.pro/rewards'
const now = () => Math.floor(Date.now() / 1000)

function isRewardsPage(url) {
  const { origin, pathname } = new URL(url)
  return origin === 'https://my.h1cloud.pro' && pathname.replace(/\/$/, '') === '/rewards'
}

async function collect(page, reserve, eligible = () => true) {
  await page.goto(rewards, { waitUntil: 'domcontentloaded', timeout: 45000 })
  if (!isRewardsPage(page.url())) return 'login'
  const card = page.locator('section[aria-label="Ежедневный бонус"]')
  await card.waitFor({ timeout: 15000 })
  if (!isRewardsPage(page.url())) return 'login'
  const payment = card.locator('a[href^="/balance"]').first()
  const spin = card.getByRole('button', { name: 'Крутить', exact: true })
  const cooldown = card.getByText(/приходите завтра/i)
  const credited = card.getByText(/зачислено на баланс/i).first()
  await spin.or(payment).or(cooldown).filter({ visible: true }).first()
    .waitFor({ timeout: 10000 }).catch(error => {
      if (error.name !== 'TimeoutError') throw error
    })
  if (await payment.isVisible()) return 'locked'
  if (await cooldown.isVisible() || !await spin.isVisible() || !await spin.isEnabled()) return 'wait'
  await spin.click({ trial: true, timeout: 5000 })
  if (!isRewardsPage(page.url())) return 'login'
  if (await payment.isVisible()) return 'locked'
  if (await cooldown.isVisible() || !await spin.isEnabled()) return 'wait'
  const oldNotice = await credited.isVisible()
  if (!eligible()) return 'expired'
  reserve()
  const response = page.waitForResponse(r =>
    r.url() === 'https://my.h1cloud.pro/api/bonus/claim' &&
    r.request().method() === 'POST', { timeout: 20000 }).catch(() => null)
  await spin.click({ timeout: 5000 })
  const result = await response
  const data = result ? await result.json().catch(() => null) : null
  if (data?.need_payment === true) return 'locked'
  if (result?.ok()) {
    if (data?.claimed === false) return 'wait'
    if (data?.claimed === true) return 'success'
  }
  if (oldNotice || !isRewardsPage(page.url())) return 'unknown'
  return await credited.waitFor({ timeout: 7000 })
    .then(() => 'success', () => 'unknown')
}

const messages = {
  expired: 'Окно закончилось во время загрузки. Нажатия не было.',
  success: 'Зачисление подтверждено.',
  locked: 'H1Cloud требует пополнения или оплаты. Действий нет.',
  wait: 'Бонус пока недоступен.',
  login: 'Проверьте вход в H1Cloud и доступность страницы.',
  unknown: 'Результат клика неизвестен. Повтор в этом цикле отключён.'
}
function save(state, file = 'state.json') {
  fs.writeFileSync(file + '.tmp', JSON.stringify(state), { mode: 0o600, flush: true })
  fs.renameSync(file + '.tmp', file)
}

function loadState(plan, timestamp, file = 'state.json') {
  let state
  try {
    state = JSON.parse(fs.readFileSync(file, 'utf8'))
  } catch (error) {
    if (error.code === 'ENOENT') return {}
    if (!(error instanceof SyntaxError)) throw error
  }
  const validTime = n => Number.isSafeInteger(n) && n > 0
  if (state && typeof state === 'object') {
    const count = Object.keys(state).length
    if (count === 1 && validTime(state.closed)) return state
    if (count === 2 && validTime(state.slot) && validTime(state.retry) && state.retry >= state.slot) return state
  }
  const backup = file + '.corrupt-' + Date.now()
  fs.copyFileSync(file, backup, fs.constants.COPYFILE_EXCL)
  const { slot } = plan(timestamp)
  const safe = { closed: slot ?? timestamp }
  save(safe, file)
  console.warn('Повреждённое состояние сохранено в', backup,
    slot ? 'Текущий цикл пропущен.' : 'Ожидание следующего цикла.')
  return safe
}

async function attempt(context, slot, persist = save, eligible = () => true) {
  let page, reserved = false
  let status
  try {
    page = await context.newPage()
    status = await collect(page, () => {
      persist({ closed: slot })
      reserved = true
    }, eligible)
  } catch {
    status = reserved ? 'unknown' : 'login'
  } finally {
    await page?.close().catch(() => {})
  }
  console.log(messages[status])
  const state = ['wait', 'login'].includes(status)
    ? { slot, retry: now() + 600 } : { closed: slot }
  persist(state)
  return state
}

async function temporaryCheck(launch, plan, state, slot, check = attempt) {
  const context = await launch()
  try {
    // Startup on a shared CPU can outlast the remaining window.
    if (plan(now(), state).slot !== slot) return state
    return await check(context, slot, save, () => plan(now(), state).slot === slot)
  } finally {
    await context.close()
  }
}

// The full Chromium build supports both interactive and headless sessions.
function browserOptions(eco, timezoneId) {
  const args = ['--disk-cache-size=8388608']
  if (!eco) args.push('--start-maximized')
  return {
    headless: eco, channel: 'chromium', args, locale: 'ru-RU', timezoneId,
    viewport: eco ? { width: 1280, height: 900 } : null
  }
}

async function main() {
  const { H1_ANCHOR, H1_SHIFT, H1_TIME_ZONE } = process.env
  const plan = schedule(Number(H1_ANCHOR), Number(H1_SHIFT))
  const format = new Intl.DateTimeFormat('ru-RU', {
    timeZone: H1_TIME_ZONE, dateStyle: 'medium', timeStyle: 'long'
  })
  let state = loadState(plan, now())
  const eco = process.env.REWARD_ECO === undefined
    ? fs.existsSync('eco.enabled') : process.env.REWARD_ECO === '1'
  const launch = () => require('playwright').chromium.launchPersistentContext(
    'browser-profile', browserOptions(eco, H1_TIME_ZONE)
  )
  let context
  if (eco) {
    console.log('Экономный режим. Chromium запускается только для проверки.')
  } else {
    context = await launch()
    context.on('close', () => process.exit(1))
    process.once('SIGTERM', () => context.close())
    const login = context.pages()[0] || await context.newPage()
    await login.goto(rewards, { waitUntil: 'domcontentloaded', timeout: 30000 })
      .catch(() => console.warn('Страница не загрузилась. Проверьте сеть и обновите вкладку.'))
  }
  if (process.env.NOTIFY_SOCKET) execFileSync('systemd-notify', ['--ready'])
  let announced
  for (;;) {
    const { slot, next } = plan(now(), state)
    if (slot) {
      if (eco) {
        state = await require('./slot.cjs')(() =>
          plan(now(), state).slot === slot ? temporaryCheck(launch, plan, state, slot) : state)
      } else {
        state = await attempt(context, slot, save, () => plan(now(), state).slot === slot)
      }
      continue
    }
    if (announced !== next) console.log('Следующая проверка', format.format(next * 1000))
    announced = next
    await sleep(Math.max(1000, Math.min(300000, next * 1000 - Date.now())))
  }
}
if (require.main === module) main().catch(err => {
  console.error('Ошибка службы', err.name, err.code || '', 'Проверьте профиль, Chromium и параметры systemd.')
  process.exit(1)
})
module.exports = { browserOptions, temporaryCheck, loadState, collect, attempt, rewards, isRewardsPage }
