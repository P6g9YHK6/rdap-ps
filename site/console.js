// The console on the page: reads whois, rdap and Get-RDAPData commands, runs them with lookup.js and prints the
// answer the way PowerShell prints an object. Everything from a registry is added as text, never as HTML.
import { lookup, LookupError } from './lookup.js';
import { playDoor } from './door.js';

const form = document.querySelector('.console form');
const input = document.getElementById('command');
const output = document.querySelector('.console .output');
const status = document.querySelector('.console .status');
const route = document.querySelector('.route');
const COMMAND = '(?:whois|rdap|get-rdapdata)';

const OBITUARY = {
  objectClassName: 'protocol',
  handle: 'RFC812',
  name: 'WHOIS',
  status: ['retired'],
  events: [
    { eventAction: 'registration', eventDate: '1982-03-01' },
    { eventAction: 'expiration', eventDate: '2025-01-28' },
  ],
  survivedBy: 'RDAP (RFC 9082, RFC 9083)',
  port43: 'nobody home',
  remarks: 'It answered everyone, in plain text, for 43 years.',
};

// whois example.com, or (rdap example.com).nameservers.ldhName
export function parseCommand(line) {
  const text = line.trim();
  let m = text.match(new RegExp(`^\\(\\s*${COMMAND}\\s+(\\S+)\\s*\\)((?:\\.\\w+|\\[\\d+\\])+)$`, 'i'));
  if (m) return { query: m[1], path: m[2].match(/\w+/g) };
  m = text.match(new RegExp(`^(${COMMAND}\\s+)?(\\S+)$`, 'i'));
  // the name of the command alone is not a query
  if (m && (m[1] || !new RegExp(`^${COMMAND}$`, 'i').test(m[2]))) {
    return { query: m[2].replace(/^(['"])(.*)\1$/, '$2'), path: [] };
  }
  if (/\s-legacy\b/i.test(text)) {
    throw new LookupError('-Legacy needs port 43, which a browser cannot reach. The module can: Install-Module RDAP');
  }
  throw new LookupError(
    'This page runs one lookup at a time, like: whois example.com. For the rest of PowerShell: Install-Module RDAP',
  );
}

// PowerShell reads a property of every item of a list, and ignores case
function read(value, path) {
  for (const key of path) {
    if (value === undefined || value === null) return undefined;
    if (Array.isArray(value) && /^\d+$/.test(key)) {
      value = value[Number(key)];
      continue;
    }
    const one = (o) => {
      const name = o && typeof o === 'object' && Object.keys(o).find((k) => k.toLowerCase() === key.toLowerCase());
      return name ? o[name] : undefined;
    };
    value = Array.isArray(value) ? value.flatMap(one).filter((v) => v !== undefined) : one(value);
  }
  return value;
}

// {a, b} and @{key=value}, as Format-List shows them; deeper lists are only named
function inline(value, depth = 0) {
  if (value === null || value === undefined) return '';
  if (Array.isArray(value)) {
    if (depth) return 'System.Object[]';
    const items = value.slice(0, 4).map((v) => inline(v, 1));
    return '{' + items.join(', ') + (value.length > 4 ? '...' : '') + '}';
  }
  if (typeof value === 'object') {
    if (depth > 1) return '';
    return (
      '@{' +
      Object.entries(value)
        .map(([k, v]) => k + '=' + inline(v, depth + 1))
        .join('; ') +
      '}'
    );
  }
  if (typeof value === 'boolean') return value ? 'True' : 'False';
  return String(value);
}

function row(key, value) {
  const line = document.createElement('div');
  line.className = 'row';
  const name = document.createElement('span');
  name.className = 'key';
  name.textContent = key;
  const text = document.createElement('span');
  text.textContent = value;
  line.append(name, ' : ', text);
  return line;
}

function print(value) {
  output.textContent = '';
  const items = Array.isArray(value) ? value : [value];
  items.forEach((item, i) => {
    if (item === undefined || item === null || item === '') return;
    if (typeof item === 'object') {
      const block = document.createElement('div');
      block.className = 'object';
      const width = Math.max(...Object.keys(item).map((k) => k.length));
      block.style.setProperty('--key', Math.min(width, 18) + 'ch');
      block.append(...Object.entries(item).map(([k, v]) => row(k, inline(v))));
      output.append(block);
    } else {
      output.append((i ? '\n' : '') + inline(item));
    }
  });
  if (!output.childNodes.length) output.textContent = 'This answer has no such property.';
}

function stops(names, state) {
  route.dataset.state = state;
  route.replaceChildren(
    ...names.map((name) => {
      const li = document.createElement('li');
      li.textContent = name;
      return li;
    }),
  );
}

let running = 0;
async function run(line) {
  const id = ++running;
  const visited = ['You'];
  form.setAttribute('aria-busy', 'true');
  output.classList.remove('error');
  try {
    const { query, path } = parseCommand(line);
    let answer;
    if (/^whois$/i.test(query)) {
      stops(['You', 'port 43'], 'asking');
      status.textContent = 'Knocking on port 43.';
      await playDoor(output);
      if (id !== running) return;
      answer = OBITUARY;
      stops(['You', 'port 43', 'port 443'], 'done');
      status.textContent = 'Nobody lives at port 43 anymore.';
    } else {
      output.textContent = '';
      status.textContent = 'Asking the registry.';
      const start = performance.now();
      answer = await lookup(query, (host) => {
        if (id !== running) return;
        if (visited.at(-1) !== host) visited.push(host);
        stops(visited, 'asking');
      });
      if (id !== running) return;
      stops(visited, 'done');
      const seconds = ((performance.now() - start) / 1000).toFixed(1);
      status.textContent = `${visited.at(-1)} answered for ${query} in ${seconds} s.`;
    }
    print(path.length ? read(answer, path) : answer);
  } catch (e) {
    if (id !== running) return;
    stops(visited, 'failed');
    output.classList.add('error');
    output.textContent = e instanceof LookupError ? e.message : 'Something went wrong on this page: ' + e.message;
    status.textContent = output.textContent;
  } finally {
    if (id === running) form.removeAttribute('aria-busy');
  }
}

form.addEventListener('submit', (e) => {
  e.preventDefault();
  if (input.value.trim()) run(input.value);
});
document.querySelectorAll('[data-command]').forEach((b) =>
  b.addEventListener('click', () => {
    input.value = b.dataset.command;
    run(input.value);
  }),
);
