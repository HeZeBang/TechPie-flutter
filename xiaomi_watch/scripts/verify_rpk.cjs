// Verify the SDK 2.0.5 signed-ZIP format; no signing key is read.
// Format reference: @aiot-toolkit/aiotpack/.../signature/SignUtil.js.
// node scripts/verify_rpk.cjs package.rpk expected-certificate.pem
'use strict'
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const crypto = require('node:crypto')
const { createRequire } = require('node:module')
const sdkRequire = createRequire(path.resolve(__dirname, '../node_modules/@aiot-toolkit/aiotpack/lib/compiler/javascript/vela/utils/signature/SignUtil.js'))
const JSZip = sdkRequire('jszip')
const sha = bytes => crypto.createHash('sha256').update(bytes).digest()
const hex = bytes => sha(bytes).toString('hex')
const u32 = n => { const b = Buffer.alloc(4); b.writeUInt32LE(n); return b }

class Reader {
  constructor(bytes) { this.bytes = bytes; this.pos = 0 }
  take(n) {
    assert(Number.isSafeInteger(n) && n >= 0 && n <= this.bytes.length - this.pos, 'Truncated signing block')
    const b = this.bytes.subarray(this.pos, this.pos + n); this.pos += n; return b
  }
  uint() { return this.take(4).readUInt32LE(0) }
  short() { return this.take(2).readUInt16LE(0) }
  long() { const n = this.take(8).readBigUInt64LE(0); assert(n <= BigInt(Number.MAX_SAFE_INTEGER)); return Number(n) }
  lp() { return this.take(this.uint()) }
  done() { assert.equal(this.pos, this.bytes.length, 'Unexpected signing data') }
  more() { return this.pos < this.bytes.length }
}
function oneRecord(bytes) { const r = new Reader(bytes); const result = r.lp(); r.done(); return result }
function algorithmRecord(bytes) {
  const r = new Reader(bytes); assert.equal(r.uint(), 0x0103, 'Unsupported signature algorithm')
  const value = r.lp(); r.done(); return value
}
function crc32(name) {
  let crc = -1
  for (const c of Buffer.from(name, 'utf8')) {
    crc ^= c
    for (let i = 0; i < 8; i++) crc = (crc >>> 1) ^ ((crc & 1) ? 0xedb88320 : 0)
  }
  return (crc ^ -1) >>> 0
}
function signingEnvelope(bytes, trustedCertificate) {
  assert(bytes.length >= 22, 'Truncated ZIP')
  let end = -1
  for (let i = bytes.length - 22; i >= Math.max(0, bytes.length - 65557); i--) {
    if (bytes.readUInt32LE(i) === 0x06054b50 && i + 22 + bytes.readUInt16LE(i + 20) === bytes.length) { end = i; break }
  }
  assert(end >= 0, 'ZIP end record missing')
  assert.equal(bytes.readUInt32LE(end + 4), 0, 'Multi-disk ZIP unsupported')
  assert.equal(bytes.readUInt16LE(end + 8), bytes.readUInt16LE(end + 10))
  const central = bytes.readUInt32LE(end + 16)
  assert(central >= 32 && central < end, 'Invalid central directory')
  assert.equal(central + bytes.readUInt32LE(end + 12), end, 'Invalid central size')
  assert.equal(bytes.readUInt32LE(central), 0x02014b50)
  assert.equal(bytes.subarray(central - 16, central).toString(), 'RPK Sig Block 42', 'Signing block missing')
  const length = bytes.readBigUInt64LE(central - 24)
  assert(length >= 24n && length < BigInt(central), 'Invalid signing size')
  const start = central - Number(length) - 8
  assert(start > 0 && bytes.readBigUInt64LE(start) === length, 'Signing size mismatch')
  const kv = new Reader(bytes.subarray(start + 8, central - 24))
  const blocks = new Map()
  while (kv.more()) {
    const item = new Reader(kv.take(kv.long())); const id = item.uint()
    assert(!blocks.has(id), 'Duplicate signing block')
    blocks.set(id, item.take(item.bytes.length - item.pos))
  }
  assert.equal(blocks.size, 2, 'Unexpected signing blocks')
  assert(blocks.has(0x01000101) && blocks.has(0x01000201), 'Required signing blocks missing')
  const signer = new Reader(oneRecord(oneRecord(blocks.get(0x01000101))))
  const signedData = signer.lp(); const signature = algorithmRecord(oneRecord(signer.lp()))
  const publicDer = signer.lp(); signer.done()
  const data = new Reader(signedData)
  const digest = algorithmRecord(oneRecord(data.lp()))
  const certificateDer = oneRecord(data.lp())
  assert.equal(data.uint(), 0, 'Unexpected additional signed attributes'); data.done()
  const certificate = new crypto.X509Certificate(certificateDer)
  assert.deepEqual(certificate.raw, trustedCertificate.raw, 'Unexpected signing certificate')
  assert.deepEqual(certificate.publicKey.export({ type: 'spki', format: 'der' }), publicDer, 'Signer public key mismatch')
  assert(crypto.verify('RSA-SHA256', signedData, certificate.publicKey, signature), 'Signer RSA signature invalid')
  const footer = Buffer.from(bytes.subarray(end)); footer.writeUInt32LE(start, 16)
  const sections = [bytes.subarray(0, start), bytes.subarray(central, end), footer]
  const sectionDigests = sections.map(b => sha(Buffer.concat([Buffer.from([0xa5]), u32(b.length), b])))
  const computed = sha(Buffer.concat([Buffer.from([0x5a]), u32(3), ...sectionDigests]))
  assert.deepEqual(digest, computed, 'ZIP section digest mismatch')
  const listing = new Reader(oneRecord(blocks.get(0x01000201)))
  const digests = listing.lp(); const fileSignature = algorithmRecord(listing.lp()); listing.done()
  assert(crypto.verify('RSA-SHA256', digests, certificate.publicKey, fileSignature), 'File-list RSA signature invalid')
  const list = new Reader(digests); assert.equal(list.uint(), 0x0103)
  const fileDigests = new Map()
  while (list.more()) {
    const nameCrc = list.uint(); const size = list.short(); assert.equal(size, 32)
    assert(!fileDigests.has(nameCrc), 'Duplicate/colliding file digest')
    fileDigests.set(nameCrc, list.take(size))
  }
  return { certificateSha256: hex(certificate.raw), fileDigests, unsignedZip: Buffer.concat(sections) }
}
async function verifySignedZip(bytes, certificate, metadata = false) {
  const signed = signingEnvelope(bytes, certificate)
  const zip = await JSZip.loadAsync(bytes, { checkCRC32: true, createFolders: false })
  const files = new Map()
  const crcs = new Set()
  for (const [name, item] of Object.entries(zip.files)) {
    if (item.dir) continue
    assert.equal(name, item.unsafeOriginalName || name, 'Unsafe ZIP path')
    const content = await item.async('nodebuffer'); const crc = crc32(name)
    assert(!crcs.has(crc), 'Colliding ZIP filenames'); crcs.add(crc)
    assert(signed.fileDigests.has(crc), 'Unsigned file: ' + name)
    // SignUtil.signPackage signs the complete unsigned metadata ZIP under the
    // hash.json name, whereas the outer list hashes individual file contents.
    if (metadata) assert.equal(name, 'hash.json', 'Unexpected metadata entry')
    assert.deepEqual(sha(metadata ? signed.unsignedZip : content), signed.fileDigests.get(crc), 'File digest mismatch: ' + name)
    files.set(name, content)
  }
  assert.equal(files.size, signed.fileDigests.size, 'Signed file-list coverage mismatch')
  return { ...signed, files }
}
async function verifyRpk(bytes, certificateBytes) {
  const certificate = new crypto.X509Certificate(certificateBytes)
  const outer = await verifySignedZip(bytes, certificate)
  assert(outer.files.has('META-INF/CERT'), 'Signed metadata missing')
  const inner = await verifySignedZip(outer.files.get('META-INF/CERT'), certificate, true)
  assert.equal(inner.files.size, 1); assert(inner.files.has('hash.json'))
  const hashes = JSON.parse(inner.files.get('hash.json').toString('utf8'))
  assert.equal(hashes.algorithm, 'SHA-256')
  const names = [...outer.files.keys()].filter(name => name !== 'META-INF/CERT').sort()
  assert.deepEqual(Object.keys(hashes.digests).sort(), names, 'Metadata file-list coverage mismatch')
  for (const name of names) assert.equal(hex(outer.files.get(name)), hashes.digests[name], 'Metadata hash mismatch: ' + name)
  const manifest = JSON.parse(outer.files.get('manifest.json').toString('utf8'))
  const watch = JSON.parse(outer.files.get('manifest-watch.json').toString('utf8'))
  for (const key of ['package', 'versionName', 'versionCode']) assert.equal(watch[key], manifest[key], 'Manifest mismatch: ' + key)
  return { sha256: hex(bytes), certificateSha256: outer.certificateSha256,
    package: manifest.package, name: manifest.name, versionName: manifest.versionName, versionCode: manifest.versionCode,
    outerRsaVerified: true, outerFileListRsaVerified: true, metadataRsaVerified: true, metadataFileListRsaVerified: true,
    fileDigestsVerified: outer.files.size, metadataHashesVerified: names.length,
    compiledPageSha256: hex(outer.files.get('pages/index/index.js')) }
}
module.exports = { verifyRpk }
if (require.main === module) {
  const [rpk, cert, ...rest] = process.argv.slice(2)
  if (!rpk || !cert || rest.length) { console.error('Usage: node scripts/verify_rpk.cjs package.rpk expected-certificate.pem'); process.exitCode = 1 }
  else verifyRpk(fs.readFileSync(rpk), fs.readFileSync(cert))
    .then(result => console.log(JSON.stringify(result, null, 2)))
    .catch(error => { console.error(error.message); process.exitCode = 1 })
}
