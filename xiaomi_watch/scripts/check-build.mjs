import fs from 'node:fs';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';
const require = createRequire(import.meta.url);
const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const { verifyRpk } = require('./verify_rpk.cjs');
const manifest = JSON.parse(fs.readFileSync(path.join(root, 'src/manifest.json')));
const mode = process.argv.includes('--release') ? 'release' : 'debug';
const rpk = path.join(root, 'dist', manifest.package + '.' + mode + '.' + manifest.versionName + '.rpk');
if (mode === 'debug') {
  const cert = fs.readFileSync(path.join(root, 'node_modules/@aiot-toolkit/aiotpack/lib/compiler/javascript/vela/utils/signature/pem/certificate.pem'));
  const result = await verifyRpk(fs.readFileSync(rpk), cert);
  for (const field of ['package','versionName','versionCode']) if (result[field] !== manifest[field]) throw Error('Build manifest mismatch: ' + field);
  console.log(JSON.stringify(result, null, 2));
}
const result = spawnSync(process.execPath, ['--test','scripts/model.test.mjs','scripts/page.test.mjs'], {
  cwd: root, env: {...process.env, WATCH_RPK:rpk}, stdio:'inherit'
});
if (result.error || result.status !== 0) process.exitCode = 1;
