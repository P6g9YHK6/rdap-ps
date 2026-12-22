// rdap-ps website test: the built site (scripts/site-build.mjs) served locally under the same path as on GitHub Pages,
// opened in headless Chrome with stand-ins for IANA, the registries and DNS. Checks the console, the easter egg, that
// nothing leaves the page before a command is run, and accessibility (axe-core) in light, dark and at phone width.
//   node scripts/site-build.mjs && node Tests/browser/site_test.mjs [_site]     (SMOKE_OUT=folder keeps screenshots)
import fs from 'node:fs';
import http from 'node:http';
import path from 'node:path';
import { createRequire } from 'node:module';
import { launch, root } from '../../scripts/chrome.mjs';

const dir = path.resolve(process.argv[2] || path.join(root, '_site'));
const base = '/rdap-ps/';
const evidence = process.env.SMOKE_OUT;
if (evidence) fs.mkdirSync(evidence, { recursive: true });
const axe = fs.readFileSync(createRequire(import.meta.url).resolve('axe-core/axe.min.js'), 'utf8');
const types = {
  '.html': 'text/html',
  '.css': 'text/css',
  '.js': 'text/javascript',
  '.svg': 'image/svg+xml',
  '.webp': 'image/webp',
  '.png': 'image/png',
  '.woff2': 'font/woff2',
  '.txt': 'text/plain',
  '.xml': 'application/xml',
};
const GITHUB = 'https://api.github.com/repos/P6g9YHK6/rdap-ps/releases/latest';

// undefined: no such address in this test; 'blocked': the browser refuses the answer (no CORS header, like .de)
const network = {
  'https://data.iana.org/rdap/dns.json': {
    services: [
      [['com', 'net'], ['https://registry.test/com/v1/']],
      [['org'], ['http://plain.test/', 'https://org.test/rdap']],
    ],
  },
  'https://data.iana.org/rdap/asn.json': { services: [[['64496-64511', '65551'], ['https://asn.test/']]] },
  'https://data.iana.org/rdap/ipv4.json': {
    services: [
      [['192.0.0.0/8'], ['https://wide.test/']],
      [['192.0.2.0/24'], ['https://narrow.test/']],
    ],
  },
  'https://data.iana.org/rdap/ipv6.json': { services: [[['2001:db8::/32'], ['https://six.test/']]] },
  'https://registry.test/com/v1/domain/example.com': {
    objectClassName: 'domain',
    ldhName: 'EXAMPLE.COM',
    status: ['active', '<img src=x onerror=alert(1)>'],
    nameservers: [
      { objectClassName: 'nameserver', ldhName: 'NS1.EXAMPLE.COM' },
      { objectClassName: 'nameserver', ldhName: 'NS2.EXAMPLE.COM' },
    ],
  },
  'https://registry.test/com/v1/domain/xn--mller-kva.com': { objectClassName: 'domain', ldhName: 'XN--MLLER-KVA.COM' },
  'https://registry.test/com/v1/domain/busy.com': 429,
  'https://asn.test/autnum/64500': { objectClassName: 'autnum', handle: 'AS64500' },
  'https://narrow.test/ip/192.0.2.0/24': { objectClassName: 'ip network', name: 'TEST-NET-1' },
  'https://six.test/ip/2001:db8::1': { objectClassName: 'ip network', name: 'DOC-V6' },
  'https://rdap.denic.de/domain/example.de': 'blocked',
  'https://cloudflare-dns.com/dns-query?name=example.de&type=NS': {
    Status: 0,
    Answer: [{ type: 2, data: 'ns1.example.de.' }],
  },
  'https://cloudflare-dns.com/dns-query?name=example.it&type=NS': 'blocked',
  'https://dns.google/resolve?name=example.it&type=NS': { Status: 0, Answer: [{ type: 2, data: 'ns1.example.it.' }] },
  'https://cloudflare-dns.com/dns-query?name=missing.it&type=NS': { Status: 3 },
};

