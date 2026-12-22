// rdap-ps website: copies site/ to the output folder (default _site/) with the module's version, the date and what's
// new from RDAP.psd1, the frames of the easter egg and the social preview. site.yml publishes the result.
//   node scripts/site-build.mjs [out]
import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.join(path.dirname(fileURLToPath(import.meta.url)), '..');
const out = path.resolve(process.argv[2] || path.join(root, '_site'));
const esc = (s) => s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');

const manifest = fs.readFileSync(path.join(root, 'RDAP.psd1'), 'utf8');
const version = manifest.match(/ModuleVersion = '([\d.]+)'/)[1];
const notes = manifest.match(/ReleaseNotes = '((?:[^']|'')+)'/)[1].replace(/''/g, "'");
const bullets = notes.split('\n').filter((l) => l.startsWith('- '));
const changes = (bullets.length ? bullets.map((l) => l.slice(2)) : [notes]).map((l) => `<li>${esc(l.trim())}</li>`);

// the day the version was tagged, or of the last commit while it isn't
const git = (...args) => execFileSync('git', ['-C', root, ...args], { encoding: 'utf8' }).trim();
const tagged = git('tag', '-l', 'v' + version);
const date = git('log', '-1', '--format=%cs', ...(tagged ? ['v' + version] : []));

const vars = {
  VERSION: version,
  DATE: date,
  CHANGES: changes.join('\n          '),
  EXPIRES: new Date(Date.now() + 365 * 86400000).toISOString().replace(/\.\d+Z$/, 'Z'),
};
for (const [name, file] of [
  ['LOOKUP', 'lookup-dark'],
  ['OBJECTS', 'objects-light'],
  ['FALLBACK', 'fallback-dark'],
]) {
  // PNG header of the same picture in docs/
  const png = fs.readFileSync(path.join(root, 'docs', file + '.png'));
  vars[name + '_W'] = png.readUInt32BE(16);
  vars[name + '_H'] = png.readUInt32BE(20);
}

fs.rmSync(out, { recursive: true, force: true });
fs.cpSync(path.join(root, 'site'), out, { recursive: true });
fs.copyFileSync(path.join(root, 'Data', 'Farewell.txt'), path.join(out, 'farewell.txt'));
fs.copyFileSync(path.join(root, 'docs', 'social-preview.png'), path.join(out, 'img', 'social-preview.png'));

for (const name of fs.readdirSync(out, { recursive: true })) {
  if (!/\.(html|xml|txt)$/.test(name)) continue;
  const file = path.join(out, name);
  const text = fs.readFileSync(file, 'utf8').replace(/\{\{(\w+)\}\}/g, (m, k) => {
    if (!(k in vars)) throw new Error(`unknown {{${k}}} in ${name}`);
    return vars[k];
  });
  fs.writeFileSync(file, text);
}
console.log(`built ${path.relative(process.cwd(), out)}/ for ${version} (${date}, ${changes.length} changes)`);
