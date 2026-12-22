// whois, rdap and Get-RDAPData in the browser. It follows the module's own steps (Functions/Get-RDAPData.ps1): find
// the registry in IANA's lists, ask it over RDAP, and fall back to DNS when the TLD has none. A browser can't open
// port 43, so the module's whois step is missing. Nothing is requested before lookup() is called.
const IANA = 'https://data.iana.org/rdap/';
const TIMEOUT_MS = 15000;

// TLDs missing from IANA's list, same table as the module
const TLD_SERVERS = {
  ch: 'https://rdap.nic.ch',
  li: 'https://rdap.nic.ch',
  de: 'https://rdap.denic.de',
  us: 'https://rdap.nic.us',
  af: 'https://rdap.nic.af',
  aw: 'https://rdap.nic.aw',
};
const RESOLVERS = ['https://cloudflare-dns.com/dns-query', 'https://dns.google/resolve'];

export class LookupError extends Error {}

const lists = {};
async function get(url, accept) {
  return fetch(url, {
    headers: { Accept: accept },
    credentials: 'omit',
    referrerPolicy: 'no-referrer',
    signal: AbortSignal.timeout(TIMEOUT_MS),
  });
}
async function list(name) {
  if (!lists[name]) {
    const answer = await get(IANA + name + '.json', 'application/json');
    if (!answer.ok) throw new Error('HTTP ' + answer.status);
    lists[name] = (await answer.json()).services;
  }
  return lists[name];
}
const https = (urls) => urls.find((u) => u.startsWith('https:'));

// An address as [version, 128 or 32 bit number], or null
export function parseIp(text) {
  if (/^\d{1,3}(\.\d{1,3}){3}$/.test(text)) {
    const parts = text.split('.').map(Number);
    if (parts.some((p) => p > 255)) return null;
    return [4, parts.reduce((n, p) => n * 256n + BigInt(p), 0n)];
  }
  if (!text.includes(':')) return null;
  let host;
  try {
    host = new URL('http://[' + text + ']/').hostname.slice(1, -1);
  } catch {
    return null;
  }
  const [head, tail] = host.split('::');
  const groups = (s) => (s ? s.split(':') : []);
  const start = groups(head);
  const end = groups(tail);
  const all = [...start, ...Array(8 - start.length - end.length).fill('0'), ...end];
  return [6, all.reduce((n, g) => n * 65536n + BigInt(parseInt(g, 16)), 0n)];
}

// What was asked: the type is detected like the module does
export function parseQuery(text) {
  const value = text.trim();
  if (/^(as)?\d+$/i.test(value)) {
    const number = Number(value.replace(/^as/i, ''));
    if (number > 4294967295) throw new LookupError(`'${value}' is not a valid AS number.`);
    return { type: 'autnum', value: String(number) };
  }
  if (/^[\d.]+(\/\d{1,2})?$/.test(value) || /^[\da-f:.]*:[\da-f:.]*(\/\d{1,3})?$/i.test(value)) {
    const [address, prefix] = value.split('/');
    const ip = parseIp(address);
    if (!ip || Number(prefix || 0) > (ip[0] === 4 ? 32 : 128)) {
      throw new LookupError(`'${value}' is not a valid IP address or CIDR range.`);
    }
    return { type: 'ip', value, ip };
  }
  let name = '';
  // the URL parser turns international names into punycode
  if (!/[\s/?#@:\\%]/.test(value)) {
    try {
      name = new URL('http://' + value.replace(/\.$/, '')).hostname;
    } catch {
      // stays empty
    }
  }
  if (!/^[a-z0-9_-]+(\.[a-z0-9_-]+)*$/.test(name)) throw new LookupError(`'${value}' is not a valid domain name.`);
  return { type: 'domain', value: name };
}

async function findServer(query) {
  if (query.type === 'domain') {
    const tld = query.value.split('.').pop();
    if (TLD_SERVERS[tld]) return TLD_SERVERS[tld];
    const service = (await list('dns')).find(([tlds]) => tlds.includes(tld));
    return service && https(service[1]);
  }
  if (query.type === 'autnum') {
    const number = Number(query.value);
    const service = (await list('asn')).find(([ranges]) =>
      ranges.some((r) => {
        const [from, to] = r.split('-').map(Number);
        return number >= from && number <= (to || from);
      }),
    );
    return service && https(service[1]);
  }
  // longest matching prefix wins
  const [version, number] = query.ip;
  const bits = version === 4 ? 32 : 128;
  let best = -1;
  let server;
  for (const [ranges, urls] of await list(version === 4 ? 'ipv4' : 'ipv6')) {
    for (const range of ranges) {
      const [address, prefix] = range.split('/');
      const shift = BigInt(bits - Number(prefix));
      if (Number(prefix) > best && parseIp(address)[1] >> shift === number >> shift) {
        best = Number(prefix);
        server = https(urls);
      }
    }
  }
  return server;
}

async function askDns(name, why, onStep) {
  for (const resolver of RESOLVERS) {
    onStep(new URL(resolver).hostname);
    let answer;
    try {
      const response = await get(`${resolver}?name=${encodeURIComponent(name)}&type=NS`, 'application/dns-json');
      if (!response.ok) continue;
      answer = await response.json();
    } catch {
      continue;
    }
    if (answer.Status === 3) throw new LookupError(`'${name}' does not exist in DNS. ${why}`);
    if (answer.Status !== 0) continue;
    return {
      objectClassName: 'domain',
      ldhName: name,
      source: 'dns',
      nameservers: (answer.Answer || [])
        .filter((r) => r.type === 2)
        .map((r) => ({ ldhName: r.data.replace(/\.$/, '') })),
      resolver,
      remarks: why,
    };
  }
  throw new LookupError(`No DNS resolver answered for '${name}'. Check your connection and try again.`);
}

// Resolves to the answer; onStep gets the name of each server as it is asked
export async function lookup(text, onStep = () => {}) {
  const query = parseQuery(text);
  let server;
  try {
    onStep('data.iana.org');
    server = await findServer(query);
  } catch {
    throw new LookupError("IANA's list of registries did not load. Check your connection and try again.");
  }
  if (!server) {
    if (query.type !== 'domain') throw new LookupError(`No registry is responsible for '${text}'.`);
    const why = 'This TLD has no RDAP. The module would ask its whois server on port 43, which a browser cannot reach.';
    return askDns(query.value, why, onStep);
  }

  const host = new URL(server).hostname;
  onStep(host);
  let answer;
  try {
    answer = await get(`${server.replace(/\/$/, '')}/${query.type}/${query.value}`, 'application/rdap+json');
  } catch {
    if (query.type !== 'domain') throw new LookupError(`${host} did not answer. Try again, or use the module.`);
    return askDns(query.value, `${host} did not answer this page. The module can ask it.`, onStep);
  }
  if (answer.status === 404) throw new LookupError(`No RDAP record found for '${text}'.`);
  if (answer.status === 429) throw new LookupError(`${host} is limiting how often it can be asked, try again later.`);
  if (answer.status === 400 || answer.status === 422) {
    throw new LookupError(`${host} rejected '${text}' as an invalid ${query.type} query.`);
  }
  if (!answer.ok) throw new LookupError(`${host} failed with HTTP ${answer.status}.`);
  try {
    return await answer.json();
  } catch {
    throw new LookupError(`${host} sent an answer that is not JSON.`);
  }
}
