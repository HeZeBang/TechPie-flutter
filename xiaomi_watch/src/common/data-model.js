'use strict'
const campusTime = require('./campus-time.js')
const MAX_TEXT = 512
function text(value, optional) {
  return (optional && (value === undefined || value === null)) ||
    (typeof value === 'string' && value.length <= MAX_TEXT)
}
function courses(items) {
  if (!Array.isArray(items) || items.length > 64) return null
  const out = []
  for (let i = 0; i < items.length; i++) {
    const c = items[i]
    if (!c || !text(c.n) || !text(c.s) || !text(c.e) || !text(c.loc, true) || !text(c.st, true)) return null
    const st = ['upcoming', 'soon', 'ongoing', 'past'].indexOf(c.st) >= 0 ? c.st : 'upcoming'
    out.push({ n: c.n, s: c.s, e: c.e, loc: c.loc || '', st: st })
  }
  return out
}
function day(msg) {
  if (!msg || !isFinite(campusTime.dateStart(msg.date))) return null
  const list = courses(msg.courses)
  return list ? { t: 'schedule.snap', date: msg.date, courses: list } : null
}
function week(msg) {
  if (!msg || !Array.isArray(msg.days) || msg.days.length > 31) return null
  const days = []
  const seen = {}
  for (let i = 0; i < msg.days.length; i++) {
    const value = day(msg.days[i])
    if (!value || seen[value.date]) return null
    seen[value.date] = true
    days.push({ date: value.date, courses: value.courses })
  }
  return { t: 'schedule.week', days: days }
}
function assignments(msg) {
  if (!msg || !Array.isArray(msg.items) || msg.items.length > 10) return null
  const items = []
  for (let i = 0; i < msg.items.length; i++) {
    const a = msg.items[i]
    if (!a || !text(a.title) || !text(a.course, true) || !text(a.kind, true) ||
        !text(a.due, true) || !text(a.left, true)) return null
    items.push({ title: a.title, course: a.course || '', kind: a.kind || '', due: a.due || '', left: a.left || '' })
  }
  return { t: 'assignments.snap', items: items }
}
module.exports = { day, week, assignments }
