// Use only the selected Android keystore alias. No embedded/fallback signing key.
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import crypto from 'node:crypto';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { createRequire } from 'node:module';
const require = createRequire(import.meta.url);
const { verifyRpk } = require('./verify_rpk.cjs');
const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
function run(command, args, env, inherit = false) {
  const result = spawnSync(command, args, { cwd: root, env, encoding: 'utf8', stdio: inherit ? 'inherit' : 'pipe', timeout: 600000 });
  // Child output from key exporters is deliberately never forwarded.
  if (result.error || result.status !== 0) throw Error(command + ' failed (exit ' + result.status + ')');
  return result.stdout;
}
export async function signRelease(env = process.env) {
  for (const key of ['ANDROID_KEYSTORE_PATH','ANDROID_KEYSTORE_PASSWORD','ANDROID_KEY_ALIAS','ANDROID_KEY_PASSWORD','EXPECTED_CERT_SHA256']) {
    if (!env[key]) throw Error('Missing ' + key);
  }
  const expected = env.EXPECTED_CERT_SHA256.toLowerCase();
  if (!/^[a-f0-9]{64}$/.test(expected)) throw Error('Expected certificate must be a SHA-256 hex digest');
  // Never reuse a developer sign directory or allow a stale release subdirectory to win.
  const sign = path.join(root, 'sign');
  if (fs.existsSync(sign)) throw Error('Refusing to replace existing sign directory');
  const work = fs.mkdtempSync(path.join(env.RUNNER_TEMP || os.tmpdir(), 'techpie-rpk-'));
  fs.chmodSync(work, 0o700);
  let ownsSign = false;
  try {
    const childEnv = { ...env, TECHPIE_RPK_EXPORT_PASSWORD: crypto.randomBytes(32).toString('hex') };
    const certPem = run('keytool', ['-exportcert','-rfc','-keystore',env.ANDROID_KEYSTORE_PATH,'-storepass:env','ANDROID_KEYSTORE_PASSWORD','-alias',env.ANDROID_KEY_ALIAS], childEnv);
    const cert = new crypto.X509Certificate(certPem);
    const fingerprint = crypto.createHash('sha256').update(cert.raw).digest('hex');
    if (fingerprint !== expected) throw Error('Android signing certificate does not match expected production identity');
    if (cert.publicKey.asymmetricKeyType !== 'rsa') throw Error('Vela signing requires an RSA Android alias');
    const exported = path.join(work, 'alias.p12');
    run('keytool', ['-importkeystore','-noprompt','-srckeystore',env.ANDROID_KEYSTORE_PATH,
      '-srcstorepass:env','ANDROID_KEYSTORE_PASSWORD','-srckeypass:env','ANDROID_KEY_PASSWORD',
      '-srcalias',env.ANDROID_KEY_ALIAS,'-destkeystore',exported,'-deststoretype','PKCS12',
      '-deststorepass:env','TECHPIE_RPK_EXPORT_PASSWORD','-destkeypass:env','TECHPIE_RPK_EXPORT_PASSWORD'], childEnv);
    const privateFile = path.join(work, 'private.pem');
    run('openssl', ['pkcs12','-in',exported,'-nocerts','-noenc','-passin','env:TECHPIE_RPK_EXPORT_PASSWORD','-out',privateFile], childEnv);
    fs.chmodSync(privateFile, 0o600);
    const privatePem = fs.readFileSync(privateFile);
    const key = crypto.createPrivateKey(privatePem);
    if (!cert.checkPrivateKey(key)) throw Error('Android certificate/private key mismatch');
    fs.mkdirSync(sign, { mode: 0o700 }); ownsSign = true;
    fs.writeFileSync(path.join(sign, 'private.pem'), privatePem, { mode: 0o600 });
    fs.writeFileSync(path.join(sign, 'certificate.pem'), cert.toString(), { mode: 0o600 });
    run('npm', ['run','release'], childEnv, true);
    const manifest = JSON.parse(fs.readFileSync(path.join(root, 'src/manifest.json')));
    const rpk = path.join(root, 'dist', manifest.package + '.release.' + manifest.versionName + '.rpk');
    const verification = await verifyRpk(fs.readFileSync(rpk), cert.raw);
    for (const field of ['package','versionName','versionCode']) {
      if (verification[field] !== manifest[field]) throw Error('RPK manifest mismatch: ' + field);
    }
    if (verification.package !== 'club.geekpie.techpie' || verification.certificateSha256 !== expected) throw Error('RPK production identity mismatch');
    fs.writeFileSync(path.join(root, 'dist/release-verification.json'), JSON.stringify(verification, null, 2) + '\n');
    console.log(JSON.stringify(verification, null, 2));
    return verification;
  } finally {
    if (ownsSign) fs.rmSync(sign, { recursive: true, force: true });
    fs.rmSync(work, { recursive: true, force: true });
  }
}
if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  signRelease().catch(error => { console.error(error.message); process.exitCode = 1; });
}
