// Calendar fields use Shanghai campus time; epochs always remain real instants.
// No device timezone, locale parser or new native/system API is required.
const OFFSET_MS = 8 * 60 * 60 * 1000
const DAY_MS = 86400000
const pad = value => value < 10 ? '0' + value : String(value)

function wallTime(epoch) { return new Date(epoch + OFFSET_MS) }
function dateAt(epoch, offset) {
  const at = wallTime(epoch)
  return new Date(Date.UTC(at.getUTCFullYear(), at.getUTCMonth(), at.getUTCDate() + (offset || 0)))
}
function dateKey(epoch, offset) {
  const at = dateAt(epoch, offset)
  return at.getUTCFullYear() + '-' + pad(at.getUTCMonth() + 1) + '-' + pad(at.getUTCDate())
}
function dateStart(key) {
  if (typeof key !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(key)) return NaN
  const parts = key.split('-').map(Number)
  const at = Date.UTC(parts[0], parts[1] - 1, parts[2]) - OFFSET_MS
  return dateKey(at) === key ? at : NaN
}
module.exports = { dateAt, dateKey, dateStart }