const server = http.createServer((req, res) => {
  const url = decodeURIComponent(req.url.split('?')[0]);
  let f = url.startsWith(base) ? path.join(dir, url.slice(base.length)) : null;
  if (f && fs.existsSync(f) && fs.statSync(f).isDirectory()) f = path.join(f, 'index.html');
  if (!f || !f.startsWith(dir) || !fs.existsSync(f)) {
    res.writeHead(404, { 'content-type': 'text/html' });
    return res.end(fs.readFileSync(path.join(dir, '404.html')));
  }
  res.writeHead(200, { 'content-type': types[path.extname(f)] || 'application/octet-stream' });
  res.end(fs.readFileSync(f));
});
await new Promise((r) => server.listen(0, '127.0.0.1', r));
const origin = 'http://127.0.0.1:' + server.address().port;

let failed = 0;
let reached = false;
function check(name, ok, got) {
  console.log((ok ? 'ok   ' : 'FAIL ') + name + (ok || got === undefined ? '' : ': got ' + got));
  if (!ok) failed++;
}

const browser = await launch();
try {
  async function open(url, { scheme = 'light', width = 1200, motion = 'reduce' } = {}) {
    const tab = await browser.newPage();
    const errors = [];
    const outside = [];
    await tab.setRequestInterception(true);
    tab.on('request', (r) => {
      const u = r.url();
      if (u.startsWith(origin) || u.startsWith('data:')) return r.continue();
      // answered offline here, the page must stay as built
      if (u === GITHUB) return r.abort();
      outside.push(u);
      const answer = network[u];
      if (answer === 'blocked') return r.abort();
      r.respond({
        status: typeof answer === 'number' ? answer : answer ? 200 : 404,
        contentType: 'application/json',
        headers: { 'access-control-allow-origin': '*' },
        body: typeof answer === 'object' ? JSON.stringify(answer) : '{}',
      });
    });
    tab.on('pageerror', (e) => errors.push(e.message));
    tab.on(
      'console',
      (c) => c.type() === 'error' && !/Failed to load resource/.test(c.text()) && errors.push(c.text()),
    );
    await tab.emulateMediaFeatures([
      { name: 'prefers-color-scheme', value: scheme },
      { name: 'prefers-reduced-motion', value: motion },
    ]);
    await tab.setViewport({ width, height: 900 });
    const res = await tab.goto(origin + url, { waitUntil: 'networkidle0' });
    return Object.assign(tab, { errors, outside, status: res.status() });
  }
  async function audit(tab, what) {
    await tab.$$eval('img', (all) => all.forEach((i) => (i.loading = 'eager')));
    await tab.waitForNetworkIdle();
    if (evidence)
      await tab.screenshot({ path: path.join(evidence, what.replace(/\W+/g, '-') + '.png'), fullPage: true });
    await tab.addScriptTag({ content: axe });
    const res = await tab.evaluate(() =>
      window.axe.run(document, {
        runOnly: ['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa', 'wcag22aa', 'best-practice'],
      }),
    );
    const v = res.violations.map((x) => x.id + ' (' + x.nodes.map((n) => n.target.join(' ')).join(', ') + ')');
    check(what + ': no accessibility problem', !v.length, v.join('; '));
    check(what + ': no script error', !tab.errors.length, tab.errors.join('; '));
  }
  const text = (tab, selector) => tab.$eval(selector, (e) => e.textContent.trim());
  async function type(tab, command) {
    await tab.$eval('#command', (e) => (e.value = ''));
    await tab.type('#command', command);
    await tab.keyboard.press('Enter');
    await tab.waitForFunction(() => !document.querySelector('.console form').hasAttribute('aria-busy'), {
      timeout: 15000,
    });
    return text(tab, '.output');
  }

  let tab = await open(base);
  check('home page answers', tab.status === 200, tab.status);
  const home = await tab.evaluate(() => ({
    h1: document.querySelector('h1')?.textContent,
    version: document.querySelector('.version').textContent,
    changes: document.querySelectorAll('#changes li').length,
    left: document.body.innerHTML.match(/\{\{\w+\}\}/)?.[0],
    fonts: document.fonts.check('16px Figtree') && document.fonts.check('16px "Overpass Mono"'),
  }));
  check('the page shows what it is for', home.h1 === 'Whois, but it answers in objects.', home.h1);
  check('it names a version and what changed', /^\d+\.\d+\.\d+$/.test(home.version) && home.changes > 0, home.version);
  check('every placeholder was filled', !home.left, home.left);
  check('its fonts load', home.fonts);
  const broken = await tab.evaluate(async () => {
    const images = [...document.images];
    images.forEach((i) => (i.loading = 'eager'));
    await Promise.all(images.map((i) => i.decode().catch(() => {})));
    return images.filter((i) => !i.naturalWidth).map((i) => i.src);
  });
  check('the pictures load', !broken.length, broken.join(', '));
  check('nothing is loaded from other sites', !tab.outside.length, tab.outside.join(', '));
  await tab.keyboard.press('Tab');
  const skip = await tab.evaluate(() => document.activeElement.className);
  check('Tab reaches the skip link first', skip === 'skip', skip);
  const themes = [];
  for (let i = 0; i < 3; i++) {
    await tab.click('.theme');
    themes.push(
      await tab.evaluate(
        () =>
          (document.documentElement.dataset.theme || 'auto') + ':' + getComputedStyle(document.body).backgroundColor,
      ),
    );
  }
  check(
    'the theme button goes light, dark, automatic',
    /^light:.*\|dark:.*\|auto:/.test(themes.join('|')) && themes[0].split(':')[1] !== themes[1].split(':')[1],
    themes.join(' | '),
  );
  await audit(tab, 'light');

  // the console, with stand-ins for every server
  const commands = [
    ['a domain comes back as an object', 'whois example.com', /ldhName\s* : EXAMPLE\.COM/],
    [
      'nested objects look like PowerShell',
      'rdap example.com',
      /\{@\{objectClassName=nameserver; ldhName=NS1\.EXAMPLE\.COM\}, @\{/,
    ],
    ['a property can be read', '(rdap example.com).nameservers.ldhName', /^NS1\.EXAMPLE\.COM\s+NS2\.EXAMPLE\.COM$/],
    ['an unknown property says so', '(rdap example.com).nope', /no such property/],
    ['international names are converted', 'whois m\u00fcller.com', /XN--MLLER-KVA\.COM/],
    ['an AS number finds its registry', 'rdap AS64500', /handle\s* : AS64500/],
    ['an IPv4 range goes to the closest match', 'rdap 192.0.2.0/24', /TEST-NET-1/],
    ['an IPv6 address finds its registry', 'rdap 2001:db8::1', /DOC-V6/],
    ['Get-RDAPData works too', 'Get-RDAPData example.com', /EXAMPLE\.COM/],
    [
      'a TLD without RDAP falls back to DNS, and to the second resolver',
      'whois example.it',
      /source\s* : dns[\s\S]*ns1\.example\.it/,
    ],
    [
      'a registry that refuses browsers falls back to DNS',
      'whois example.de',
      /ns1\.example\.de[\s\S]*did not answer this page/,
    ],
    ['a missing domain is reported', 'whois missing.com', /^No RDAP record found/],
    ['so is one missing from DNS', 'whois missing.it', /does not exist in DNS/],
    ['a rate limit is reported', 'whois busy.com', /limiting how often/],
    ['an address nobody runs is reported', 'rdap 10.0.0.1', /^No registry is responsible/],
    ['an invalid address is rejected', 'rdap 999.1.1.1', /not a valid IP address/],
    ['an invalid name is rejected', 'whois exa/mple.com', /not a valid domain name/],
    ['-Legacy explains what a browser cannot do', 'whois example.com -Legacy', /port 43/],
    ['other PowerShell is refused with an example', 'Get-Process | sort', /one lookup at a time/],
  ];
  for (const [name, command, expected] of commands) {
    const got = await type(tab, command);
    check(name, expected.test(got), got.slice(0, 300));
  }
  await type(tab, 'whois example.com');
  const injected = await tab.$$eval('.output img', (e) => e.length);
  check('text from a registry stays text', injected === 0, injected);
  const route = await tab.$$eval('.route li', (e) => e.map((li) => li.textContent).join(' > '));
  check('the route names the servers asked', route === 'You > data.iana.org > registry.test', route);
  check('the result is announced', /^registry\.test answered for example\.com/.test(await text(tab, '.status')));
  const insecure = tab.outside.filter((u) => !u.startsWith('https:'));
  check('every lookup uses HTTPS', !insecure.length, insecure.join(', '));
  await tab.click('[data-command="rdap AS13335"]');
  check('an example button fills in its command', (await tab.$eval('#command', (e) => e.value)) === 'rdap AS13335');
  await type(tab, 'whois example.com');
  await audit(tab, 'after a lookup');

  // the easter egg, with reduced motion: straight to the last frame
  tab.outside.length = 0;
  check('whois whois answers', /survivedBy\s* : RDAP/.test(await type(tab, 'whois whois')));
  check('without asking anyone', !tab.outside.length, tab.outside.join(', '));
  const taps = (n) =>
    tab.evaluate((count) => {
      for (let i = 0; i < count; i++) document.querySelector('[data-egg]').click();
    }, n);
  await taps(6);
  await new Promise((r) => setTimeout(r, 800));
  check('six taps on the version do nothing', !(await tab.$('.egg')));
  await taps(7);
  await tab.waitForFunction(() => document.querySelector('.egg-hint')?.textContent, { timeout: 5000 });
  check('seven taps open the door', /443/.test(await text(tab, '.egg-door')));
  check('it is hidden from screen readers', (await tab.$eval('.egg', (e) => e.getAttribute('aria-hidden'))) === 'true');
  await tab.click('.egg-door');
  await tab.waitForFunction(() => /"/.test(document.querySelector('.egg-door').textContent.split('\n').pop()));
  check('knocking gets an answer', true);
  if (evidence) await tab.screenshot({ path: path.join(evidence, 'egg.png') });
  await tab.keyboard.press('Escape');
  await tab.waitForFunction(() => !document.querySelector('.egg'), { timeout: 3000 });
  check('Esc puts the page back', true);
  await tab.close();

  // with motion the door really plays, and a key skips it
  tab = await open(base, { motion: 'no-preference' });
  await tab.$eval('#command', (e) => (e.value = 'whois whois'));
  await tab.focus('#command');
  await tab.keyboard.press('Enter');
  await tab.waitForFunction(() => /\n {3}knock/.test(document.querySelector('.output').textContent), { timeout: 5000 });
  check('the door is knocked on', true);
  await tab.keyboard.press('Shift');
  await tab.waitForFunction(() => /survivedBy/.test(document.querySelector('.output').textContent), { timeout: 2000 });
  check('any key skips the scene', true);
  await tab.close();

  tab = await open(base, { scheme: 'dark' });
  await type(tab, 'whois example.com');
  await audit(tab, 'dark');
  await tab.close();

  tab = await open(base, { width: 390 });
  await type(tab, 'whois example.com');
  const wide = await tab.evaluate(() => document.documentElement.scrollWidth > window.innerWidth + 1);
  check('phone width: the page does not scroll sideways', !wide);
  const small = await tab.$$eval('button, nav a, input', (all) =>
    all.filter((e) => e.getBoundingClientRect().height < 44).map((e) => e.textContent || e.id),
  );
  check('phone width: controls are at least 44 px high', !small.length, small.join(', '));
  await audit(tab, 'phone width');
  await tab.close();

  tab = await open(base + 'no-such-page');
  check('a missing page answers 404 with a way home', tab.status === 404 && !!(await tab.$('a[href="/rdap-ps/"]')));
  await audit(tab, '404 page');
  await tab.close();

  for (const f of [
    'robots.txt',
    'sitemap.xml',
    '.well-known/security.txt',
    'llms.txt',
    'humans.txt',
    'fonts/OFL.txt',
    'favicon.svg',
    'img/social-preview.png',
    'img/apple-touch-icon.png',
  ]) {
    const res = await fetch(origin + base + f);
    const body = await res.text();
    check(f + ' is there', res.ok && body.length > 0 && !/\{\{\w+\}\}/.test(body), res.status);
  }
  reached = true;
} catch (e) {
  console.log('FAIL the test did not reach its end: ' + e.message);
} finally {
  await browser.close();
  server.close();
}
if (!reached) failed++;
console.log(failed ? failed + ' failed' : 'all passed');
process.exit(failed ? 1 : 0);
