// Gate application business reads/sends on durable consent using public storage APIs.
// Native feature initialization is runtime-controlled, independently of this gate.
'use strict'
const KEY = 'wearable_privacy_consent'
const VERSION = '2026-12-07'
function makePrivacyConsent(storage, onState, onAccepted, timers) {
  let phase = 'new', closed = false, token = 0, readTimer = 0, saveTimer = 0
  const clock = timers || { setTimeout: setTimeout, clearTimeout: clearTimeout }
  function state(error) { onState({ phase: phase, busy: phase === 'reading' || phase === 'saving', error: error || '' }) }
  function valid(raw) {
    if (typeof raw !== 'string' || raw.length > 256) return false
    try { const data = JSON.parse(raw); return data && data.v === 1 && data.accepted === true && data.policyVersion === VERSION } catch (e) { return false }
  }
  return {
    load() {
      if (closed || phase !== 'new') return
      phase = 'reading'; state()
      const epoch = ++token
      let done = false
      const finish = (ok, raw) => {
        if (closed || epoch !== token || done) return
        done = true; clock.clearTimeout(readTimer); readTimer = 0
        phase = ok && valid(raw) ? 'accepted' : 'choice'
        state(ok ? '' : '确认记录未读取，请重新确认')
        if (phase === 'accepted') onAccepted()
      }
      readTimer = clock.setTimeout(() => finish(false), 2000)
      try { storage.get({ key: KEY, success: raw => finish(true, raw), fail: () => finish(false) }) } catch (e) { finish(false) }
    },
    accept() {
      if (closed || phase !== 'choice') return
      phase = 'saving'; state()
      const epoch = ++token
      let done = false
      const finish = ok => {
        if (closed || epoch !== token || done) return
        done = true; clock.clearTimeout(saveTimer); saveTimer = 0; phase = ok ? 'accepted' : 'choice'
        state(ok ? '' : '确认未保存，请重试')
        if (ok) onAccepted()
      }
      saveTimer = clock.setTimeout(() => finish(false), 2000)
      try { storage.set({ key: KEY, value: JSON.stringify({ v: 1, accepted: true, policyVersion: VERSION }),
        success: () => finish(true), fail: () => finish(false) }) } catch (e) { finish(false) }
    },
    decline() {
      // A choice being saved must finish before another decision can replace it.
      if (closed || phase === 'saving') return false
      closed = true; token++; clock.clearTimeout(readTimer); return true
    },
    destroy() { closed = true; token++; clock.clearTimeout(readTimer); clock.clearTimeout(saveTimer) }
  }
}
module.exports = { KEY: KEY, VERSION: VERSION, makePrivacyConsent: makePrivacyConsent }
