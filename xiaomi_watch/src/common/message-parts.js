// One bounded transfer per message kind. seq=0 starts a transfer; subsequent
// fragments may arrive out of order. A newer transfer retires the previous ID.
const MAX_SIZE = 131072
function reset(store) {
  store.id = ''
  store.parts = {}
  store.count = 0
  store.size = 0
  store.total = 0
}
function retire(store) {
  if (store.id) {
    store.retired = (store.retired || []).concat([store.id]).slice(-8)
  }
  reset(store)
}
function collect(store, msg, now) {
  if (store.total && now - store.startedAt > 10000) retire(store)
  if (typeof msg.total !== 'number' || typeof msg.seq !== 'number' ||
      msg.total !== Math.floor(msg.total) || msg.seq !== Math.floor(msg.seq) ||
      msg.total < 1 || msg.total > 64 || msg.seq < 0 || msg.seq >= msg.total ||
      typeof msg.data !== 'string' || msg.data.length > 8192) return null
  const id = msg.transferId === undefined ? 'legacy' : msg.transferId
  if (typeof id !== 'string' || !id || id.length > 100) return null
  if (msg.size !== undefined && (typeof msg.size !== 'number' ||
      Math.floor(msg.size) !== msg.size || msg.size < 1 || msg.size > MAX_SIZE)) return null
  if (id !== 'legacy' && (store.retired || []).indexOf(id) >= 0) return null
  if (!store.total || store.id !== id || (id === 'legacy' && msg.seq === 0)) {
    if (msg.seq !== 0) return null
    if (store.total) retire(store)
    reset(store)
    store.id = id
    store.total = msg.total
    store.expectedSize = msg.size
    store.startedAt = now
  }
  if (store.total !== msg.total || store.expectedSize !== msg.size) {
    retire(store)
    return null
  }
  const old = store.parts[msg.seq]
  if (old !== undefined) {
    if (old !== msg.data) retire(store)
    return null
  }
  if (store.size + msg.data.length > MAX_SIZE) {
    retire(store)
    return null
  }
  store.parts[msg.seq] = msg.data
  store.size += msg.data.length
  store.count += 1
  if (store.count !== store.total) return null
  let joined = ''
  for (let i = 0; i < store.total; i++) joined += store.parts[i]
  const valid = store.expectedSize === undefined || joined.length === store.expectedSize
  retire(store)
  return valid ? joined : null
}
module.exports = { collect: collect }
