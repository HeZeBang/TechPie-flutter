// One keyed task per timer turn. No new native APIs or background execution.
'use strict'
function makeDeferredWork(clock, active, onError) {
  let timer = 0, closed = false
  const queue = []
  function arm() {
    if (timer || closed || !queue.length || !active()) return
    timer = clock.setTimeout(() => {
      timer = 0
      if (closed || !active()) return
      const job = queue.shift()
      try { job.work() } catch (e) { if (onError) onError() }
      arm()
    }, 60)
  }
  function pause() {
    if (timer) clock.clearTimeout(timer)
    timer = 0
  }
  return {
    post(key, work) {
      if (closed) return false
      for (let i = 0; i < queue.length; i++) if (queue[i].key === key) {
        queue[i].work = work
        arm()
        return true
      }
      if (queue.length >= 16) return false
      queue.push({key: key, work: work})
      arm()
      return true
    },
    cancel(key) {
      for (let i = queue.length - 1; i >= 0; i--) if (queue[i].key === key) queue.splice(i, 1)
      if (!queue.length) pause()
    },
    pause: pause,
    resume: arm,
    destroy() { pause(); closed = true; queue.length = 0 }
  }
}
module.exports = {makeDeferredWork}
