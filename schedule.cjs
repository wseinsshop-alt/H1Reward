'use strict'

function schedule(anchor, shift) {
  if (!Number.isSafeInteger(anchor) || anchor <= 0 ||
      !Number.isInteger(shift) || shift < 0 || shift >= 1440)
    throw Error('Некорректное расписание')
  const period = 86400 + shift * 60
  return (now, state = {}) => {
    if (now < anchor) return { next: anchor }
    const slot = anchor + Math.floor((now - anchor) / period) * period
    const end = slot + 7200
    if (now >= end || state.closed === slot) return { next: slot + period }
    const retry = state.slot === slot ? state.retry || 0 : 0
    if (retry >= end) return { next: slot + period }
    return retry > now ? { next: retry } : { slot, next: slot + period }
  }
}

module.exports = { schedule }
