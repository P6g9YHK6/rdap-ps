// Every picture of the project. The terminal pictures are the real module (this folder's RDAP.psd1) answering real
// lookups in PowerShell 7, drawn in a terminal window by headless Chrome.
//   npm ci && node scripts/media/capture.mjs        (CHROME=/path/to/chrome if it is not found)
// Writes the README pictures and the social preview to docs/, the website's to site/img/, and logo.png.
import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import { launch, root } from '../chrome.mjs';

const docs = path.join(root, 'docs');
const img = path.join(root, 'site', 'img');
const COLUMNS = 92;

function fail(what) {
  console.error('capture: ' + what);
  process.exit(1);
}

// What PowerShell prints for a command, colours included
function run(command) {
  const script = `
    $ErrorActionPreference = 'Stop'
    [cultureinfo]::CurrentCulture = 'en-GB'
    [Console]::OutputEncoding = [System.Text.UTF8Encoding]::new()
    $PSStyle.OutputRendering = 'Ansi'
    Import-Module '${path.join(root, 'RDAP.psd1')}'
    ${command} | Out-String -Width ${COLUMNS}`;
  // rdap.org only takes a few queries in a row
  for (let attempt = 1; ; attempt++) {
    try {
      const options = { encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'] };
      return execFileSync('pwsh', ['-NoProfile', '-Command', script], options).replace(/^\s*\n|\s+$/g, '');
    } catch (e) {
      if (attempt === 6) fail(command + '\n' + e.stderr);
      console.log('waiting 20 s to ask again: ' + command);
      Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 20000);
    }
  }
}

