import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const repo = fileURLToPath(new URL('../', import.meta.url));
const option = name => { const index = process.argv.indexOf(name); return index > 1 && process.argv[index + 1] ? path.resolve(process.argv[index + 1]) : null; };
const source = option('--source');
const output = option('--output');
if (!source || !output) throw Error('Usage: node merge-device-manuals.mjs --source <doxygen output> --output <site>');
const deviceRoot = device => path.join(source, device, 'html');
const devices = fs.readdirSync(source).filter(name => /^TC\d+[A-Z]$/.test(name));
if (!devices.length) throw Error('No TC2x device manuals found');
fs.mkdirSync(output, { recursive: true });
const read = file => fs.readFileSync(file, 'utf8');
const write = (name, data) => fs.writeFileSync(path.join(output, name), data);
const sections = { 'IFX Low Level Drivers': 'index', Topics: 'topics', 'Data Structures': 'annotated', Files: 'files' };
function deviceTree(active, contents) {
  return `<nav class="device-tree" aria-label="Device manuals">${devices.map(device => {
    const label = `${device.slice(0, -1)}x${device.slice(-1)}`;
    if (device === active) return `<details open class="active-device"><summary>${label}</summary>${contents}</details>`;
    return `<a class="device-link" href="${device}_index.html">${label}</a>`;
  }).join('')}</nav>`;
}
for (const device of devices) {
  const root = deviceRoot(device);
  const asset = `assets/${device}/`;
  const files = fs.readdirSync(root, { recursive: true, withFileTypes: true }).filter(entry => entry.isFile())
    .map(entry => path.relative(root, path.join(entry.parentPath ?? entry.path, entry.name)).replaceAll('\\', '/'));
  const known = new Set(files);
  const pages = new Map(files.filter(name => name.endsWith('.html')).map(name => [name, `${device}_${name.replaceAll('/', '__')}`]));
  if (new Set(pages.values()).size !== pages.size) throw Error(`Filename collision: ${device}`);
  const entry = pages.get('index.html');
  if (!entry) throw Error(`Missing index: ${device}`);
  for (const section of Object.values(sections)) {
    if (!pages.has(`${section}.html`)) throw Error(`Missing ${device} section: ${section}`);
  }
  for (const name of files) {
    const original = path.join(root, name);
    const dest = pages.get(name) ?? asset + name;
    fs.mkdirSync(path.dirname(path.join(output, dest)), { recursive: true });
    if (pages.has(name)) {
      const resolve = url => {
        const [, target, suffix] = /^([^?#]*)(.*)$/.exec(url);
        const local = path.posix.join(path.posix.dirname(name), target);
        return target && known.has(local) ? (pages.get(local) ?? asset + local) + suffix : url;
      };
      write(dest, read(original).replace(/\b(href|src)=(['"])([^'"<>]*)\2/g, (all, attr, quote, url) => `${attr}=${quote}${resolve(url)}${quote}`)
        .replace(/initNavTree\('([^']+)'/g, (all, url) => `initNavTree('${resolve(url)}'`)
        .replace('"search/"', `"${asset}search/"`)
        .replace(/<div id="nav-tree-contents">\s*<div id="nav-sync"[^>]*><\/div>\s*<\/div>/, match => deviceTree(device, match))
        .replace('</head>', match => '<link rel="stylesheet" href="device-tree.css">' + match));
    } else if (name.endsWith('.js')) {
      let js = read(original).replace(/(['"])(\.\.\/)?([\w.+-]+\.html)(?=[#'"?])/g, (all, quote, up, page) =>
        pages.has(page) ? quote + (up && name.startsWith('search/') ? '../../../' : '') + pages.get(page) : all);
      if (name === 'navtree.js') js = js.replace("script.src = scriptName", `script.src = '${asset}' + scriptName`).replaceAll("+relpath+'sync_", `+relpath+'${asset}sync_`);
      if (name === 'navtreedata.js') js = js.replace(`"iLLD_${device}", "${entry}"`, `"${device}", "${entry}"`);
      if (name === 'menu.js') js = js.replaceAll("'search/close.svg", `'${asset}search/close.svg`);
      write(dest, js);
    } else if (name === 'versions.json') {
      const manifest = JSON.parse(read(original));
      for (const version of manifest.versions ?? manifest) version.path = entry;
      write(dest, JSON.stringify(manifest));
    } else fs.copyFileSync(original, path.join(output, dest));
  }
  console.log(`${device}: ${pages.size} HTML pages`);
}
fs.copyFileSync(path.join(output, `${devices[0]}_index.html`), path.join(output, 'index.html'));
write('.nojekyll', '');
fs.copyFileSync(path.join(repo, 'doc/doxygen/device-tree.css'), path.join(output, 'device-tree.css'));
fs.copyFileSync(path.join(repo, 'doc/doxygen/common/images/infineon_logo.png'), path.join(output, 'infineon_logo.png'));
