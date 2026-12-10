import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
export function manifestFor(pubspec, template) {
  const match = /^version:[ \t]*(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(?:-[0-9A-Za-z][0-9A-Za-z.-]*)?\+([1-9][0-9]*)[ \t]*$/m.exec(pubspec);
  if (!match) throw Error('pubspec.yaml must declare X.Y.Z[-rc.N]+B');
  const code = Number(match[4]);
  if (!Number.isSafeInteger(code) || code > 2100000000) throw Error('Invalid product build number');
  if (template.package !== 'club.geekpie.techpie' || template.config.designWidth !== 192) throw Error('Unexpected Band 9 identity/layout');
  return { ...template, versionName: match[1] + '.' + match[2] + '.' + match[3], versionCode: code };
}
if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const pubspec = fs.readFileSync(path.join(root, '../pubspec.yaml'), 'utf8');
  const template = JSON.parse(fs.readFileSync(path.join(root, 'manifest.template.json'), 'utf8'));
  const manifest = manifestFor(pubspec, template);
  fs.writeFileSync(path.join(root, 'src/manifest.json'), JSON.stringify(manifest, null, 2) + '\n');
  console.log('Prepared ' + manifest.package + ' ' + manifest.versionName + '/' + manifest.versionCode + ' from pubspec.yaml');
}