const esc = (s) => s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
// PowerShell's formatting only uses bold green (32;1) for names and headings
function html(text) {
  return esc(text)
    .replace(/\x1b\[32;1m(.*?)\x1b\[0m/gs, '<b>$1</b>')
    .replace(/\x1b\[[\d;]*m/g, '');
}

const mono = fs.readFileSync(path.join(root, 'site/fonts/overpass-mono.woff2')).toString('base64');
const sans = fs.readFileSync(path.join(root, 'site/fonts/figtree.woff2')).toString('base64');
const fonts = `@font-face { font-family: Mono; src: url(data:font/woff2;base64,${mono}); font-weight: 300 700; }
  @font-face { font-family: Figtree; src: url(data:font/woff2;base64,${sans}); font-weight: 300 900; }`;
const themes = {
  dark: { bg: '#06302f', bar: '#0b4442', fg: '#eafaf8', key: '#8fe3dc', prompt: '#ff8166' },
  light: { bg: '#f2fbfa', bar: '#d3efec', fg: '#0a3433', key: '#0c5a58', prompt: '#b3391f' },
};
const terminal = (steps, t, columns = COLUMNS) => `<div class="term"><div class="bar">PowerShell</div><pre>${steps
  .map(([command, output]) => `<i>PS&gt;</i> <strong>${esc(command)}</strong>\n${output}`)
  .join('\n\n')}</pre></div>
  <style>${fonts}
    body { margin: 0; }
    .term { width: max-content; background: ${t.bg}; color: ${t.fg}; }
    .bar { background: ${t.bar}; font: 600 15px Figtree; padding: 10px 22px; }
    pre { margin: 0; padding: 20px 22px 26px; font: 16px/1.5 Mono; min-width: ${columns}ch; }
    b { color: ${t.key}; font-weight: 600; }
    i { color: ${t.prompt}; font-style: normal; font-weight: 700; }
  </style>`;

const pictures = [
  {
    name: 'lookup',
    theme: 'dark',
    commands: ['whois example.com | select ldhName, handle, status, events, secureDNS, nameservers'],
    expect: /EXAMPLE\.COM/,
  },
  {
    name: 'objects',
    theme: 'light',
    commands: [
      '(rdap example.com).events',
      "'example.com', '1.1.1.1', 'AS13335' | rdap | Select-Object objectClassName, handle, name, ldhName",
    ],
    expect: /registration[\s\S]*CLOUDFLARENET/,
  },
  {
    name: 'fallback',
    theme: 'dark',
    commands: [
      'whois nic.it | Select-Object ldhName, source, port43',
      "(whois nic.it).whois -split '\\n' | Select-Object -Skip 8 -First 7",
    ],
    expect: /whois\.nic\.it[\s\S]*Domain:/,
  },
];

// The social preview has room for less: same terminal, narrower answer, and no picture of its own
pictures.push({
  name: 'social',
  theme: 'dark',
  columns: 52,
  commands: ['(rdap example.com).nameservers.ldhName', '(rdap example.com).events'],
  expect: /CLOUDFLARE[\s\S]*registration/,
});

const browser = await launch();
try {
  const tab = await browser.newPage();
  const shots = {};
  for (const p of pictures) {
    const steps = p.commands.map((c) => [c, html(run(c))]);
    if (!p.expect.test(steps.map((s) => s[1]).join('\n'))) fail(p.name + ' does not show what it should');
    await tab.setViewport({ width: 1200, height: 900, deviceScaleFactor: 2 });
    await tab.setContent(terminal(steps, themes[p.theme], p.columns));
    await tab.evaluate(() => document.fonts.ready);
    const term = await tab.$('.term');
    const png = await term.screenshot();
    shots[p.name] = Buffer.from(png).toString('base64');
    if (p.name === 'social') continue;
    fs.writeFileSync(path.join(docs, `${p.name}-${p.theme}.png`), png);
    await term.screenshot({ path: path.join(img, `${p.name}-${p.theme}.webp`), type: 'webp', quality: 88 });
    console.log('wrote ' + p.name);
  }

  const icon = fs.readFileSync(path.join(root, 'site', 'favicon.svg'), 'utf8');
  const sized = (px) => icon.replace('<svg ', `<svg width="${px}" height="${px}" `);

  await tab.setViewport({ width: 1280, height: 640, deviceScaleFactor: 1 });
  await tab.setContent(`<style>${fonts}
      body { margin: 0; width: 1280px; height: 640px; overflow: hidden; position: relative; background: #0c5a58; color: #fff; font-family: Figtree; }
      .name { position: absolute; left: 64px; top: 52px; display: flex; align-items: center; gap: 16px; font: 700 34px Figtree; }
      .name svg rect { fill: #06302f; }
      h1 { position: absolute; left: 64px; top: 150px; width: 540px; margin: 0; font: 800 82px/1 Figtree; letter-spacing: -2.5px; }
      p { position: absolute; left: 64px; top: 520px; margin: 0; font: 600 25px Mono; color: #8fe3dc; }
      img { position: absolute; left: 652px; top: 50%; translate: 0 -50%; width: 564px; border-radius: 18px; }
    </style>
    <div class="name">${sized(56)} rdap-ps</div><h1>Whois, but it answers in objects.</h1><p>Install-Module RDAP</p>
    <img src="data:image/png;base64,${shots.social}" alt="">`);
  await tab.evaluate(() => document.fonts.ready);
  await tab.screenshot({ path: path.join(docs, 'social-preview.png') });

  // logo.png is also the icon on the PowerShell Gallery (IconUri in RDAP.psd1)
  for (const [file, size, background] of [
    [path.join(root, 'logo.png'), 512, 'transparent'],
    [path.join(img, 'apple-touch-icon.png'), 180, '#0c5a58'],
  ]) {
    await tab.setViewport({ width: size, height: size, deviceScaleFactor: 1 });
    await tab.setContent(
      `<body style="margin:0;background:${background}">${sized(size).replace('<svg ', '<svg style="display:block" ')}</body>`,
    );
    await tab.screenshot({ path: file, omitBackground: true });
  }
  console.log('wrote social-preview, logo and apple-touch-icon');
} finally {
  await browser.close();
}
